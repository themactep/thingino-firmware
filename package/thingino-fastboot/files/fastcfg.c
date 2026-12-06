/*
 * fastcfg: config snapshot for the fast boot path (package thingino-fastboot).
 *
 * The fast path (initramfs /fastinit) starts timpsd before the jffs2 overlay
 * is mounted, so it cannot read /etc/timps.conf from there. This tool keeps
 * a copy of the files timpsd needs at start (timps.conf without comment
 * lines, the TLS certificate and key, /etc/hostname, and the files other
 * packages list in
 * /usr/share/thingino-fastboot/snapshot.d/<name>.list) in the last erase block of
 * the "fast" partition; fastinit reads it back (fastcfg_load, shared via fastcfg.h).
 *
 *   fastcfg save    write the snapshot when it differs from the stored one
 *                   (exit 0: unchanged, 3: written and the streamer's files
 *                   changed, 4: written, only other packages' files
 *                   changed, 1: error)
 *   fastcfg show    print the stored entries (path, mode, size)
 *
 * Layout (mtd "fast", offset FASTCFG_OFFS, one 64 KiB block):
 *   "FCFG" | u32 version | u32 payload length | u32 crc32(payload)
 *   payload: entries of u32 size | u16 mode | u16 path length | path | data
 * The lzop ramdisk at the start of the partition must end before the block;
 * "save" refuses to write otherwise.
 */
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#include "fastcfg.h"

#ifndef MTD_CHAR	/* overridable for the host test */
#define MTD_CHAR	"/dev/mtd5"
#define MTD_BLOCK	"/dev/mtdblock5"
#define CONF		"/etc/timps.conf"
#endif
#ifndef SNAP_DIR
#define SNAP_DIR	"/usr/share/thingino-fastboot/snapshot.d"
#endif

static unsigned char blk[FASTCFG_SIZE];
static size_t used = FASTCFG_HDR;
static int n_entries;

/* "key = value  # comment" -> value, or def */
static void conf_val(const char *conf, const char *key, char *out, size_t n,
		     const char *def)
{
	const char *p = conf;
	size_t kl = strlen(key);

	snprintf(out, n, "%s", def);
	while (p && *p) {
		const char *s = p, *e = strchr(p, '\n');

		p = e ? e + 1 : NULL;
		while (*s == ' ' || *s == '\t')
			s++;
		if (strncmp(s, key, kl) || (s[kl] != ' ' && s[kl] != '\t' && s[kl] != '='))
			continue;
		s = strchr(s, '=');
		if (!s || (e && s > e))
			continue;
		s++;
		while (*s == ' ' || *s == '\t' || *s == '"')
			s++;
		{
			size_t l = 0;

			while (s[l] && s[l] != '\n' && s[l] != '#' && l < n - 1)
				l++;
			while (l && (s[l - 1] == ' ' || s[l - 1] == '\t' || s[l - 1] == '"'))
				l--;
			if (l) {
				memcpy(out, s, l);
				out[l] = 0;
			}
		}
		return;
	}
}

static char *read_file(const char *path, size_t *len, mode_t *mode)
{
	struct stat st;
	char *b;
	int fd = open(path, O_RDONLY);

	if (fd < 0)
		return NULL;
	if (fstat(fd, &st) || st.st_size > FASTCFG_SIZE) {
		close(fd);
		return NULL;
	}
	b = malloc(st.st_size + 1);
	if (!b || read(fd, b, st.st_size) != st.st_size) {
		close(fd);
		free(b);
		return NULL;
	}
	close(fd);
	b[st.st_size] = 0;
	*len = st.st_size;
	*mode = st.st_mode & 07777;
	return b;
}

static int add(const char *path, const char *data, size_t len, mode_t mode)
{
	size_t pl = strlen(path);
	unsigned char *p = blk + used;

	if (used + 8 + pl + len > FASTCFG_SIZE)
		return -1;
	fastcfg_put32(p, len);
	p[4] = mode & 0xff;
	p[5] = (mode >> 8) & 0xff;
	p[6] = pl & 0xff;
	p[7] = (pl >> 8) & 0xff;
	memcpy(p + 8, path, pl);
	memcpy(p + 8 + pl, data, len);
	used += 8 + pl + len;
	n_entries++;
	return 0;
}

