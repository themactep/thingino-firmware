#!/bin/sh
# shellcheck disable=SC1091

. /var/www/x/auth.sh
require_auth

# SSE bridge: polls prudynt :8080/api/v1/osd-sei and streams as text/event-stream.
# Client connects once and receives push updates; no HTTP polling overhead.

PRUDYNT="http://127.0.0.1:8080/api/v1/osd-sei"
INTERVAL=1

printf "Content-Type: text/event-stream\r\n" || exit 0
printf "Cache-Control: no-cache\r\n"
printf "Connection: keep-alive\r\n"
printf "\r\n" || exit 0

last=""
while true; do
	data=$(curl -sS --connect-timeout 2 --max-time 3 "$PRUDYNT" 2>/dev/null) || data=""
	if [ -n "$data" ] && [ "$data" != "$last" ]; then
		printf "data: %s\n\n" "$data" || exit 0
		last="$data"
	fi
	sleep "$INTERVAL"
done
