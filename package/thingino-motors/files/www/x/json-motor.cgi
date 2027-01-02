#!/bin/sh
# shellcheck disable=SC1091,SC2329,SC3043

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

# d, x, y, n, l, description and order from the query string: each value is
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
			l) l=$value ;;
		esac
	done
	[ -n "$noglob" ] || set +f
}

d='' x='' y='' n='' l='' description='' order=''
read_query

json_escape() {
	printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g'
}

[ -z "$x" ] && x=0
[ -z "$y" ] && y=0
[ -z "$d" ] && d="g"

emit_status() {
	local payload
	if ! payload=$(motors status --json 2>/dev/null); then
		json_error "motors-status-failed"
	fi
	json_ok "${payload%"${payload##*[![:space:]]}"}"
}

# The daemon answers {"ok":true,...}; pass its fields on without the ok.
strip_ok() {
	printf '%s' "$1" | sed 's/^{"status":"ok",*/{/'
}

case "$d" in
	g) motors move "$x" "$y" >/dev/null || json_error "motors-move-failed" ;;
	c)
		# Hold-to-move: the page renews this about every 250 ms, and the
		# daemon stops by itself when the lease (l, ms) runs out.
		[ -n "$l" ] || l=500
		motors continuous "$x" "$y" --lease "$l" >/dev/null || json_error "motors-continuous-failed"
		;;
	r) motors calibrate >/dev/null || json_error "motors-calibrate-failed" ;;
	h | x) motors goto "$x" "$y" >/dev/null || json_error "motors-goto-failed" ;;
	s) motors stop >/dev/null ;;
	b) motors home >/dev/null || json_error "motors-home-failed" ;;
	i | j)
		payload=$(motors status --json 2>/dev/null) || json_error "motors-status-failed"
		json_ok "$(strip_ok "$payload" | tr -d '\r\n')"
		;;
	pg)
		# [{"id":N,"description":"..","x":N,"y":N}]
		payload=$(motors preset list --json 2>/dev/null) || json_error "preset-list-failed"
		json_ok "$(strip_ok "$payload" | tr -d '\r\n')"
		;;
	ps)
		# Save the current position as a preset (auto slot)
		[ -n "$description" ] || json_error "preset-description-required"
		output=$(motors preset save -1 "$description" 2>&1) || json_error "preset-save-failed"
		json_ok "{\"status\":\"$(json_escape "$output")\"}"
		;;
	pr)
		# Move to a preset
		[ -n "$n" ] || json_error "preset-number-required"
		motors preset goto "$n" >/dev/null 2>&1 || json_error "preset-run-failed"
		json_ok "{\"status\":\"preset $(json_escape "$n") run\"}"
		;;
	pd)
		# Delete a preset
		[ -n "$n" ] || json_error "preset-number-required"
		motors preset delete "$n" >/dev/null 2>&1
		json_ok "{\"status\":\"preset $(json_escape "$n") deleted\"}"
		;;
	pu)
		# Update an existing preset's description and coordinates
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
		motors preset save "$n" "$description" "$x" "$y" >/dev/null 2>&1 || json_error "preset-update-failed"
		json_ok "{\"status\":\"preset $(json_escape "$n") updated\"}"
		;;
	po)
		# Reorder presets: order is a comma-separated list of preset ids.
		# Ids are stable; only the array order changes.
		[ -n "$order" ] || json_error "preset-order-required"
		motors preset order "$order" >/dev/null 2>&1 || json_error "preset-reorder-failed"
		json_ok "{\"status\":\"Presets reordered.\"}"
		;;
	*)
		json_error "motors-command-unsupported"
		;;
esac

emit_status
