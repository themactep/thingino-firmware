/*
 * Fast boot init (initramfs /init, package thingino-fastboot).
 *
 * Starts the video pipeline from RAM as the very first thing, then hands over
 * to the normal Thingino boot: the squashfs root (mtdblock4) becomes "/" and
 * its /init runs (jffs2 overlay, rcS, ...). No shell, no busybox.
 *
 * The started processes (timpsd, the audio module loader) keep running across
 * the switch; their files stay in the initramfs memory.
 */
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>
#include <net/if.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <time.h>

#include "fastcfg.h"

#ifdef FASTINIT_DEBUG
#include <termios.h>

/*
 * Debug build: a text line on the companion MCU link (UART0, 115200 8N1)
 * with the kernel uptime. The XR871 logs text outside its frames with its
 * own clock, which also counts from the T30 power-on.
 */
static void mark(const char *what)
{
	struct termios t;
	struct timespec ts;
	char b[96];
	int fd = open("/dev/ttyS0", O_WRONLY | O_NOCTTY);

	if (fd < 0)
		return;
	if (!tcgetattr(fd, &t)) {
		cfmakeraw(&t);
		cfsetispeed(&t, B115200);
		cfsetospeed(&t, B115200);
		tcsetattr(fd, TCSANOW, &t);
	}
	clock_gettime(CLOCK_MONOTONIC, &ts);
	snprintf(b, sizeof(b), "\nfastinit %s k=%ld.%03ld\n", what,
		 (long)ts.tv_sec, ts.tv_nsec / 1000000L);
	(void)write(fd, b, strlen(b));
	tcdrain(fd);
	close(fd);
}
#else
static inline void mark(const char *what)
{
	(void)what;
}
#endif

static void msg(const char *s)
{
	int fd = open("/dev/kmsg", O_WRONLY);

	if (fd >= 0) {
		(void)write(fd, s, strlen(s));
		close(fd);
	}
}

static int load_module(const char *path, const char *params)
{
	int fd = open(path, O_RDONLY);
	struct stat st;
	void *buf;
	int ret;

	if (fd < 0)
		return -1;
	if (fstat(fd, &st) < 0) {
		close(fd);
		return -1;
	}
	buf = malloc(st.st_size);
	if (!buf || read(fd, buf, st.st_size) != st.st_size) {
		close(fd);
		free(buf);
		return -1;
	}
	close(fd);
	ret = syscall(SYS_init_module, buf, (unsigned long)st.st_size, params);
	free(buf);
	return ret;
}

/*
 * Load the modules of a Thingino /etc/modules.d list ("name args" per line,
 * '#' comments) from /lib/modules/<name>.ko of the initramfs.
 */
static void load_list(const char *list)
{
	char line[512], path[160], *args;
	FILE *f = fopen(list, "r");

	if (!f)
		return;
	while (fgets(line, sizeof(line), f)) {
		char *p = line, *e;

		while (*p == ' ' || *p == '\t')
			p++;
		e = p + strcspn(p, "\r\n");
		*e = 0;
		if (!*p || *p == '#')
			continue;
		args = p + strcspn(p, " \t");
		if (*args)
			*args++ = 0;
		while (*args == ' ' || *args == '\t')
			args++;
		snprintf(path, sizeof(path), "/lib/modules/%.140s.ko", p);
		if (load_module(path, args)) {
			msg("fastinit: load failed: ");
			msg(path);
			msg("\n");
		} else {
			/* the initramfs stays in RAM: drop what is no longer needed */
			unlink(path);
		}
	}
	fclose(f);
}

/* BUILD_ID= line of an os-release file into b, "" when missing */
static void build_id(const char *path, char *b, size_t n)
{
	char line[160];
	FILE *f = fopen(path, "r");

	b[0] = 0;
	if (!f)
		return;
	while (fgets(line, sizeof(line), f)) {
		if (!strncmp(line, "BUILD_ID=", 9)) {
			snprintf(b, n, "%s", line);
			break;
		}
	}
	fclose(f);
}

static long now_ms(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec * 1000L + t.tv_nsec / 1000000L;
}

/* lo up: the kernel adds 127.0.0.1 to the loopback device on NETDEV_UP */
static void lo_up(void)
{
	struct ifreq r;
	int s = socket(AF_INET, SOCK_DGRAM, 0);

	if (s < 0)
		return;
	memset(&r, 0, sizeof(r));
	strcpy(r.ifr_name, "lo");
	if (!ioctl(s, SIOCGIFFLAGS, &r)) {
		r.ifr_flags |= IFF_UP;
		ioctl(s, SIOCSIFFLAGS, &r);
	}
	close(s);
}

