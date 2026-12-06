/*
 * webhold - keep the first web connections after a wake instead of losing
 * them (package wake-notify).
 *
 * The camera wakes on a browser's SYN to port 80/443, but the web server
 * (uhttpd, S60) listens only ~18 s later. Until then nothing listens and
 * the browser's retries run into its back-off (1, 3, 7, 15, 31 s). The fast
 * boot initramfs starts webhold right after the first JPEG: it listens on
 * the web ports at once and leaves the connections in the kernel's accept
 * queue (the browser gets its SYN-ACK and waits for the answer).
 *
 * Both webhold and uhttpd (thingino-uhttpd patch 0010) set SO_REUSEPORT, so
 * uhttpd can bind while webhold still listens. As soon as another socket
 * listens on a held port (/proc/net/tcp), webhold accepts what is queued,
 * closes its listeners and relays each held connection to the web server on
 * 127.0.0.1. TLS goes through as plain bytes. Fallback for a web server
 * without SO_REUSEPORT: 1.5 s after S60uhttpd started (its first bind then
 * failed; S60uhttpd retries HTTP-only 3 s later), the ports are released.
 *
 * Relayed connections reach uhttpd from 127.0.0.1. When
 * webui.auth_bypass_ips (/etc/thingino.json) covers 127.0.0.1, they would
 * skip the login: webhold then closes them instead (the browser retries and
 * reaches uhttpd with its own address).
 *
 * usage: webhold [port ...]    (default: 80 443)
 */
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <poll.h>
#include <signal.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>

#define MAX_PORTS	4
#define MAX_CONN	32
#define HOLD_MS		120000	/* give up when no web server starts */
#define CONNECT_MS	30000	/* wait for uhttpd to answer after the release */
#define IDLE_MS		60000	/* relayed connections without traffic */
#define SEND_MS		2000	/* a stuck peer must not hold the others */
#define S60_GRACE_MS	1500	/* S60uhttpd seen, no second listener yet */

static long now_ms(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec * 1000L + t.tv_nsec / 1000000L;
}

static void logk(const char *fmt, ...)
{
	char b[160];
	va_list ap;
	int n, fd;

	n = snprintf(b, sizeof(b), "webhold: [%ld ms] ", now_ms());
	va_start(ap, fmt);
	n += vsnprintf(b + n, sizeof(b) - n - 1, fmt, ap);
	va_end(ap);
	if (n > (int)sizeof(b) - 2)
		n = sizeof(b) - 2;
	b[n++] = '\n';
	fd = open("/dev/kmsg", O_WRONLY);
	if (fd >= 0) {
		(void)write(fd, b, n);
		close(fd);
	}
}

static int listen_on(int port)
{
	struct sockaddr_in a;
	int one = 1, s = socket(AF_INET, SOCK_STREAM, 0);

	if (s < 0)
		return -1;
	setsockopt(s, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));
#ifdef SO_REUSEPORT
	setsockopt(s, SOL_SOCKET, SO_REUSEPORT, &one, sizeof(one));
#endif
	memset(&a, 0, sizeof(a));
	a.sin_family = AF_INET;
	a.sin_port = htons(port);
	if (bind(s, (struct sockaddr *)&a, sizeof(a)) || listen(s, 32)) {
		close(s);
		return -1;
	}
	return s;
}

/*
 * 1 once S60uhttpd (or uhttpd itself) runs. Each pid's command line is read
 * once (a bitmap of pids seen; pids may wrap, so no "above the last" rule).
 */
static int web_server_starting(void)
{
	static unsigned char *seen;
	static long pid_max;
	char p[64], cmd[256];
	struct dirent *de;
	int found = 0;
	DIR *d;

	if (!seen) {
		int fd = open("/proc/sys/kernel/pid_max", O_RDONLY), n;

		pid_max = 32768;
		if (fd >= 0) {
			n = read(fd, cmd, sizeof(cmd) - 1);
			close(fd);
			if (n > 0) {
				cmd[n] = 0;
				pid_max = atol(cmd);
			}
		}
		seen = calloc(pid_max / 8 + 1, 1);
		if (!seen)
			return 0;
	}
	d = opendir("/proc");
	if (!d)
		return 0;
	while (!found && (de = readdir(d))) {
		long pid = atol(de->d_name);
		int fd, n, i;

		if (pid <= 0 || pid > pid_max || (seen[pid / 8] & (1 << (pid % 8))))
			continue;
		snprintf(p, sizeof(p), "/proc/%ld/cmdline", pid);
		fd = open(p, O_RDONLY);
		if (fd < 0)
			continue;
		n = read(fd, cmd, sizeof(cmd) - 1);
		close(fd);
		if (n <= 0)
			continue;	/* a kernel thread, or not exec'd yet: look again */
		seen[pid / 8] |= 1 << (pid % 8);
		for (i = 0; i < n; i++)
			if (!cmd[i])
				cmd[i] = ' ';
		cmd[n] = 0;
		found = strstr(cmd, "S60uhttpd") || strstr(cmd, "/usr/bin/uhttpd");
	}
	closedir(d);
	return found;
}

