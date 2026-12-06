/*
 * wakenotify - tell an MQTT broker that a battery camera woke up, with the
 * first picture (package wake-notify).
 *
 * The fast boot initramfs (thingino-fastboot) starts it right after the first
 * JPEG, seconds before the normal network setup. It
 *   1. fetches the first JPEG from the streamer on localhost (in a child,
 *      while the rest goes on: it takes ~0.3 s for a 0.5 MB night picture),
 *   2. on every wake: waits for the WiFi link (WN_LINK_FILE "link=up", if
 *      set), brings WN_IFACE up and sets the last lease
 *      (/etc/wakenotify.lease, written by the udhcpc hook; the XR871
 *      bridge firmware renews it while the T30 sleeps). Without one, or
 *      when the broker cannot be reached with it, its own DHCP exchange
 *      (the same client id as busybox udhcpc, so the later ifup keeps the
 *      lease),
 *   3. waits for the wake reason (WN_REASON_FILE, e.g. written by xr871d)
 *      and stops unless it is one of WN_REASONS (default "pir key"),
 *   4. publishes an event to the MQTT topic and the JPEG to the photo topic
 *      of the WebUI MQTT settings (/etc/send2.json, of which S41wakenotify
 *      keeps the MQTT part in /etc/wakenotify.json; QoS 1, plain TCP).
 * A static address (S41wakenotify writes it as the lease, static=1) is
 * never replaced by DHCP. After a cold boot the lease may be stale (the
 * XR871 renews it only while the T30 sleeps): it is not put on the
 * interface, ifup takes over.
 * Timing goes to the kernel log; credentials never do.
 *
 * No busybox, no libraries beyond libc: the initramfs has room for little.
 * TLS (use_ssl) is not supported; such a setup is skipped with a log line.
 */
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <net/if.h>
#include <net/route.h>
#include <netdb.h>
#include <netinet/in.h>
#include <poll.h>
#include <signal.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#ifndef WN_REASONS
#define WN_REASONS	"pir key"
#endif
#ifndef WN_REASON_FILE
#define WN_REASON_FILE	"/run/xr871d.wake"
#endif
#ifndef WN_LINK_FILE
#define WN_LINK_FILE	"/run/xr871net.status"
#endif
#ifndef WN_IFACE
#define WN_IFACE	"wlan0"
#endif
#ifndef WN_SNAPSHOT
#define WN_SNAPSHOT	"/snapshot.jpg"
#endif
#ifndef WN_HTTP_PORT
#define WN_HTTP_PORT	8880
#endif
#ifndef CONF
#define CONF		"/etc/wakenotify.json"	/* S41wakenotify: MQTT part of send2.json */
#endif
#ifndef LEASE
#define LEASE		"/etc/wakenotify.lease"
#endif
#define DEADLINE_MS	15000
#define MAX_JPEG	(1024 * 1024)

static long now_ms(void)
{
	struct timespec t;

	clock_gettime(CLOCK_MONOTONIC, &t);
	return t.tv_sec * 1000L + t.tv_nsec / 1000000L;
}