/* 1 = timpsd serves /snapshot.jpg (the first JPEG with OSD) on localhost */
static int snapshot_ready(void)
{
	static const char req[] = "GET /snapshot.jpg HTTP/1.0\r\n\r\n";
	struct timeval tmo = { .tv_sec = 0, .tv_usec = 300000 };
	struct sockaddr_in a;
	char b[16];
	int s, n, ok = 0;

	s = socket(AF_INET, SOCK_STREAM, 0);
	if (s < 0)
		return 0;
	/* a streamer that accepted but does not answer must not hold the boot */
	setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &tmo, sizeof(tmo));
	setsockopt(s, SOL_SOCKET, SO_SNDTIMEO, &tmo, sizeof(tmo));
	memset(&a, 0, sizeof(a));
	a.sin_family = AF_INET;
	a.sin_port = htons(8880);
	a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
	if (!connect(s, (struct sockaddr *)&a, sizeof(a)) &&
	    write(s, req, sizeof(req) - 1) == (ssize_t)sizeof(req) - 1) {
		n = read(s, b, sizeof(b) - 1);
		if (n > 9) {
			b[n] = 0;
			ok = !strncmp(b + 8, " 200", 4);
		}
	}
	close(s);
	return ok;
}

/* mkdir -p for the parent directories of path */
static void mkparents(const char *path)
{
	char d[256];
	size_t i;

	snprintf(d, sizeof(d), "%s", path);
	for (i = 1; d[i]; i++) {
		if (d[i] != '/')
			continue;
		d[i] = 0;
		mkdir(d, 0755);
		d[i] = '/';
	}
}

/*
 * Config snapshot (fastcfg save, last block of mtd "fast"): the current
 * timps.conf and TLS pair from the overlay, which is not mounted yet. Without
 * a valid snapshot the copies built into the initramfs are used.
 */
static void fastcfg_load(void)
{
	static unsigned char b[FASTCFG_SIZE];
	char buf[96];
	size_t len, o;
	unsigned long pl_len;
	int n = 0;
	int fd;

	if (!fastcfg_layout_ok()) {
		msg("fastinit: no fast boot layout in /proc/mtd, no snapshot\n");
		return;
	}
	fd = open("/dev/mtd5", O_RDONLY);
	if (fd < 0)
		return;
	if (pread(fd, b, FASTCFG_HDR, FASTCFG_OFFS) != FASTCFG_HDR)
		goto bad;
	pl_len = fastcfg_get32(b + 8);
	if (pl_len > FASTCFG_SIZE - FASTCFG_HDR ||
	    pread(fd, b + FASTCFG_HDR, pl_len, FASTCFG_OFFS + FASTCFG_HDR) != (ssize_t)pl_len ||
	    fastcfg_check(b, &len))
		goto bad;
	close(fd);
	for (o = FASTCFG_HDR; o + 8 <= FASTCFG_HDR + len;) {
		unsigned long sz = fastcfg_get32(b + o);
		unsigned mode = b[o + 4] | b[o + 5] << 8;
		unsigned pl = b[o + 6] | b[o + 7] << 8;
		char path[256];
		int f;

		if (pl == 0 || pl >= sizeof(path) || o + 8 + pl + sz > FASTCFG_HDR + len)
			break;
		memcpy(path, b + o + 8, pl);
		path[pl] = 0;
		mkparents(path);
		f = open(path, O_WRONLY | O_CREAT | O_TRUNC, mode & 07777);
		if (f >= 0) {
			if (write(f, b + o + 8 + pl, sz) == (ssize_t)sz)
				n++;
			fchmod(f, mode & 07777);
			close(f);
		}
		o += 8 + pl + sz;
	}
	snprintf(buf, sizeof(buf), "fastcfg: %d files from the snapshot\n", n);
	msg(buf);
	return;
bad:
	close(fd);
	msg("fastcfg: no valid snapshot, using the built-in config\n");
}

/*
 * The kernel has no host name yet (inittab sets it much later): the
 * streamer would put the default into its OSD. /etc/hostname is the one of
 * the snapshot, else the one built into the initramfs.
 */