/* 1 when a socket other than ours listens on one of the ports (IPv4 table) */
static int other_listener(const int *ports, const int *ls, int np)
{
	unsigned long own[MAX_PORTS] = { 0 };
	char line[256];
	int i, found = 0;
	FILE *f;

	for (i = 0; i < np; i++) {
		struct stat st;

		if (ls[i] >= 0 && !fstat(ls[i], &st))
			own[i] = st.st_ino;
	}
	f = fopen("/proc/net/tcp", "r");
	if (!f)
		return 0;
	while (!found && fgets(line, sizeof(line), f)) {
		unsigned port, state;
		unsigned long inode;

		/* "  0: 00000000:0050 00000000:0000 0A ... uid timeout inode" */
		if (sscanf(line, " %*d: %*x:%x %*x:%*x %x %*x:%*x %*x:%*x %*x %*u %*u %lu",
			   &port, &state, &inode) != 3 || state != 0x0a)
			continue;
		for (i = 0; i < np; i++)
			if (ls[i] >= 0 && (int)port == ports[i] && inode != own[i])
				found = 1;
	}
	fclose(f);
	return found;
}

/* 1 when an entry of webui.auth_bypass_ips (a.b.c.d or a.b.c.d/n) covers 127.0.0.1 */
static int loopback_trusted(void)
{
	static char b[16384];
	const char *p, *e;
	int fd = open("/etc/thingino.json", O_RDONLY);
	ssize_t n;

	if (fd < 0)
		return 0;
	n = read(fd, b, sizeof(b) - 1);
	close(fd);
	if (n <= 0)
		return 0;
	b[n] = 0;
	p = strstr(b, "\"auth_bypass_ips\"");
	if (!p || !(p = strchr(p + 17, ':')))
		return 0;
	p += strspn(p + 1, " \t\r\n") + 1;
	if (*p != '"')
		return 0;
	e = strchr(++p, '"');
	if (!e)
		return 0;
	while (p < e) {
		unsigned a[4], bits = 32;
		int used = 0;

		p += strspn(p, " ,");
		if (p >= e)
			break;
		if (sscanf(p, "%u.%u.%u.%u%n", &a[0], &a[1], &a[2], &a[3], &used) == 4 &&
		    a[0] < 256 && a[1] < 256 && a[2] < 256 && a[3] < 256) {
			unsigned long ip = (unsigned long)a[0] << 24 | a[1] << 16 | a[2] << 8 | a[3];
			unsigned long mask;

			if (p[used] == '/' && sscanf(p + used + 1, "%u", &bits) != 1)
				bits = 32;
			if (bits > 32)
				bits = 32;
			mask = bits ? 0xffffffffUL << (32 - bits) & 0xffffffffUL : 0;
			if ((ip & mask) == (0x7f000001UL & mask))
				return 1;
		}
		p += strcspn(p, " ,\"");
	}
	return 0;
}

struct conn {
	int c, s, port;		/* client, server side, local port */
	long last;
};

