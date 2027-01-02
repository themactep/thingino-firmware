/* af_none.c -- lensd without an autofocus feed (af.h): Pelco-D heads, -P. */
#include <syslog.h>

#include "af.h"
#include "lensd.h"

const char af_opts[] = "";
const char af_usage[] = "";

int af_option(int opt, const char *arg)
{
	(void)opt;
	(void)arg;
	return 0;
}

int af_start(int fd)
{
	(void)fd;
	logm(LOG_ERR, "this lensd has no autofocus feed; run it with -P");
	return -1;
}

void af_frame(int fd, int hz)
{
	(void)fd;
	(void)hz;
}

void af_check(void)
{
}

int af_command(const char *cmd)
{
	(void)cmd;
	return 0;
}
