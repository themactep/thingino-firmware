#!/bin/sh
# shellcheck disable=SC1091,SC2046,SC2086,SC2329,SC3057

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

# Browser time backs up NTP: AP/portal mode has no upstream to query.
ap_mode=false
if [ "true" = "$(jct /etc/thingino.json get wlan_ap.enabled 2>/dev/null)" ] ||
	[ -e /run/portal_mode ] || [ -e /run/wlan_ap_mode ]; then
	ap_mode=true
fi

ts=""
old_ifs="$IFS"
IFS='&'
# No pathname expansion: a "*" in the query string would otherwise be globbed
# against the CGI's working directory before the digit check below.
set -f
for pair in $QUERY_STRING; do
	if [ "${pair%%=*}" = "ts" ]; then
		ts="${pair#*=}"
	fi
done
set +f
IFS="$old_ifs"

if [ "$ap_mode" != true ] && ntpd -n -q -N; then
	json_ok "Camera time synchronized with NTP server. Time is $(date)"
fi

case "$ts" in
	'' | *[!0-9]*)
		json_error "Synchronization failed: NTP is unreachable and no valid browser time was provided"
		;;
esac
# The page sends milliseconds; the epoch limits below are seconds.
ts=$(((ts + 999) / 1000))

# No RTC: the clock boots at the build date, so only reject garbage.
[ "$ts" -lt 1577836800 ] && json_error "Browser time is implausible"
[ "$ts" -gt 4102444800 ] && json_error "Browser time is implausible"

date -s "@$ts"
json_ok "Camera time synchronized from the browser. Time is $(date)"
