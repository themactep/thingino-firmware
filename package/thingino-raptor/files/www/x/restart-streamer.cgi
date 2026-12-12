#!/bin/sh
# Restart the raptor streamer stack.

# shellcheck disable=SC1091  # auth.sh is installed on the camera, not in the build tree
. /var/www/x/auth.sh
require_auth

printf 'Status: 200 OK\r\n'
printf 'Content-Type: application/json\r\n'
printf 'Cache-Control: no-store\r\n'
printf 'Connection: close\r\n'
printf '\r\n'

# agentctl checks the init script's status and drops the agent's cached reads.
if command -v agentctl >/dev/null 2>&1; then
	agentctl restart-streamer >/dev/null 2>&1
	rc=$?
elif [ -x /etc/init.d/S31raptor ]; then
	/etc/init.d/S31raptor restart >/dev/null 2>&1
	rc=$?
else
	printf '{"error":{"message":"raptor restart unavailable"}}\n'
	exit 0
fi

if [ "$rc" -eq 0 ]; then
	printf '{"status":"ok"}\n'
else
	printf '{"error":{"message":"the restart exited with status %s"}}\n' "$rc"
fi