static void set_hostname(void)
{
	char h[65];
	int fd = open("/etc/hostname", O_RDONLY), n;

	if (fd < 0)
		return;
	n = read(fd, h, sizeof(h) - 1);
	close(fd);
	if (n <= 0)
		return;
	h[n] = 0;
	h[strcspn(h, " \t\r\n")] = 0;
	if (h[0])
		sethostname(h, strlen(h));
}

/*
 * Profile tunables for the streamer (BR2_PACKAGE_TIMPS_ENV): NAME=value
 * lines, the file S95timps loads on a normal start. Set in the streamer's
 * child only, so /init and the rest of the system do not inherit them.
 */
static void load_env(const char *path)
{
	static char b[1024];
	char *l, *e;
	int fd = open(path, O_RDONLY);
	ssize_t n;

	if (fd < 0)
		return;
	n = read(fd, b, sizeof(b) - 1);
	close(fd);
	if (n <= 0)
		return;
	b[n] = 0;
	if (n == sizeof(b) - 1) {
		/* too long: drop the cut last line instead of a truncated value */
		e = strrchr(b, '\n');
		if (!e)
			return;
		e[1] = 0;
	}
	for (l = b; l; l = e) {
		e = strchr(l, '\n');
		if (e)
			*e++ = 0;
		if ((*l >= 'A' && *l <= 'Z') || (*l >= 'a' && *l <= 'z') || *l == '_')
			if (strchr(l, '='))
				putenv(l);
	}
}

static pid_t spawn(char *const argv[], const char *envfile)
{
	pid_t pid = fork();

	if (pid == 0) {
		int fd = open("/dev/null", O_RDWR);

		if (fd >= 0) {
			dup2(fd, 0);
			dup2(fd, 1);
			dup2(fd, 2);
			if (fd > 2)
				close(fd);
		}
#ifdef FASTINIT_DEBUG
		/* debug build: the streamer's log lines get kernel timestamps */
		fd = open("/dev/kmsg", O_WRONLY);
		if (fd >= 0) {
			dup2(fd, 1);
			dup2(fd, 2);
			if (fd > 2)
				close(fd);
		}
#endif
		if (envfile)
			load_env(envfile);
		setsid();
		execv(argv[0], argv);
		_exit(127);
	}
	return pid;
}

/*
 * Programs other packages put into the initramfs: /etc/fastinit.early right
 * after the streamer, /etc/fastinit.run once the first JPEG is there
 * (mkfast.sh writes them from the "early" and "run" lines): one
 * command per line, arguments split at blanks, no quoting. They start in the
 * order of the file and are not waited for; they must stay in the foreground
 * (fastinit already detaches them) so that a build mismatch can stop them.
 */
static pid_t run_pids[8];
static int n_run;

static void run_list(const char *list)
{
	char line[256], *argv[9];
	FILE *f = fopen(list, "r");

	if (!f)
		return;
	while (fgets(line, sizeof(line), f)) {
		char *p = line;
		int n = 0;

		while (n < 8) {
			p += strspn(p, " \t\r\n");
			if (!*p || *p == '#')
				break;
			argv[n++] = p;
			p += strcspn(p, " \t\r\n");
			if (*p)
				*p++ = 0;
		}
		if (!n || argv[0][0] != '/')
			continue;
		argv[n] = NULL;
		if (n_run >= 8) {
			msg("fastinit: too many programs, not started: ");
			msg(argv[0]);
			msg("\n");
			continue;
		}
		run_pids[n_run++] = spawn(argv, NULL);
		msg("fastinit: started ");
		msg(argv[0]);
		msg("\n");
	}
	fclose(f);
}