/* timps.conf without comment-only and empty lines (timpsd ignores them) */
static size_t strip_conf(const char *in, size_t len, char *out)
{
	size_t o = 0, i = 0;

	while (i < len) {
		size_t e = i, s = i;

		while (e < len && in[e] != '\n')
			e++;
		while (s < e && (in[s] == ' ' || in[s] == '\t'))
			s++;
		if (s < e && in[s] != '#') {
			memcpy(out + o, in + i, e - i);
			o += e - i;
			out[o++] = '\n';
		}
		i = e + 1;
	}
	return o;
}

/*
 * Files other programs started by fastinit need: one absolute path per line in
 * SNAP_DIR/<package>.list. A missing file, or one that does not fit after the
 * streamer's files, is skipped.
 */
static void add_lists(void)
{
	char lp[512], line[256];
	struct dirent *de;
	DIR *dir = opendir(SNAP_DIR);

	if (!dir)
		return;
	while ((de = readdir(dir))) {
		size_t nl = strlen(de->d_name);
		FILE *f;

		if (nl < 6 || strcmp(de->d_name + nl - 5, ".list"))
			continue;
		snprintf(lp, sizeof(lp), "%s/%s", SNAP_DIR, de->d_name);
		f = fopen(lp, "r");
		if (!f)
			continue;
		while (fgets(line, sizeof(line), f)) {
			size_t len;
			mode_t mode;
			char *d;

			line[strcspn(line, " \t\r\n")] = 0;
			if (line[0] != '/')
				continue;
			d = read_file(line, &len, &mode);
			if (!d)
				continue;
			/* never at the cost of the streamer's files: skip it */
			if (add(line, d, len, mode))
				fprintf(stderr, "fastcfg: %s does not fit, skipped\n", line);
			free(d);
		}
		fclose(f);
	}
	closedir(dir);
}

/* end offset of the first k entries of a valid block, 0 when there are fewer */
static size_t entries_end(const unsigned char *b, int k)
{
	size_t o = FASTCFG_HDR, len;

	if (fastcfg_check(b, &len))
		return 0;
	while (k-- > 0) {
		unsigned long sz;
		unsigned pl;

		if (o + 8 > FASTCFG_HDR + len)
			return 0;
		sz = fastcfg_get32(b + o);
		pl = b[o + 6] | b[o + 7] << 8;
		if (o + 8 + pl + sz > FASTCFG_HDR + len)
			return 0;
		o += 8 + pl + sz;
	}
	return o;
}

static int read_stored(unsigned char *buf)
{
	int fd = open(MTD_CHAR, O_RDONLY);
	int ok;

	if (fd < 0)
		return -1;
	ok = pread(fd, buf, FASTCFG_SIZE, FASTCFG_OFFS) == FASTCFG_SIZE;
	close(fd);
	return ok ? 0 : -1;
}

