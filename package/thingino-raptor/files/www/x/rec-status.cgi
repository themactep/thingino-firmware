#!/bin/sh
# Live recorder status for the Recording page REC button.
# Probes rmr's ctrl socket via "raptorctl rmr status"; rmr answers with JSON
# (recording, clip, mode, file, frames, dropped, bytes). The raw response is
# embedded so the page can show live state without scraping text.
# shellcheck disable=SC1091

. /var/www/x/auth.sh
require_auth

send_json() {
	status="${2:-200 OK}"
	printf 'Status: %s\n' "$status"
	cat <<EOF
Content-Type: application/json
Cache-Control: no-store
Pragma: no-cache
Connection: close

$1
EOF
	exit 0
}

status_json() {
	raptorctl rmr status 2>/dev/null
}

status_body() {
	raw=$(status_json)
	case "$raw" in
		*'"recording"'*) printf '%s' "$raw" ;;
		*) printf 'null' ;;
	esac
}

build_payload() {
	if pidof rmr >/dev/null 2>&1; then
		raw=$(status_body)
		printf '{"running":true,"status":%s}' "$raw"
	else
		printf '{"running":false,"status":null}'
	fi
}

send_json "{\"ok\":true,\"data\":$(build_payload)}"
