#!/bin/sh
# shellcheck disable=SC1091

# uhttpd answers a valid session itself (-G). API keys, trusted addresses and
# requests without a login come here.

. /var/www/x/auth.sh
require_auth

case "$REQUEST_METHOD" in
	GET | HEAD) ;;
	*)
		printf 'Status: 405 Method Not Allowed\r\nAllow: GET, HEAD\r\nConnection: close\r\n\r\n'
		exit 0
		;;
esac

# The page takes this file for proof that no password has to be changed.
if [ "$SESSION_IS_DEFAULT_PASSWORD" = true ]; then
	printf 'Status: 403 Forbidden\r\nContent-Type: application/json\r\nCache-Control: no-store\r\n\r\n'
	printf '{"error":{"code":403,"message":"The default password has to be changed first"}}\n'
	exit 0
fi

STATE_FILE=/run/agent/state.json

if [ -r "$STATE_FILE" ]; then
	# The page compares the file's time with this one.
	printf 'Status: 200 OK\r\nDate: %s\r\n' "$(date -u '+%a, %d %b %Y %H:%M:%S GMT')"
	printf 'Content-Type: application/json\r\nCache-Control: no-store\r\n\r\n'
	[ "$REQUEST_METHOD" = HEAD ] || cat "$STATE_FILE"
else
	printf 'Status: 503 Service Unavailable\r\nContent-Type: application/json\r\nCache-Control: no-store\r\n\r\n'
	printf '{"error":{"code":503,"message":"No state: the agent is not running"}}\n'
fi
