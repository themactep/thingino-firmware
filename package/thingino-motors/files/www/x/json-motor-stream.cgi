#!/bin/sh
# shellcheck disable=SC1091,SC3043

# Server-sent events bridge over `motors watch --json`: one event per status
# line the daemon pushes (on every change, and a heartbeat when idle).

# Check authentication
. /var/www/x/auth.sh
require_auth

send_headers() {
	printf 'Status: 200 OK\r\n'
	printf 'Content-Type: text/event-stream\r\n'
	printf 'Cache-Control: no-cache\r\n'
	printf 'Connection: keep-alive\r\n'
	printf '\r\n'
}

send_headers

if ! command -v motors >/dev/null 2>&1; then
	printf 'data: {"error":"motors-binary-missing"}\n\n'
	exit 0
fi

printf 'retry: 2000\n\n'

# When the browser goes away the write fails and the loop ends; the daemon's
# heartbeat makes that happen within seconds even while the motors are idle.
motors watch --json 2>/dev/null | while IFS= read -r line; do
	printf 'data: %s\n\n' "$line" || break
done

printf 'data: {"error":"motors-watch-ended"}\n\n'
