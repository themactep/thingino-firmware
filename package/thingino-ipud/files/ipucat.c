/* ipucat.c - print ipud's detection stream (one JSON line per inference).
 *
 *   ipucat [-n lines] [socket]      (default /run/ipud.sock)
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/socket.h>
#include <sys/un.h>

int main(int argc, char **argv)
{
    long max = 0;
    int opt;
    while ((opt = getopt(argc, argv, "n:")) != -1) {
        if (opt == 'n') max = atol(optarg);
        else { fprintf(stderr, "usage: %s [-n lines] [socket]\n", argv[0]); return 2; }
    }
    const char *path = optind < argc ? argv[optind] : "/run/ipud.sock";
    struct sockaddr_un a;
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    memset(&a, 0, sizeof a);
    a.sun_family = AF_UNIX;
    snprintf(a.sun_path, sizeof a.sun_path, "%s", path);
    if (fd < 0 || connect(fd, (struct sockaddr *)&a, sizeof a)) { perror(path); return 1; }

    char buf[8192];
    long lines = 0;
    ssize_t n;
    while ((n = read(fd, buf, sizeof buf)) > 0) {
        fwrite(buf, 1, (size_t)n, stdout);
        fflush(stdout);
        for (ssize_t i = 0; i < n; i++) lines += buf[i] == '\n';
        if (max && lines >= max) break;
    }
    close(fd);
    return 0;
}