static pid_t __attribute__((unused)) fast_path(void)
{
	static char *timps[] = { "/usr/bin/timpsd", "-c", "/etc/timps.conf", NULL };
	char buf[64];
	pid_t pid;

	/* the same lists S11modules loads later (it finds them loaded) */
	load_list("/etc/modules.d/20-isp");
	load_list("/etc/modules.d/30-sensor");
	mark("modules");

	/*
	 * Audio codec power-up takes ~1 s: in a child, after the video
	 * modules (started first it holds their loading back by that long;
	 * timps waits for /dev/dsp).
	 */
	if (fork() == 0) {
		load_list("/etc/modules.d/40-audio");
		_exit(0);
	}

	fastcfg_load();
	set_hostname();
	pid = spawn(timps, "/etc/default/timpsd");
	mark("timpsd");
	/* light helpers the picture depends on (xr871d sets the clock for
	 * the OSD before the first frame) */
	run_list("/etc/fastinit.early");
	snprintf(buf, sizeof(buf), "fastinit: timpsd pid %d\n", (int)pid);
	msg(buf);
	snprintf(buf, sizeof(buf), "%d\n", (int)pid);
	{
		int fd = open("/run/timpsd.fast.pid", O_WRONLY | O_CREAT | O_TRUNC, 0644);

		if (fd >= 0) {
			(void)write(fd, buf, strlen(buf));
			close(fd);
		}
	}

	/*
	 * Keep the rest of the boot back until timpsd serves its first JPEG
	 * (max FASTINIT_WAIT_MS): on the single core it would otherwise share
	 * the CPU with rcS. The run_after_jpeg() programs start after it.
	 */
	lo_up();
	{
		long t0 = now_ms();

		while (now_ms() - t0 < 2000) {
			if (snapshot_ready()) {
				snprintf(buf, sizeof(buf), "fastinit: first JPEG after %ld ms\n",
					 now_ms() - t0);
				msg(buf);
				mark("jpeg");
				break;
			}
			usleep(5000);
		}
	}
	run_list("/etc/fastinit.run");
	return pid;
}

int main(void)
{
	char id_fast[160], id_root[160];
	pid_t pid;

	setenv("PATH", "/usr/bin:/bin:/usr/sbin:/sbin", 1);
	setenv("LD_LIBRARY_PATH", "/usr/lib:/lib", 1);
	mount("proc", "/proc", "proc", 0, NULL);
	mount("sys", "/sys", "sysfs", 0, NULL);
	mount("dev", "/dev", "devtmpfs", 0, NULL);
	mkdir("/run", 0755);
	mkdir("/tmp", 01777);
	/* tells programs started from here that /run is usable already (it is
	 * the initramfs one; S00fastroot copies its files to the real /run) */
	close(open("/run/fastboot", O_WRONLY | O_CREAT, 0644));
	mark("start");

#ifdef FASTINIT_NORMAL_PATH
	/*
	 * Measurement build: no fast path, the normal boot starts the streamer
	 * from the root file system. A child that keeps the initramfs logs when
	 * the first JPEG is served (kernel log, kernel time).
	 */
	pid = 0;
	if (fork() == 0) {
		char b[64];
		long t0 = now_ms();

		lo_up();
		while (now_ms() - t0 < 60000) {
			if (snapshot_ready()) {
				snprintf(b, sizeof(b), "fastinit: normal path, first JPEG\n");
				msg(b);
				_exit(0);
			}
			usleep(5000);
		}
		_exit(1);
	}
#else
	pid = fast_path();
#endif

	mkdir("/newroot", 0755);
	if (mount("/dev/mtdblock4", "/newroot", "squashfs", MS_RDONLY, NULL)) {
		msg("fastinit: no root, staying in the initramfs\n");
		for (;;)
			pause();
	}
	/*
	 * The fast path belongs to the build of the root file system. After an
	 * upgrade cut between the rootfs and the fast partition they differ:
	 * stop the streamer started from the initramfs, the normal boot starts
	 * the one of the root file system. (Checked here, where the root is
	 * mounted anyway: mounting it first would delay the picture ~50 ms.)
	 */
	build_id("/etc/os-release", id_fast, sizeof(id_fast));
	build_id("/newroot/usr/lib/os-release", id_root, sizeof(id_root));
	if ((pid > 0 || n_run) && (!id_fast[0] || strcmp(id_fast, id_root))) {
		msg("fastinit: initramfs and root file system differ, normal boot\n");
		if (pid > 0)
			kill(pid, SIGTERM);
		unlink("/run/timpsd.fast.pid");
		while (n_run > 0)
			if (run_pids[--n_run] > 0)
				kill(run_pids[n_run], SIGTERM);
	}

	/*
	 * timpsd keeps the initramfs as its root: leave /proc, /sys and /dev
	 * mounted here, and give the new root its own devtmpfs instance.
	 */
	mount("dev", "/newroot/dev", "devtmpfs", 0, NULL);
	/* our /sys is listed in /proc/mounts, so "mount -a" would skip it */
	mount("sys", "/newroot/sys", "sysfs", 0, NULL);
	if (chdir("/newroot") || mount(".", "/", NULL, MS_MOVE, NULL) ||
	    chroot(".") || chdir("/")) {
		msg("fastinit: switch to the root failed\n");
		for (;;)
			pause();
	}
	execl("/init", "/init", (char *)NULL);
	msg("fastinit: exec /init failed\n");
	for (;;)
		pause();
}