static void logk(const char *fmt, ...)
{
	char b[200];
	va_list ap;
	int n, fd;

	n = snprintf(b, sizeof(b), "wakenotify: [%ld ms] ", now_ms());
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

/* ---- /etc/send2.json, "mqtt" object ---------------------------------- */

struct conf {
	char host[192], user[192], pass[192], client[192], topic[192], topic_photo[192];
	int port, use_ssl, send_photo;
};

static const char *ws(const char *p)
{
	while (*p == ' ' || *p == '\t' || *p == '\r' || *p == '\n')
		p++;
	return p;
}

/* JSON string at p (after the quote) into out; returns the char after it */
static const char *jstr(const char *p, char *out, size_t n)
{
	size_t o = 0;

	while (*p && *p != '"') {
		char c = *p++;

		if (c == '\\' && *p) {
			c = *p++;
			switch (c) {
			case 'n': c = '\n'; break;
			case 't': c = '\t'; break;
			case 'r': c = '\r'; break;
			case 'b': c = '\b'; break;
			case 'f': c = '\f'; break;
			case 'u': {
				unsigned v = 0;
				int i;

				for (i = 0; i < 4 && *p; i++, p++)
					v = v * 16 + (*p <= '9' ? *p - '0' : (*p | 32) - 'a' + 10);
				c = v < 0x80 ? (char)v : '?';
				break;
			}
			default: break;	/* \" \\ \/ */
			}
		}
		if (out && o + 1 < n)
			out[o++] = c;
	}
	if (out && n)
		out[o] = 0;
	return *p ? p + 1 : p;
}

/* skip one JSON value; returns the char after it */
static const char *jskip(const char *p)
{
	int depth = 0;

	p = ws(p);
	if (*p != '{' && *p != '[') {
		if (*p == '"')
			return jstr(p + 1, NULL, 0);
		while (*p && !strchr(",}] \t\r\n", *p))
			p++;
		return p;
	}
	while (*p) {
		if (*p == '"') {
			p = jstr(p + 1, NULL, 0);
			continue;
		}
		if (*p == '{' || *p == '[')
			depth++;
		else if ((*p == '}' || *p == ']') && --depth == 0)
			return p + 1;
		p++;
	}
	return p;
}

static void conf_set(struct conf *c, const char *k, const char *v, int is_str)
{
	char s[192];

	if (is_str)
		jstr(v + 1, s, sizeof(s));
	else
		snprintf(s, sizeof(s), "%.*s", (int)strcspn(v, " \t\r\n,}"), v);
	if (!strcmp(k, "host"))
		snprintf(c->host, sizeof(c->host), "%s", s);
	else if (!strcmp(k, "port"))
		c->port = atoi(s);
	else if (!strcmp(k, "username"))
		snprintf(c->user, sizeof(c->user), "%s", s);
	else if (!strcmp(k, "password"))
		snprintf(c->pass, sizeof(c->pass), "%s", s);
	else if (!strcmp(k, "client_id"))
		snprintf(c->client, sizeof(c->client), "%s", s);
	else if (!strcmp(k, "topic"))
		snprintf(c->topic, sizeof(c->topic), "%s", s);
	else if (!strcmp(k, "topic_photo"))
		snprintf(c->topic_photo, sizeof(c->topic_photo), "%s", s);
	else if (!strcmp(k, "use_ssl"))
		c->use_ssl = !strcmp(s, "true");
	else if (!strcmp(k, "send_photo"))
		c->send_photo = !strcmp(s, "true");
}

/* top-level key "mqtt": walk its members */
static int conf_read(struct conf *c)
{
	char *b, key[64];
	const char *p;
	struct stat st;
	int fd = open(CONF, O_RDONLY), found = 0;

	memset(c, 0, sizeof(*c));
	c->port = 1883;
	if (fd < 0)
		return -1;
	if (fstat(fd, &st) || st.st_size > 65536 || !(b = malloc(st.st_size + 1))) {
		close(fd);
		return -1;
	}
	if (read(fd, b, st.st_size) != st.st_size) {
		close(fd);
		free(b);
		return -1;
	}
	close(fd);
	b[st.st_size] = 0;
	p = ws(b);
	if (*p++ != '{')
		goto out;
	for (;;) {
		p = ws(p);
		if (*p != '"')
			break;
		p = jstr(p + 1, key, sizeof(key));
		p = ws(p);
		if (*p++ != ':')
			break;
		p = ws(p);
		if (!strcmp(key, "mqtt") && *p == '{') {
			p++;
			for (;;) {
				char k[32];
				const char *v;

				p = ws(p);
				if (*p != '"')
					break;
				p = jstr(p + 1, k, sizeof(k));
				p = ws(p);
				if (*p++ != ':')
					break;
				v = ws(p);
				conf_set(c, k, v, *v == '"');
				p = ws(jskip(v));
				if (*p == ',')
					p++;
			}
			found = 1;
			break;
		}
		p = ws(jskip(p));
		if (*p != ',')
			break;
		p++;
	}
out:
	free(b);
	return found ? 0 : -1;
}

/* ---- files written by other daemons ---------------------------------- */

static int read_small(const char *path, char *b, size_t n)
{
	int fd = open(path, O_RDONLY), r;

	if (fd < 0)
		return -1;
	r = read(fd, b, n - 1);
	close(fd);
	if (r < 0)
		return -1;
	b[r] = 0;
	return r;
}

static int link_up(void)
{
	char b[256];

	if (!WN_LINK_FILE[0])
		return 1;
	return read_small(WN_LINK_FILE, b, sizeof(b)) > 0 && strstr(b, "link=up") != NULL;
}

/* "" until the reason is known */
static void reason(char *out, size_t n)
{
	out[0] = 0;
	if (read_small(WN_REASON_FILE, out, n) > 0)
		out[strcspn(out, " \t\r\n")] = 0;
}

static int reason_wanted(const char *r)
{
	const char *p = WN_REASONS;
	size_t l = strlen(r);

	while (*p) {
		size_t w;

		p += strspn(p, " ,");
		w = strcspn(p, " ,");
		if (w == l && !strncmp(p, r, l))
			return 1;
		p += w;
	}
	return 0;
}

/* ---- first JPEG from the streamer -------------------------------------- */

static unsigned char *fetch_jpeg(size_t *len)
{
	static const char req[] = "GET " WN_SNAPSHOT " HTTP/1.0\r\n\r\n";
	struct timeval tmo = { .tv_sec = 3, .tv_usec = 0 };
	struct sockaddr_in a;
	unsigned char *b = malloc(MAX_JPEG);
	size_t got = 0;
	char *body;
	int s, r;

	if (!b)
		return NULL;
	s = socket(AF_INET, SOCK_STREAM, 0);
	if (s < 0)
		goto fail;
	setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &tmo, sizeof(tmo));
	setsockopt(s, SOL_SOCKET, SO_SNDTIMEO, &tmo, sizeof(tmo));
	memset(&a, 0, sizeof(a));
	a.sin_family = AF_INET;
	a.sin_port = htons(WN_HTTP_PORT);
	a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
	if (connect(s, (struct sockaddr *)&a, sizeof(a)) ||
	    write(s, req, sizeof(req) - 1) != (ssize_t)sizeof(req) - 1)
		goto fail;
	while (got < MAX_JPEG - 1 && (r = read(s, b + got, MAX_JPEG - 1 - got)) > 0)
		got += r;
	close(s);
	s = -1;
	b[got] = 0;
	if (got < 12 || strncmp((char *)b + 8, " 200", 4))
		goto fail;
	body = strstr((char *)b, "\r\n\r\n");
	if (!body)
		goto fail;
	{
		/* a timeout mid-body must not pass as a whole picture */
		char *cl = strstr((char *)b, "Content-Length:");

		body += 4;
		*len = got - (body - (char *)b);
		if (cl && cl < body && strtoul(cl + 15, NULL, 10) != *len)
			goto fail;
	}
	memmove(b, body, *len);
	return b;
fail:
	if (s >= 0)
		close(s);
	free(b);
	return NULL;
}

