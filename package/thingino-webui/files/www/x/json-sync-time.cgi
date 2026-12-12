#!/bin/sh
# shellcheck disable=SC1091,SC2086,SC2329,SC3043,SC3057

# Check authentication
. /var/www/x/auth.sh
require_auth

http_200() {
	printf 'Status: 200 OK\r\n'
}

http_400() {
	printf 'Status: 400 Bad Request\r\n'
}

http_412() {
	printf 'Status: 412 Precondition Failed\r\n'
}

json_header() {
	printf 'Content-Type: application/json\r\n'
	printf 'Pragma: no-cache\r\n'
	printf 'Expires: %s\r\n' "$(TZ=GMT0 date +'%a, %d %b %Y %T %Z')"
	printf 'Etag: "%s"\r\n' "$(cat /proc/sys/kernel/random/uuid)"
	printf 'Connection: close\r\n'
	printf '\r\n'
}

json_error() {
	http_412
	json_header
	printf '{"error":{"code":412,"message":"%s"}}
' "$1"
	exit 0
}

json_ok() {
	http_200
	json_header
	if [ "{" = "$(printf '%s' "$1" | cut -c1)" ]; then
		printf '{"code":200,"result":"success","message":%s}
' "$1"
	else
		printf '{"code":200,"result":"success","message":"%s"}
' "$1"
	fi
	exit 0
}

wlanap_enabled="$(jct /etc/thingino.json get wlan_ap.enabled 2>/dev/null)"
if [ "true" = "$wlanap_enabled" ]; then
	# ts from the query string: each value is assigned, never evaluated,
	# and any other key is ignored.
	read_query() {
		local pair key value IFS='&' noglob=
		case $- in *f*) noglob=1 ;; esac
		set -f
		for pair in $1; do
			key=${pair%%=*}
			value=
			case "$pair" in
				*=*) value=${pair#*=} ;;
			esac
			case "$key" in
				ts) ts=$value ;;
			esac
		done
		[ -n "$noglob" ] || set +f
	}
	ts=''
	read_query "$QUERY_STRING"
	now=$(date +%s)
	ys=31557600

	[ -z "$ts" ] && json_error "Missing required parameter 'ts'"
	case "$ts" in *[!0-9]*) json_error "Invalid parameter 'ts'" ;; esac
	ts=$(((ts + 999) / 1000))

	[ "$ts" -lt $now ] && json_error "Cannot go back in time: $ts"
	[ "$ts" -gt $((now + ys)) ] && json_error "Time gap is more that a year. It's time to upgrade!"

	date -s "@$ts"
	json_ok "Camera time synchronized from the browser. Time is $(date)"
else
	if ntpd -n -q -N; then
		json_ok "Camera time synchronized with NTP server. Time is $(date)"
	else
		json_error "Synchronization failed!"
	fi
fi