static int connect_local(int port)
{
	struct sockaddr_in a;
	int s = socket(AF_INET, SOCK_STREAM, 0);

	if (s < 0)
		return -1;
	memset(&a, 0, sizeof(a));
	a.sin_family = AF_INET;
	a.sin_port = htons(port);
	a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
	if (connect(s, (struct sockaddr *)&a, sizeof(a))) {
		close(s);
		return -1;
	}
	{
		struct timeval tv = { SEND_MS / 1000, 0 };

		setsockopt(s, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
	}
	return s;
}

/* copy what is readable from a to b; -1 when a closed or b failed */
static int pump(int a, int b)
{
	char buf[8192];
	ssize_t n = read(a, buf, sizeof(buf)), o = 0;

	if (n <= 0)
		return -1;
	while (o < n) {
		ssize_t w = write(b, buf + o, n - o);

		if (w <= 0)
			return -1;
		o += w;
	}
	return 0;
}

int main(int argc, char **argv)
{
	int ports[MAX_PORTS], ls[MAX_PORTS], np = 0, nc = 0, i;
	struct conn cs[MAX_CONN];
	long t0 = now_ms(), rel;

	signal(SIGPIPE, SIG_IGN);
	for (i = 1; i < argc && np < MAX_PORTS; i++)
		ports[np++] = atoi(argv[i]);
	if (!np) {
		ports[np++] = 80;
		ports[np++] = 443;
	}
	for (i = 0; i < np; i++) {
		ls[i] = listen_on(ports[i]);
		if (ls[i] < 0)
			logk("port %d busy, not held", ports[i]);
	}

	/* hold: the kernel completes the handshakes, nobody accepts */
	{
		long s60 = 0;

		while (!other_listener(ports, ls, np)) {
			if (!s60 && web_server_starting())
				s60 = now_ms();
			if (s60 && now_ms() - s60 > S60_GRACE_MS) {
				logk("S60uhttpd runs but nothing shares the ports, releasing");
				break;
			}
			if (now_ms() - t0 > HOLD_MS) {
				logk("no web server after %d s, giving up", HOLD_MS / 1000);
				break;
			}
			usleep(50000);
		}
	}

	/* release: take what is queued, free the ports for uhttpd */
	for (i = 0; i < np; i++) {
		if (ls[i] < 0)
			continue;
		fcntl(ls[i], F_SETFL, O_NONBLOCK);
		while (nc < MAX_CONN) {
			int c = accept(ls[i], NULL, NULL);

			if (c < 0)
				break;
			{
				struct timeval tv = { SEND_MS / 1000, 0 };

				setsockopt(c, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
			}
			cs[nc].c = c;
			cs[nc].s = -1;
			cs[nc].port = ports[i];
			cs[nc].last = now_ms();
			nc++;
		}
		close(ls[i]);
	}
	rel = now_ms();
	logk("released the ports, %d held connection(s)", nc);
	if (nc && loopback_trusted()) {
		logk("webui.auth_bypass_ips covers 127.0.0.1: held connections closed, not relayed");
		for (i = 0; i < nc; i++)
			close(cs[i].c);
		return 0;
	}
	if (!nc)
		return 0;

	/* relay: connect each to the web server once it answers */
	for (;;) {
		struct pollfd pf[2 * MAX_CONN];
		int n = 0, open = 0, waiting = 0;

		for (i = 0; i < nc; i++) {
			if (cs[i].c < 0)
				continue;
			open++;
			if (cs[i].s < 0) {
				cs[i].s = connect_local(cs[i].port);
				if (cs[i].s < 0) {
					waiting++;
					if (now_ms() - rel > CONNECT_MS) {
						close(cs[i].c);
						cs[i].c = -1;
					}
					continue;
				}
				cs[i].last = now_ms();
			}
			if (now_ms() - cs[i].last > IDLE_MS) {
				close(cs[i].c);
				close(cs[i].s);
				cs[i].c = cs[i].s = -1;
				continue;
			}
			pf[n].fd = cs[i].c;
			pf[n++].events = POLLIN;
			pf[n].fd = cs[i].s;
			pf[n++].events = POLLIN;
		}
		if (!open)
			break;
		if (poll(pf, n, waiting ? 50 : 1000) <= 0)
			continue;
		for (i = 0; i < nc; i++) {
			int k, r = 0;

			if (cs[i].c < 0 || cs[i].s < 0)
				continue;
			for (k = 0; k < n; k++) {
				if (!(pf[k].revents & (POLLIN | POLLHUP | POLLERR)))
					continue;
				if (pf[k].fd == cs[i].c)
					r |= pump(cs[i].c, cs[i].s);
				else if (pf[k].fd == cs[i].s)
					r |= pump(cs[i].s, cs[i].c);
				else
					continue;
				cs[i].last = now_ms();
			}
			if (r) {
				close(cs[i].c);
				close(cs[i].s);
				cs[i].c = cs[i].s = -1;
			}
		}
	}
	logk("all held connections done");
	return 0;
}
