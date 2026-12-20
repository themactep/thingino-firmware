#!/bin/sh
# shellcheck disable=SC1091,SC2317,SC2329,SC3043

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
	if [ "{" = "$(printf '%.1s' "$1")" ]; then
		printf '{"code":200,"result":"success","message":%s}
' "$1"
	else
		printf '{"code":200,"result":"success","message":"%s"}
' "$1"
	fi
	exit 0
}

# Decode a value ('+' a space, %XX a byte; a NUL or a final newline is
# lost). Backslashes are doubled first, so printf %b expands only %XX.
urldecode() {
	printf '%b' "$(printf '%s' "$1" | sed 's/\\/\\\\/g; s/+/ /g; s/%\([0-9A-Fa-f][0-9A-Fa-f]\)/\\x\1/g')"
}

# d, x, y, n, description and order from the query string: each value is
# decoded and assigned, never evaluated, and any other key is ignored.
read_query() {
	local pair key value IFS='&' noglob=
	case $- in *f*) noglob=1 ;; esac
	set -f
	for pair in $QUERY_STRING; do
		key=${pair%%=*}
		value=
		case "$pair" in
			*=*) value=${pair#*=} ;;
		esac
		case "$value" in
			*[%+]*) value=$(urldecode "$value") ;;
		esac
		case "$key" in
			d) d=$value ;;
			x) x=$value ;;
			y) y=$value ;;
			n) n=$value ;;
			description) description=$value ;;
			order) order=$value ;;
		esac
	done
	[ -n "$noglob" ] || set +f
}

d='' x='' y='' n='' description='' order=''
read_query

json_escape() {
	printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g'
}

[ -z "$x" ] && x=0
[ -z "$y" ] && y=0
[ -z "$d" ] && d="g"

motion_ok() {
	json_ok "$1"
}

case "$d" in
	g)
		motors -d g -x "$x" -y "$y" >/dev/null
		motion_ok "moved"
		;;
	r)
		motors -r >/dev/null
		motion_ok "homing"
		;;
	h | x)
		motors -d h -x "$x" -y "$y" >/dev/null
		motion_ok "moved"
		;;
	s)
		motors -d s >/dev/null
		motion_ok "stopped"
		;;
	b)
		motors -d b >/dev/null
		motion_ok "goback"
		;;
	j)
		payload=$(motors -j 2>/dev/null) || json_error "motors-status-failed"
		json_ok "$payload"
		;;
	pg)
		presets_json=$(jct /etc/thingino.json path '$.motors.presets[*]' --mode values 2>/dev/null)
		[ -n "$presets_json" ] || presets_json='[]'
		json_ok "{\"presets\":$presets_json}"
		;;
	ps)
		[ -n "$description" ] || json_error "preset-description-required"
		output=$(ptz_presets -a -1 "$description" 2>&1) || json_error "preset-save-failed"
		json_ok "{\"status\":\"$(json_escape "$output")\"}"
		;;
	pr)
		[ -n "$n" ] || json_error "preset-number-required"
		output=$(ptz_presets "$n" 2>&1) || json_error "preset-run-failed"
		json_ok "{\"status\":\"preset $(json_escape "$n") run\"}"
		;;
	pd)
		[ -n "$n" ] || json_error "preset-number-required"
		ptz_presets -r "$n" >/dev/null 2>&1
		json_ok "{\"status\":\"preset $(json_escape "$n") deleted\"}"
		;;
	pu)
		[ -n "$n" ] || json_error "preset-number-required"
		[ -n "$description" ] || json_error "preset-description-required"
		# Leading zeros are not JSON numbers; the store would drop the update.
		case "$n" in
			'' | *[!0-9]* | 0?*) json_error "preset-number-invalid" ;;
		esac
		case "$x" in
			'' | *[!0-9]* | 0?*) json_error "preset-x-invalid" ;;
		esac
		case "$y" in
			'' | *[!0-9]* | 0?*) json_error "preset-y-invalid" ;;
		esac
		ptz_presets -a "$n" "$description" "$x" "$y" >/dev/null 2>&1 || json_error "preset-update-failed"
		json_ok "{\"status\":\"preset $(json_escape "$n") updated\"}"
		;;
	po)
		[ -n "$order" ] || json_error "preset-order-required"
		output=$(ptz_presets -o "$order" 2>&1) || json_error "preset-reorder-failed"
		json_ok "{\"status\":\"$(json_escape "$output")\"}"
		;;
	*)
		json_error "motors-command-unsupported"
		;;
esac

json_error "motors-command-unhandled"