/* ---- interface and DHCP ------------------------------------------------ */

static int if_up(int s, unsigned char mac[6])
{
	struct ifreq r;

	memset(&r, 0, sizeof(r));
	snprintf(r.ifr_name, IFNAMSIZ, "%s", WN_IFACE);
	if (ioctl(s, SIOCGIFHWADDR, &r))
		return -1;
	memcpy(mac, r.ifr_hwaddr.sa_data, 6);
	if (ioctl(s, SIOCGIFFLAGS, &r))
		return -1;
	r.ifr_flags |= IFF_UP;
	return ioctl(s, SIOCSIFFLAGS, &r);
}

static int if_addr(int s, unsigned long req, uint32_t a)
{
	struct ifreq r;
	struct sockaddr_in *sin = (struct sockaddr_in *)&r.ifr_addr;

	memset(&r, 0, sizeof(r));
	snprintf(r.ifr_name, IFNAMSIZ, "%s", WN_IFACE);
	sin->sin_family = AF_INET;
	sin->sin_addr.s_addr = a;
	return ioctl(s, req, &r);
}

static int route_default(int s, uint32_t gw)
{
	struct rtentry rt;
	struct sockaddr_in *sin;

	memset(&rt, 0, sizeof(rt));
	sin = (struct sockaddr_in *)&rt.rt_dst;
	sin->sin_family = AF_INET;
	sin = (struct sockaddr_in *)&rt.rt_genmask;
	sin->sin_family = AF_INET;
	sin = (struct sockaddr_in *)&rt.rt_gateway;
	sin->sin_family = AF_INET;
	sin->sin_addr.s_addr = gw;
	rt.rt_flags = RTF_UP | RTF_GATEWAY;
	rt.rt_dev = (char *)WN_IFACE;
	ioctl(s, SIOCDELRT, &rt);	/* one from the last lease, if any */
	return ioctl(s, SIOCADDRT, &rt);
}

