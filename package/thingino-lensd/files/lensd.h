/* lensd.h -- what lensd.c shares with the autofocus feed (af.h). */
#ifndef LENSD_H
#define LENSD_H

#include <stddef.h>

extern int verbose;

void logm(int prio, const char *fmt, ...);
long now_ms(void);
void put(int fd, const unsigned char *b, size_t n);
void sum_tail(unsigned char *b, size_t n);

#endif
