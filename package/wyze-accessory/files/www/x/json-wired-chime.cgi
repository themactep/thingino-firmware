#!/bin/sh
# shellcheck disable=SC1091
#
# json-wired-chime.cgi - Wyze Video Doorbell v2 wired chime status and settings
# POST actions: test (ms), safe,
#               save (enabled, type, pulse_ms, digital_ms, require_ok,
#                     delay_ms, cooldown_ms, step_ms, recover_ms)
#

. /var/www/x/auth.sh
require_auth

CONFIG_FILE="/etc/thingino.json"
CTL="/usr/sbin/wired_chime_ctl"

json_escape() {
	printf '%s' "$1" | tr '\n' '\r' | sed \
		-e 's/\\/\\\\/g' \
		-e 's/"/\\"/g' \
		-e 's/\r/\\n/g'
}

send_json() {
	status="${2:-200 OK}"
	printf 'Status: %s\n' "$status"
	printf 'Content-Type: application/json\n'
	printf 'Cache-Control: no-store\n'
	printf 'Pragma: no-cache\n'
	printf 'Connection: close\n\n'
	printf '%s\n' "$1"
	exit 0
}

json_error() {
	code="${1:-400}"
	message="$2"
	send_json "{\"error\":{\"code\":$code,\"message\":\"$(json_escape "$message")\"}}" "${3:-400 Bad Request}"
}

is_num() {
	case "$1" in
		"" | *[!0-9]* | 0?*) return 1 ;;
	esac
}

# Top-level scalars of a config object as "key value" lines, one jct call.
cfg_object() {
	jct "$CONFIG_FILE" get "$1" 2>/dev/null |
		sed -n 's/^  "\([a-z0-9_]*\)": *"\{0,1\}\([^",]*\)"\{0,1\},\{0,1\}$/\1 \2/p'
}

# Settings as JSON; numbers fall back to the script's defaults.
settings_json() {
	enabled=false type=mechanical require_ok=true
	pulse_ms=200 digital_ms=1000 delay_ms=0 cooldown_ms=2000 step_ms=30 recover_ms=1000
	while read -r k v; do
		case "$k" in
			enabled) [ "$v" = "true" ] && enabled=true ;;
			require_ok) [ "$v" = "false" ] && require_ok=false ;;
			type) [ "$v" = "digital" ] && type=digital ;;
			pulse_ms) is_num "$v" && pulse_ms=$v ;;
			digital_ms) is_num "$v" && digital_ms=$v ;;
			delay_ms) is_num "$v" && delay_ms=$v ;;
			cooldown_ms) is_num "$v" && cooldown_ms=$v ;;
			step_ms) is_num "$v" && step_ms=$v ;;
			recover_ms) is_num "$v" && recover_ms=$v ;;
		esac
	done <<-EOF
		$(cfg_object wired_chime)
	EOF
	printf '{"enabled":%s,"type":"%s","require_ok":%s,"pulse_ms":%s,"digital_ms":%s,"delay_ms":%s,"cooldown_ms":%s,"step_ms":%s,"recover_ms":%s}\n' \
		"$enabled" "$type" "$require_ok" "$pulse_ms" "$digital_ms" "$delay_ms" "$cooldown_ms" "$step_ms" "$recover_ms"
}

recent_log() {
	logread 2>/dev/null | grep 'wired-chime' | tail -n 20
}

handle_get() {
	[ -x "$CTL" ] || json_error 404 "wired chime support is not installed" "404 Not Found"
	status=$("$CTL" status 2>/dev/null)
	[ -n "$status" ] || status=null
	send_json "{\"settings\":$(settings_json),\"status\":$status,\"log\":\"$(json_escape "$(recent_log)")\"}"
}