struct lease {
	uint32_t ip, mask, router, dns, server;
	int fixed;		/* static address: never DHCP */
};

/* "ip=a.b.c.d" lines of LEASE; 0 when there is a usable address */
static int lease_read(struct lease *l)
{
	char b[256], *p;

	memset(l, 0, sizeof(*l));
	if (read_small(LEASE, b, sizeof(b)) <= 0)
		return -1;
	for (p = strtok(b, "\n"); p; p = strtok(NULL, "\n")) {
		char *v = strchr(p, '=');
		struct in_addr a;

		if (v && !strncmp(p, "static=", 7)) {
			l->fixed = v[1] == '1';
			continue;
		}
		if (!v || !inet_aton(v + 1, &a))
			continue;
		*v = 0;
		if (!strcmp(p, "ip"))
			l->ip = a.s_addr;
		else if (!strcmp(p, "mask"))
			l->mask = a.s_addr;
		else if (!strcmp(p, "router"))
			l->router = a.s_addr;
		else if (!strcmp(p, "dns"))
			l->dns = a.s_addr;
	}
	return l->ip ? 0 : -1;
}

#define DHCP_MIN	240

static size_t dhcp_build(unsigned char *p, int type, uint32_t xid, const unsigned char mac[6],
			 uint32_t req_ip, uint32_t server, const char *host)
{
	size_t o = DHCP_MIN, hl = strlen(host);

	memset(p, 0, 548);
	p[0] = 1;		/* BOOTREQUEST */
	p[1] = 1;		/* Ethernet */
	p[2] = 6;
	memcpy(p + 4, &xid, 4);
	p[10] = 0x80;		/* broadcast replies: no address yet */
	memcpy(p + 28, mac, 6);
	p[236] = 99; p[237] = 130; p[238] = 83; p[239] = 99;
	p[o++] = 53; p[o++] = 1; p[o++] = type;
	p[o++] = 61; p[o++] = 7; p[o++] = 1;	/* client id as busybox udhcpc */
	memcpy(p + o, mac, 6);
	o += 6;
	if (hl && hl < 64) {
		p[o++] = 12; p[o++] = hl;
		memcpy(p + o, host, hl);
		o += hl;
	}
	if (req_ip) {
		p[o++] = 50; p[o++] = 4;
		memcpy(p + o, &req_ip, 4);
		o += 4;
	}
	if (server) {
		p[o++] = 54; p[o++] = 4;
		memcpy(p + o, &server, 4);
		o += 4;
	}
	p[o++] = 55; p[o++] = 4; p[o++] = 1; p[o++] = 3; p[o++] = 6; p[o++] = 51;
	p[o++] = 255;
	return o < 300 ? 300 : o;
}

