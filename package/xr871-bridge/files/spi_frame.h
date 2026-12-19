/*
 * SPI frame format between the T30 (SPI master, xr871net) and the XR871
 * (SPI slave, bridge firmware). Shared verbatim by both sides; keep the
 * copy in thingino package/xr871-bridge/files/ identical.
 *
 * A transfer is SPIF_SIZE bytes, full duplex, one chip-select frame.
 * The slave arms its next frame before raising the ready line, so data
 * from the XR871 always travels in the transfer after it became pending.
 *
 * Short transfers (XR871 ap50+, SPIF_CAP_SHORT in its info frame): the
 * XR871 ends a transfer at chip select, so the T30 may clock only
 * SPIF_SHORT_SIZE bytes when it has nothing bigger to send and the XR871
 * signalled no data (idle polls, ACKs: lower ping). A frame from the XR871
 * that did not fit arrives cut (header len beyond the transfer): the T30
 * clocks a full transfer next, and the XR871 keeps the frame queued and
 * sends it again. A T30 that always clocks SPIF_SIZE keeps the old link.
 *
 *   0  u32 magic  SPIF_MAGIC ("X871")
 *   4  u8  type   SPIF_IDLE / SPIF_ETH
 *   5  u8  flags  SPIF_F_MORE: sender has more frames queued
 *   6  u16 len    payload bytes (<= SPIF_MAX_PAYLOAD)
 *   8  u16 seq    per-sender counter
 *  10  u16 crc    CRC-16/CCITT-FALSE over the payload
 *  12  payload    SPIF_ETH: one Ethernet frame (no FCS)
 *                 SPIF_IDLE: empty, or (XR871 -> T30) a struct spif_info
 * All fields little endian. A frame with a bad magic or CRC is dropped.
 *
 * spif_info (SPIF_INFO_LEN bytes): the T30 must use the XR871 station MAC
 * on wlan0 (a WiFi STA can only send with its own address), and gets the
 * link state for free with every idle poll.
 *   0  u8[6] mac   XR871 station MAC
 *   6  u8    link  1 = associated with the AP
 *   7  i8    rssi  dBm, 0 = unknown
 *   8  u8    caps  SPIF_CAP_* (ap50+; older firmware sends 8 bytes)
 */
#ifndef SPI_FRAME_H
#define SPI_FRAME_H

#include <stdint.h>
#include <string.h>

#define SPIF_SIZE 1536
#define SPIF_HDR 12
#define SPIF_MAX_PAYLOAD (SPIF_SIZE - SPIF_HDR)
#define SPIF_MAGIC 0x31373858u
#define SPIF_IDLE 0
#define SPIF_ETH 1
#define SPIF_F_MORE 0x01
#define SPIF_INFO_LEN 8
#define SPIF_INFO_CAPS 8	/* index of the caps byte in spif_info */
#define SPIF_CAP_SHORT 0x02	/* XR871: takes SPIF_SHORT_SIZE transfers, resends cut frames */
#define SPIF_SHORT_SIZE 256

