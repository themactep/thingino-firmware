#!/bin/sh
# shellcheck disable=SC1091,SC3043

. /var/www/x/auth.sh
require_auth

CONFIG_FILE="${THINGINO_CONFIG:-/etc/thingino.json}"
DEFAULTS_FILE=/usr/share/thingino-defaults/46-detect.json
STATUS=/run/detectd/status.json
REQ_FILE=""
MERGED=""
trap 'rm -f ${REQ_FILE:+"$REQ_FILE"} ${MERGED:+"$MERGED" "$MERGED.in"}' EXIT

send_json() {
	printf 'Status: %s\r\n' "${2:-200 OK}"
	printf 'Content-Type: application/json\r\n'
	printf 'Cache-Control: no-store\r\n'
	printf 'Connection: close\r\n'
	printf '\r\n'
	printf '%s\n' "$1"
	exit 0
}

status_json() {
	if [ -s "$STATUS" ]; then
		tr -d '\n' <"$STATUS"
	else
		printf '{"running":false}'
	fi
}

merged_config() {
	local cfg
	MERGED=$(mktemp /tmp/detect-cfg.XXXXXX)
	if [ -f "$DEFAULTS_FILE" ]; then cp "$DEFAULTS_FILE" "$MERGED"; else echo '{}' >"$MERGED"; fi
	cfg=$(jct "$CONFIG_FILE" get detect 2>/dev/null)
	case "$cfg" in
		"" | null) ;;
		*)
			printf '{"detect":%s}\n' "$cfg" >"$MERGED.in"
			jct "$MERGED" import "$MERGED.in" >/dev/null 2>&1
			rm -f "$MERGED.in"
			;;
	esac
	cfg=$(jct "$MERGED" get detect 2>/dev/null)
	rm -f "$MERGED"
	case "$cfg" in "" | null) cfg='{}' ;; esac
	printf '%s' "$cfg"
}

full_json() {
	printf '{"config":%s,"status":%s}' "$(merged_config)" "$(status_json)"
}

case "$REQUEST_METHOD" in
	GET | "")
		case "$QUERY_STRING" in
			*a=status*) send_json "$(status_json)" ;;
			*) send_json "$(full_json)" ;;
		esac
		;;
	POST)
		REQ_FILE=$(mktemp /tmp/detect-req.XXXXXX)
		if [ -n "$CONTENT_LENGTH" ] && [ "$CONTENT_LENGTH" -gt 0 ]; then
			dd bs=1 count="$CONTENT_LENGTH" 2>/dev/null >"$REQ_FILE"
		else
			cat >"$REQ_FILE"
		fi
		grep -q '"detect"' "$REQ_FILE" ||
			send_json '{"error":{"code":400,"message":"expected {\"detect\":{...}}"}}' "400 Bad Request"
		jct "$CONFIG_FILE" import "$REQ_FILE" >/dev/null 2>&1 ||
			send_json '{"error":{"code":500,"message":"could not save /etc/thingino.json"}}' "500 Internal Server Error"
		# in the background, so the status below may still be the old one
		/etc/init.d/S36detectd restart >/dev/null 2>&1 &
		send_json "$(full_json)"
		;;
	*)
		send_json '{"error":{"code":405,"message":"Method not allowed"}}' "405 Method Not Allowed"
		;;
esac
