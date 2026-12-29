/* lensd.h -- what lensd.c shares with the autofocus feed (af.h). */
#ifndef LENSD_H
#define LENSD_H

#include <stddef.h>

extern int verbose;

void logm(int prio, const char *fmt, ...) __attribute__((format(printf, 2, 3)));
/* A point in time, ms since the boot. Not a long: that has 32 bits here and turns
 * negative after 24.9 days. */
typedef long long ms_t;

ms_t now_ms(void);
void put(int fd, const unsigned char *b, size_t n);
void sum_tail(unsigned char *b, size_t n);

#endif