static int cmd_save(void)
{
	static unsigned char cur[FASTCFG_SIZE];
	char crt[256], key[256], *conf, *s;
	size_t len, sl;
	mode_t mode;
	int fd, i, n_streamer, streamer_same;
	size_t e_cur, e_new;
	const char *paths[3];

#ifndef FASTCFG_HOST_TEST
	if (!fastcfg_layout_ok()) {
		fprintf(stderr, "fastcfg: no fast boot layout in /proc/mtd (mtd4 rootfs, mtd5 fast, 64K erase blocks)\n");
		return 1;
	}
#endif
	if (read_stored(cur)) {
		fprintf(stderr, "fastcfg: cannot read %s\n", MTD_CHAR);
		return 1;
	}
	/* the ramdisk header at the partition start: its length must stay clear */
	{
		int rfd = open(MTD_CHAR, O_RDONLY);
		unsigned char h[4];
		unsigned long rl;

		if (rfd < 0 || pread(rfd, h, 4, 0) != 4) {
			fprintf(stderr, "fastcfg: cannot read the ramdisk header\n");
			return 1;
		}
		close(rfd);
		rl = fastcfg_get32(h);
		if (rl > FASTCFG_OFFS && rl != 0xffffffffUL) {
			fprintf(stderr, "fastcfg: ramdisk (%lu bytes) reaches the snapshot block\n", rl);
			return 1;
		}
	}

	memset(blk, 0xff, sizeof(blk));
	conf = read_file(CONF, &len, &mode);
	if (!conf) {
		fprintf(stderr, "fastcfg: no %s\n", CONF);
		return 1;
	}
	s = malloc(len + 1);
	if (!s)
		return 1;
	sl = strip_conf(conf, len, s);
	if (add(CONF, s, sl, mode))
		goto big;
	conf_val(conf, "http.tls_cert", crt, sizeof(crt), "/etc/ssl/certs/timps.crt");
	conf_val(conf, "http.tls_key", key, sizeof(key), "/etc/ssl/private/timps.key");
	free(s);
	free(conf);
	paths[0] = crt;
	paths[1] = key;
	paths[2] = "/etc/hostname";	/* the streamer's OSD shows it */
	for (i = 0; i < 3; i++) {
		char *d = read_file(paths[i], &len, &mode);

		if (!d)
			continue;	/* S95timps creates a missing pair (ensure_tls_certs) */
		if (add(paths[i], d, len, mode)) {
			free(d);
			goto big;
		}
		free(d);
	}
	n_streamer = n_entries;
	add_lists();
	memcpy(blk, FASTCFG_MAGIC, 4);
	fastcfg_put32(blk + 4, FASTCFG_VERSION);
	fastcfg_put32(blk + 8, used - FASTCFG_HDR);
	fastcfg_put32(blk + 12, fastcfg_crc32(blk + FASTCFG_HDR, used - FASTCFG_HDR));

	if (!memcmp(cur, blk, FASTCFG_SIZE)) {
		printf("fastcfg: snapshot unchanged (%u bytes)\n", (unsigned)used);
		return 0;
	}
	/* did the files the fast streamer started with change? */
	e_cur = entries_end(cur, n_streamer);
	e_new = entries_end(blk, n_streamer);
	streamer_same = e_cur && e_cur == e_new && !memcmp(cur + FASTCFG_HDR,
						      blk + FASTCFG_HDR, e_new - FASTCFG_HDR);
	/* mtdblock does the erase of the 64 KiB block */
	fd = open(MTD_BLOCK, O_WRONLY | O_SYNC);
	if (fd < 0 || pwrite(fd, blk, FASTCFG_SIZE, FASTCFG_OFFS) != FASTCFG_SIZE ||
	    fsync(fd)) {
		fprintf(stderr, "fastcfg: write failed: %s\n", strerror(errno));
		return 1;
	}
	close(fd);
	if (read_stored(cur) || memcmp(cur, blk, FASTCFG_SIZE)) {
		fprintf(stderr, "fastcfg: verify failed\n");
		return 1;
	}
	printf("fastcfg: snapshot written (%u bytes)\n", (unsigned)used);
	return streamer_same ? 4 : 3;
big:
	fprintf(stderr, "fastcfg: files do not fit into %u bytes\n", FASTCFG_SIZE);
	return 1;
}

static int cmd_show(void)
{
	static unsigned char cur[FASTCFG_SIZE];
	size_t len, o;

	if (read_stored(cur))
		return 1;
	if (fastcfg_check(cur, &len)) {
		printf("fastcfg: no valid snapshot\n");
		return 1;
	}
	for (o = FASTCFG_HDR; o < FASTCFG_HDR + len;) {
		unsigned long sz = fastcfg_get32(cur + o);
		unsigned mode = cur[o + 4] | cur[o + 5] << 8;
		unsigned pl = cur[o + 6] | cur[o + 7] << 8;

		printf("%04o %6lu %.*s\n", mode, sz, (int)pl, (char *)cur + o + 8);
		o += 8 + pl + sz;
	}
	return 0;
}

int main(int argc, char **argv)
{
	if (argc == 2 && !strcmp(argv[1], "save"))
		return cmd_save();
	if (argc == 2 && !strcmp(argv[1], "show"))
		return cmd_show();
	fprintf(stderr, "usage: fastcfg save|show\n");
	return 2;
}