/* message type of a reply for xid, its options into l; 0 = not for us */
static int dhcp_parse(const unsigned char *p, int n, uint32_t xid, struct lease *l)
{
	int o = DHCP_MIN, type = 0;

	if (n < DHCP_MIN + 4 || p[0] != 2 || memcmp(p + 4, &xid, 4) ||
	    p[236] != 99 || p[237] != 130 || p[238] != 83 || p[239] != 99)
		return 0;
	memcpy(&l->ip, p + 16, 4);
	while (o + 1 < n && p[o] != 255) {
		int c = p[o], len;

		if (c == 0) {
			o++;
			continue;
		}
		len = p[o + 1];
		if (o + 2 + len > n)
			break;
		if (c == 53 && len >= 1)
			type = p[o + 2];
		else if (c == 1 && len >= 4)
			memcpy(&l->mask, p + o + 2, 4);
		else if (c == 3 && len >= 4)
			memcpy(&l->router, p + o + 2, 4);
		else if (c == 6 && len >= 4)
			memcpy(&l->dns, p + o + 2, 4);
		else if (c == 54 && len >= 4)
			memcpy(&l->server, p + o + 2, 4);
		o += 2 + len;
	}
	return type;
}

static int dhcp_wait(int s, uint32_t xid, int want, struct lease *l, int ms)
{
	unsigned char p[1500];
	long end = now_ms() + ms;

	for (;;) {
		struct pollfd pf = { s, POLLIN, 0 };
		long left = end - now_ms();
		int n, t;

		if (left <= 0 || poll(&pf, 1, left) <= 0)
			return -1;
		n = recv(s, p, sizeof(p), 0);
		if (n <= 0)
			continue;
		memset(l, 0, sizeof(*l));
		t = dhcp_parse(p, n, xid, l);
		if (t == want)
			return 0;
		if (t == 6)	/* NAK */
			return -1;
	}
}

static int dhcp(const unsigned char mac[6], struct lease *l)
{
	unsigned char p[548];
	struct sockaddr_in a;
	struct ifreq ifr;
	char host[64] = "";
	uint32_t xid;
	int s, one = 1, try;

	read_small("/etc/hostname", host, sizeof(host));
	host[strcspn(host, " \t\r\n")] = 0;
	s = socket(AF_INET, SOCK_DGRAM, 0);
	if (s < 0)
		return -1;
	setsockopt(s, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));
	setsockopt(s, SOL_SOCKET, SO_BROADCAST, &one, sizeof(one));
	memset(&ifr, 0, sizeof(ifr));
	snprintf(ifr.ifr_name, IFNAMSIZ, "%s", WN_IFACE);
	if (setsockopt(s, SOL_SOCKET, SO_BINDTODEVICE, &ifr, sizeof(ifr)))
		goto fail;
	memset(&a, 0, sizeof(a));
	a.sin_family = AF_INET;
	a.sin_port = htons(68);
	if (bind(s, (struct sockaddr *)&a, sizeof(a)))
		goto fail;
	a.sin_port = htons(67);
	a.sin_addr.s_addr = htonl(INADDR_BROADCAST);
	xid = (uint32_t)now_ms() ^ (mac[2] << 24 | mac[3] << 16 | mac[4] << 8 | mac[5]);
	for (try = 0; try < 4; try++) {
		struct lease off;
		size_t n = dhcp_build(p, 1, xid, mac, 0, 0, host);

		if (sendto(s, p, n, 0, (struct sockaddr *)&a, sizeof(a)) < 0 ||
		    dhcp_wait(s, xid, 2, &off, 1000))
			continue;
		n = dhcp_build(p, 3, xid, mac, off.ip, off.server, host);
		if (sendto(s, p, n, 0, (struct sockaddr *)&a, sizeof(a)) < 0 ||
		    dhcp_wait(s, xid, 5, l, 1000))
			continue;
		if (!l->ip)
			l->ip = off.ip;
		close(s);
		return 0;
	}