/* CRC-16/CCITT-FALSE (poly 0x1021, init 0xffff), one table lookup per byte */
static const uint16_t spif_crc_tab[256] = {
	0x0000, 0x1021, 0x2042, 0x3063, 0x4084, 0x50a5, 0x60c6, 0x70e7,
	0x8108, 0x9129, 0xa14a, 0xb16b, 0xc18c, 0xd1ad, 0xe1ce, 0xf1ef,
	0x1231, 0x0210, 0x3273, 0x2252, 0x52b5, 0x4294, 0x72f7, 0x62d6,
	0x9339, 0x8318, 0xb37b, 0xa35a, 0xd3bd, 0xc39c, 0xf3ff, 0xe3de,
	0x2462, 0x3443, 0x0420, 0x1401, 0x64e6, 0x74c7, 0x44a4, 0x5485,
	0xa56a, 0xb54b, 0x8528, 0x9509, 0xe5ee, 0xf5cf, 0xc5ac, 0xd58d,
	0x3653, 0x2672, 0x1611, 0x0630, 0x76d7, 0x66f6, 0x5695, 0x46b4,
	0xb75b, 0xa77a, 0x9719, 0x8738, 0xf7df, 0xe7fe, 0xd79d, 0xc7bc,
	0x48c4, 0x58e5, 0x6886, 0x78a7, 0x0840, 0x1861, 0x2802, 0x3823,
	0xc9cc, 0xd9ed, 0xe98e, 0xf9af, 0x8948, 0x9969, 0xa90a, 0xb92b,
	0x5af5, 0x4ad4, 0x7ab7, 0x6a96, 0x1a71, 0x0a50, 0x3a33, 0x2a12,
	0xdbfd, 0xcbdc, 0xfbbf, 0xeb9e, 0x9b79, 0x8b58, 0xbb3b, 0xab1a,
	0x6ca6, 0x7c87, 0x4ce4, 0x5cc5, 0x2c22, 0x3c03, 0x0c60, 0x1c41,
	0xedae, 0xfd8f, 0xcdec, 0xddcd, 0xad2a, 0xbd0b, 0x8d68, 0x9d49,
	0x7e97, 0x6eb6, 0x5ed5, 0x4ef4, 0x3e13, 0x2e32, 0x1e51, 0x0e70,
	0xff9f, 0xefbe, 0xdfdd, 0xcffc, 0xbf1b, 0xaf3a, 0x9f59, 0x8f78,
	0x9188, 0x81a9, 0xb1ca, 0xa1eb, 0xd10c, 0xc12d, 0xf14e, 0xe16f,
	0x1080, 0x00a1, 0x30c2, 0x20e3, 0x5004, 0x4025, 0x7046, 0x6067,
	0x83b9, 0x9398, 0xa3fb, 0xb3da, 0xc33d, 0xd31c, 0xe37f, 0xf35e,
	0x02b1, 0x1290, 0x22f3, 0x32d2, 0x4235, 0x5214, 0x6277, 0x7256,
	0xb5ea, 0xa5cb, 0x95a8, 0x8589, 0xf56e, 0xe54f, 0xd52c, 0xc50d,
	0x34e2, 0x24c3, 0x14a0, 0x0481, 0x7466, 0x6447, 0x5424, 0x4405,
	0xa7db, 0xb7fa, 0x8799, 0x97b8, 0xe75f, 0xf77e, 0xc71d, 0xd73c,
	0x26d3, 0x36f2, 0x0691, 0x16b0, 0x6657, 0x7676, 0x4615, 0x5634,
	0xd94c, 0xc96d, 0xf90e, 0xe92f, 0x99c8, 0x89e9, 0xb98a, 0xa9ab,
	0x5844, 0x4865, 0x7806, 0x6827, 0x18c0, 0x08e1, 0x3882, 0x28a3,
	0xcb7d, 0xdb5c, 0xeb3f, 0xfb1e, 0x8bf9, 0x9bd8, 0xabbb, 0xbb9a,
	0x4a75, 0x5a54, 0x6a37, 0x7a16, 0x0af1, 0x1ad0, 0x2ab3, 0x3a92,
	0xfd2e, 0xed0f, 0xdd6c, 0xcd4d, 0xbdaa, 0xad8b, 0x9de8, 0x8dc9,
	0x7c26, 0x6c07, 0x5c64, 0x4c45, 0x3ca2, 0x2c83, 0x1ce0, 0x0cc1,
	0xef1f, 0xff3e, 0xcf5d, 0xdf7c, 0xaf9b, 0xbfba, 0x8fd9, 0x9ff8,
	0x6e17, 0x7e36, 0x4e55, 0x5e74, 0x2e93, 0x3eb2, 0x0ed1, 0x1ef0,
};

static inline uint16_t spif_crc16(const uint8_t *p, int n)
{
	uint16_t c = 0xffff;

	while (n-- > 0)
		c = (uint16_t)(c << 8) ^ spif_crc_tab[(uint8_t)(c >> 8) ^ *p++];
	return c;
}

/* fills a whole SPIF_SIZE buffer; returns 0, or -1 if len is too big */
static inline int spif_build(uint8_t *f, uint8_t type, uint8_t flags,
			     uint16_t seq, const uint8_t *payload, int len)
{
	uint16_t crc;

	if (len < 0 || len > SPIF_MAX_PAYLOAD)
		return -1;
	memset(f, 0, SPIF_SIZE);
	f[0] = (uint8_t)(SPIF_MAGIC & 0xff);
	f[1] = (uint8_t)((SPIF_MAGIC >> 8) & 0xff);
	f[2] = (uint8_t)((SPIF_MAGIC >> 16) & 0xff);
	f[3] = (uint8_t)((SPIF_MAGIC >> 24) & 0xff);
	f[4] = type;
	f[5] = flags;
	f[6] = len & 0xff; f[7] = len >> 8;
	f[8] = seq & 0xff; f[9] = seq >> 8;
	if (len)
		memcpy(f + SPIF_HDR, payload, len);
	crc = spif_crc16(f + SPIF_HDR, len);
	f[10] = crc & 0xff; f[11] = crc >> 8;
	return 0;
}

/* returns payload length (>= 0) and sets type and flags, or -1 if invalid */
static inline int spif_parse(const uint8_t *f, int n, uint8_t *type, uint8_t *flags)
{
	uint32_t m;
	int len;

	if (n < SPIF_HDR)
		return -1;
	m = f[0] | f[1] << 8 | f[2] << 16 | (uint32_t)f[3] << 24;
	if (m != SPIF_MAGIC)
		return -1;
	len = f[6] | f[7] << 8;
	if (len > SPIF_MAX_PAYLOAD || SPIF_HDR + len > n)
		return -1;
	if (spif_crc16(f + SPIF_HDR, len) != (uint16_t)(f[10] | f[11] << 8))
		return -1;
	*type = f[4];
	*flags = f[5];
	return len;
}

#endif
