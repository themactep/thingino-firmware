#ifndef AGENT_STATE_H
#define AGENT_STATE_H

#include <sys/types.h>

/* Fork the process that keeps /run/agent/state.json. Returns its pid, or -1.
 * The descriptors are the caller's, closed in the child. */
pid_t agent_state_start(int listen_fd, int client_fd);

#endif