fail:
	close(s);
	return -1;
}

/* ---- MQTT 3.1.1, QoS 1 publishes -------------------------------------- */

static int put_len(unsigned char *p, size_t n)
{
	int i = 0;

	do {
		unsigned char d = n % 128;

		n /= 128;
		p[i++] = d | (n ? 0x80 : 0);
	} while (n);
	return i;
}

static size_t put_str(unsigned char *p, const char *s, size_t l)
{
	p[0] = l >> 8;
	p[1] = l & 0xff;
	memcpy(p + 2, s, l);
	return l + 2;
}

static int send_all_fd(int fd, const void *b, size_t n)
{
	const unsigned char *p = b;

	while (n) {
		ssize_t r = write(fd, p, n);

		if (r <= 0)
			return -1;
		p += r;
		n -= r;
	}
	return 0;
}

static int recv_n_fd(int fd, unsigned char *b, size_t n)
{
	while (n) {
		ssize_t r = read(fd, b, n);

		if (r <= 0)
			return -1;
		b += r;
		n -= r;
	}
	return 0;
}

static int send_all(int s, const void *b, size_t n)
{
	const unsigned char *p = b;

	while (n) {
		ssize_t r = send(s, p, n, MSG_NOSIGNAL);

		if (r <= 0)
			return -1;
		p += r;
		n -= r;
	}
	return 0;
}

static int recv_n(int s, unsigned char *b, size_t n)
{
	while (n) {
		ssize_t r = recv(s, b, n, 0);

		if (r <= 0)
			return -1;
		b += r;
		n -= r;
	}
	return 0;
}

static int mqtt_connect(int s, const struct conf *c, const char *cid)
{
	unsigned char b[720], v[700];
	size_t o = 0, ul = strlen(c->user), pl = strlen(c->pass), cl = strlen(cid);
	int h;

	o += put_str(v + o, "MQTT", 4);
	v[o++] = 4;		/* 3.1.1 */
	v[o++] = 0x02 | (ul ? 0x80 : 0) | (ul && pl ? 0x40 : 0);
	v[o++] = 0;
	v[o++] = 30;		/* keep alive */
	o += put_str(v + o, cid, cl);
	if (ul)
		o += put_str(v + o, c->user, ul);
	if (ul && pl)
		o += put_str(v + o, c->pass, pl);
	b[0] = 0x10;
	h = 1 + put_len(b + 1, o);
	memcpy(b + h, v, o);
	if (send_all(s, b, h + o) || recv_n(s, b, 4))
		return -1;
	if (b[0] != 0x20 || b[3] != 0) {
		logk("broker refused the connection (code %d)", b[0] == 0x20 ? b[3] : -1);
		return -1;
	}
	return 0;
}

static int mqtt_publish(int s, const char *topic, const void *data, size_t n, uint16_t id)
{
	unsigned char h[8 + 2 + 256 + 2], a[4];
	size_t tl = strlen(topic), vl = 2 + tl + 2;
	int o;

	if (tl > 255)
		return -1;
	h[0] = 0x32;		/* PUBLISH, QoS 1 */
	o = 1 + put_len(h + 1, vl + n);
	o += put_str(h + o, topic, tl);
	h[o++] = id >> 8;
	h[o++] = id & 0xff;
	if (send_all(s, h, o) || send_all(s, data, n) || recv_n(s, a, 4))
		return -1;
	return a[0] == 0x40 && a[2] == (id >> 8) && a[3] == (id & 0xff) ? 0 : -1;
}

