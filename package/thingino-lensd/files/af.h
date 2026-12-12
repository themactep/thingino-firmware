/*
 * af.h -- lensd's autofocus feed: what an autofocus head needs from the SoC
 * every frame. lensd runs it unless started with -P (a Pelco-D head that
 * needs nothing). af_none.c is the build without one; a SoC that can feed a
 * head has its own file.
 */
#ifndef LENSD_AF_H
#define LENSD_AF_H

extern const char af_opts[];	/* the feed's getopt letters */
extern const char af_usage[];	/* and their usage, for lensd's */

int af_option(int opt, const char *arg);	/* 1: the option was the feed's */
int af_start(int fd);				/* -1: no feed; lensd exits */
void af_frame(int fd, int hz);			/* once a frame */
void af_check(void);				/* every 5 s */
int af_command(const char *cmd);		/* 1: a FIFO command of the feed's */

#endif