read_body() {
	case "$CONTENT_LENGTH" in
		*[!0-9]*) json_error 400 "Invalid Content-Length" ;;
	esac
	REQ_FILE=$(mktemp /tmp/wired-chime-req.XXXXXX)
	trap 'rm -f "$REQ_FILE"' EXIT
	if [ -n "$CONTENT_LENGTH" ] && [ "$CONTENT_LENGTH" -gt 0 ]; then
		dd bs=1 count="$CONTENT_LENGTH" 2>/dev/null >"$REQ_FILE"
	else
		cat >"$REQ_FILE"
	fi
}

get_field() {
	jct "$REQ_FILE" get "$1" 2>/dev/null | tr -d '"' | tr -d '\r\n'
}

# <name> <value> <max>: a whole number from 0 to max
check_int() {
	case "$2" in
		"" | *[!0-9]* | 0?*) json_error 400 "$1 must be a whole number" ;;
	esac
	[ "${#2}" -le 6 ] && [ "$2" -le "$3" ] || json_error 400 "$1 must be from 0 to $3"
}

do_save() {
	enabled=$(get_field enabled)
	type=$(get_field type)
	require_ok=$(get_field require_ok)
	case "$enabled" in
		true | false) ;;
		*) json_error 400 "enabled must be true or false" ;;
	esac
	case "$require_ok" in
		true | false) ;;
		*) json_error 400 "require_ok must be true or false" ;;
	esac
	case "$type" in
		mechanical | digital) ;;
		*) json_error 400 "type must be mechanical or digital" ;;
	esac
	pulse_ms=$(get_field pulse_ms)
	digital_ms=$(get_field digital_ms)
	delay_ms=$(get_field delay_ms)
	cooldown_ms=$(get_field cooldown_ms)
	step_ms=$(get_field step_ms)
	recover_ms=$(get_field recover_ms)
	# Limits match wired_chime_ctl, which clamps to them as well.
	check_int pulse_ms "$pulse_ms" 2000
	check_int digital_ms "$digital_ms" 10000
	check_int delay_ms "$delay_ms" 5000
	check_int cooldown_ms "$cooldown_ms" 60000
	check_int step_ms "$step_ms" 500
	check_int recover_ms "$recover_ms" 5000

	for kv in "enabled=$enabled" "type=$type" "require_ok=$require_ok" \
		"pulse_ms=$pulse_ms" "digital_ms=$digital_ms" "delay_ms=$delay_ms" \
		"cooldown_ms=$cooldown_ms" "step_ms=$step_ms" "recover_ms=$recover_ms"; do
		jct "$CONFIG_FILE" set "wired_chime.${kv%%=*}" "${kv#*=}" >/dev/null 2>&1 ||
			json_error 500 "failed to save ${kv%%=*}" "500 Internal Server Error"
	done
	# Starts or stops the monitor to match the enabled setting.
	[ -x /etc/init.d/S15wired-chime ] && /etc/init.d/S15wired-chime restart >/dev/null 2>&1
	send_json "{\"status\":\"ok\",\"settings\":$(settings_json)}"
}

handle_post() {
	read_body
	action=$(get_field action)
	case "$action" in
		test)
			ms=$(get_field ms)
			[ -n "$ms" ] && check_int ms "$ms" 10000
			# shellcheck disable=SC2086
			output=$("$CTL" test $ms 2>&1) ||
				json_error 503 "${output:-ring failed}" "503 Service Unavailable"
			send_json "{\"status\":\"ok\",\"message\":\"$(json_escape "$output")\",\"state\":$("$CTL" status 2>/dev/null || echo null)}"
			;;
		safe)
			"$CTL" safe >/dev/null 2>&1
			send_json "{\"status\":\"ok\",\"state\":$("$CTL" status 2>/dev/null || echo null)}"
			;;
		save)
			do_save
			;;
		*)
			json_error 400 "Unknown action"
			;;
	esac
}

case "$REQUEST_METHOD" in
	GET) handle_get ;;
	POST) handle_post ;;
	*) json_error 405 "Method not allowed" "405 Method Not Allowed" ;;
esac