static int tcp_connect(const char *host, int port, int ms)
{
	struct addrinfo hints, *res, *ai;
	struct timeval tmo = { .tv_sec = ms / 1000, .tv_usec = ms % 1000 * 1000 };
	char ps[8];
	int s = -1;

	memset(&hints, 0, sizeof(hints));
	hints.ai_family = AF_INET;
	hints.ai_socktype = SOCK_STREAM;
	snprintf(ps, sizeof(ps), "%d", port);
	if (getaddrinfo(host, ps, &hints, &res))
		return -1;
	for (ai = res; ai; ai = ai->ai_next) {
		s = socket(ai->ai_family, ai->ai_socktype, 0);
		if (s < 0)
			continue;
		setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &tmo, sizeof(tmo));
		setsockopt(s, SOL_SOCKET, SO_SNDTIMEO, &tmo, sizeof(tmo));
		if (!connect(s, ai->ai_addr, ai->ai_addrlen)) {
			/* the short limit is for the connect; uploads get longer */
			tmo.tv_sec = 5;
			tmo.tv_usec = 0;
			setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &tmo, sizeof(tmo));
			setsockopt(s, SOL_SOCKET, SO_SNDTIMEO, &tmo, sizeof(tmo));
			break;
		}
		close(s);
		s = -1;
	}
	freeaddrinfo(res);
	return s;
}

/* the first JPEG, fetched by a child into a pipe: u32 length, then data */
static pid_t jpid;

static int jpeg_start(void)
{
	int fd[2];
	pid_t pid;

	if (pipe(fd))
		return -1;
	pid = fork();
	if (pid < 0) {
		close(fd[0]);
		close(fd[1]);
		return -1;
	}
	jpid = pid;
	if (pid == 0) {
		size_t len = 0;
		unsigned char *j;
		uint32_t n;

		close(fd[0]);
		j = fetch_jpeg(&len);
		n = j ? (uint32_t)len : 0;
		logk("first JPEG %s (%u bytes)", j ? "fetched" : "missing", (unsigned)n);
		if (write(fd[1], &n, 4) == 4 && n)
			send_all_fd(fd[1], j, n);
		_exit(0);
	}
	close(fd[1]);
	return fd[0];
}

static unsigned char *jpeg_take(int fd, size_t *len)
{
	unsigned char *j;
	uint32_t n = 0;

	*len = 0;
	if (fd < 0)
		return NULL;
	if (read(fd, &n, 4) != 4 || !n || n > MAX_JPEG || !(j = malloc(n))) {
		close(fd);
		return NULL;
	}
	if (recv_n_fd(fd, j, n)) {
		free(j);
		j = NULL;
	} else {
		*len = n;
	}
	close(fd);
	return j;
}

static int need_dns;	/* the broker is a host name, not an address */

/* address, mask, default route and DNS of a lease on WN_IFACE */
static void net_apply(const struct lease *l)
{
	int s = socket(AF_INET, SOCK_DGRAM, 0);

	if (s < 0)
		return;
	if_addr(s, SIOCSIFADDR, l->ip);
	if (l->mask)
		if_addr(s, SIOCSIFNETMASK, l->mask);
	if (l->router)
		route_default(s, l->router);
	close(s);
	if (l->dns && need_dns) {
		FILE *f = fopen("/etc/resolv.conf", "w");

		if (f) {
			fprintf(f, "nameserver %s\n", inet_ntoa(*(struct in_addr *)&l->dns));
			fclose(f);
		}
	}
}

