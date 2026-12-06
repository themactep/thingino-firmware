/* Config snapshot format shared by fastcfg (writer) and fastinit (reader). */
#ifndef FASTCFG_H
#define FASTCFG_H

#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#ifndef FASTCFG_OFFS	/* last 64 KiB block of mtd "fast" (size - 64 KiB) */
#define FASTCFG_OFFS	0x1f0000
#endif
#define FASTCFG_SIZE	0x10000
#define FASTCFG_HDR	16
#define FASTCFG_MAGIC	"FCFG"
#define FASTCFG_VERSION	1

static inline void fastcfg_put32(unsigned char *p, unsigned long v)
{
	p[0] = v;
	p[1] = v >> 8;
	p[2] = v >> 16;
	p[3] = v >> 24;
}

static inline unsigned long fastcfg_get32(const unsigned char *p)
{
	return p[0] | p[1] << 8 | (unsigned long)p[2] << 16 |
	       (unsigned long)p[3] << 24;
}

/*
 * 1 when /proc/mtd has the fast boot layout this package is built for:
 * mtd4 "rootfs", mtd5 "fast" large enough for the snapshot block, both with
 * 64 KiB erase blocks.
 */
static inline int fastcfg_layout_ok(void)
{
	char line[128];
	FILE *f = fopen("/proc/mtd", "r");
	int ok = 0;

	if (!f)
		return 0;
	while (fgets(line, sizeof(line), f)) {
		char *e;
		unsigned long sz = strtoul(line + 5, &e, 16);
		unsigned long er = strtoul(e, NULL, 16);

		if (!strncmp(line, "mtd4:", 5) && strstr(line, "\"rootfs\"") &&
		    er == FASTCFG_SIZE)
			ok |= 1;
		if (!strncmp(line, "mtd5:", 5) && strstr(line, "\"fast\"") &&
		    er == FASTCFG_SIZE && sz >= FASTCFG_OFFS + FASTCFG_SIZE)
			ok |= 2;
	}
	fclose(f);
	return ok == 3;
}

/* zlib CRC-32 */
static inline uint32_t fastcfg_crc32(const unsigned char *p, size_t n)
{
	uint32_t c = 0xffffffffu;
	int k;

	while (n--) {
		c ^= *p++;
		for (k = 0; k < 8; k++)
			c = (c >> 1) ^ (0xedb88320u & -(c & 1));
	}
	return ~c;
}

/* 0 when the header is valid; *len = payload length */
static inline int fastcfg_check(const unsigned char *b, size_t *len)
{
	unsigned long l;

	if (b[0] != 'F' || b[1] != 'C' || b[2] != 'F' || b[3] != 'G' ||
	    fastcfg_get32(b + 4) != FASTCFG_VERSION)
		return -1;
	l = fastcfg_get32(b + 8);
	if (l > FASTCFG_SIZE - FASTCFG_HDR ||
	    fastcfg_crc32(b + FASTCFG_HDR, l) != fastcfg_get32(b + 12))
		return -1;
	*len = l;
	return 0;
}

#endif