int main(void)
{
	struct conf c;
	struct lease l;
	unsigned char mac[6];
	unsigned char *jpeg;
	size_t jlen = 0;
	char why[32], cid[208], host[64] = "", ev[256];
	long t0 = now_ms(), end = t0 + DEADLINE_MS;
	int s, n, jfd, notify, have_lease;

	signal(SIGPIPE, SIG_IGN);
	notify = !conf_read(&c) && c.host[0] && c.topic[0];
	if (!notify)
		logk("no MQTT host/topic in " CONF ", network only");
	else if (c.use_ssl) {
		logk("MQTT over TLS is not supported here, network only");
		notify = 0;
	}
	if (notify) {
		struct in_addr a;

		need_dns = !inet_aton(c.host, &a);
	}
	jfd = notify && c.send_photo && c.topic_photo[0] ? jpeg_start() : -1;

	/*
	 * The network comes up on every wake, seconds before ifup: the
	 * notification and the early web listener (webhold) need it.
	 */
	why[0] = 0;
	while (now_ms() < end && !link_up()) {
		if (!why[0])
			reason(why, sizeof(why));
		usleep(10000);
	}
	s = socket(AF_INET, SOCK_DGRAM, 0);
	if (!link_up() || s < 0 || if_up(s, mac)) {
		logk("no WiFi link / cannot bring " WN_IFACE " up");
		goto stop;
	}
	close(s);
	s = -1;
	have_lease = !lease_read(&l);
	if (have_lease && !l.fixed) {
		/*
		 * After a power-on (not a wake) nobody renewed the lease: wait
		 * for the reason (xr871d writes it long before the link is up)
		 * and leave a cold boot to ifup, so a stale address never gets
		 * onto the interface.
		 */
		while (!why[0] && now_ms() < end) {
			reason(why, sizeof(why));
			if (!why[0])
				usleep(10000);
		}
		if (!strcmp(why, "cold")) {
			logk("cold boot: last lease not used, left to ifup");
			goto stop;
		}
	}
	if (have_lease) {
		net_apply(&l);
		logk("address %s (last lease)", inet_ntoa(*(struct in_addr *)&l.ip));
	} else if (!dhcp(mac, &l)) {
		net_apply(&l);
		logk("address %s (DHCP)", inet_ntoa(*(struct in_addr *)&l.ip));
	} else {
		logk("no DHCP lease");
		goto stop;
	}

	while (!why[0] && now_ms() < end) {
		reason(why, sizeof(why));
		if (!why[0])
			usleep(10000);
	}
	logk("wake reason %s", why[0] ? why : "unknown");
	if (!notify || !why[0] || !reason_wanted(why))
		goto stop;

	s = tcp_connect(c.host, c.port, have_lease ? 1500 : 5000);
	if (s < 0 && have_lease && !l.fixed) {
		logk("broker not reachable with the last lease, trying DHCP");
		if (!dhcp(mac, &l)) {
			net_apply(&l);
			logk("address %s (DHCP)", inet_ntoa(*(struct in_addr *)&l.ip));
			s = tcp_connect(c.host, c.port, 5000);
		}
	}
	if (s < 0) {
		logk("cannot reach the broker");
		goto stop;
	}
	read_small("/etc/hostname", host, sizeof(host));
	host[strcspn(host, " \t\r\n")] = 0;
	for (n = 0; host[n]; n++)	/* goes into JSON unescaped */
		if (!strchr("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-_", host[n]))
			host[n] = '_';
	/* own id: the camera's regular MQTT client must not be kicked off */
	snprintf(cid, sizeof(cid), "%s-wake", c.client[0] ? c.client : (host[0] ? host : "thingino"));
	if (mqtt_connect(s, &c, cid)) {
		close(s);
		return 1;
	}
	logk("broker connected");
	n = snprintf(ev, sizeof(ev),
		     "{\"event\":\"wake\",\"reason\":\"%s\",\"host\":\"%s\",\"uptime_ms\":%ld,\"photo\":%s}",
		     why, host, now_ms(), jfd >= 0 ? "true" : "false");
	if (mqtt_publish(s, c.topic, ev, n, 1)) {
		logk("event not acknowledged");
		close(s);
		return 1;
	}
	logk("event published");
	jpeg = jpeg_take(jfd, &jlen);
	if (jfd >= 0 && !jpeg)
		logk("no photo to send");
	if (jpeg) {
		if (mqtt_publish(s, c.topic_photo, jpeg, jlen, 2))
			logk("photo not acknowledged");
		else
			logk("photo published (%u bytes)", (unsigned)jlen);
	}
	send_all(s, "\xe0\x00", 2);	/* DISCONNECT */
	close(s);
	free(jpeg);
	return 0;
stop:
	if (jpid > 0)
		kill(jpid, SIGTERM);
	return 0;
}
