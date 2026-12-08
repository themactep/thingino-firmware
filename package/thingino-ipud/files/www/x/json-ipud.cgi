#!/bin/sh
# shellcheck disable=SC1091,SC3043

. /var/www/x/auth.sh
require_auth

# the stream and the status poll are answered before the config is read
case "$REQUEST_METHOD:$QUERY_STRING" in
	GET:*a=stream* | :*a=stream*)
		printf 'Status: 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-store\r\n\r\nretry: 15000\n\n'
		[ -S /run/ipud.sock ] && /usr/bin/ipucat 2>/dev/null | awk '{ printf "data: %s\n\n", $0; fflush() }'
		printf 'data: {"running":false}\n\n'
		exit 0
		;;
	GET:*a=status* | :*a=status*)
		printf 'Status: 200 OK\r\nContent-Type: application/json\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n'
		if [ -s /run/ipud/status.json ]; then cat /run/ipud/status.json; else printf '{"running":false}\n'; fi
		exit 0
		;;
esac

CONFIG_FILE="${THINGINO_CONFIG:-/etc/thingino.json}"
DEFAULTS_FILE=/usr/share/thingino-defaults/45-ipud.json
STATUS=/run/ipud/status.json
REQ_FILE=""
MERGED=""
trap 'rm -f ${REQ_FILE:+"$REQ_FILE"} ${MERGED:+"$MERGED" "$MERGED.in"}' EXIT

# shellcheck disable=SC2034 # read by ipud-paths
IPUD_CONFIG="$CONFIG_FILE"
. /usr/libexec/ipud-paths

send_json() {
	printf 'Status: %s\r\n' "${2:-200 OK}"
	printf 'Content-Type: application/json\r\n'
	printf 'Cache-Control: no-store\r\n'
	printf 'Connection: close\r\n'
	printf '\r\n'
	printf '%s\n' "$1"
	exit 0
}

esc() {
	printf '%s' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g'
}

status_json() {
	if [ -s "$STATUS" ]; then
		cat "$STATUS"
	else
		printf '{"running":false}'
	fi
}

bool_file() {
	[ -n "$1" ] && [ -f "$1" ] && printf true || printf false
}

merged_config() {
	local cfg
	MERGED=$(mktemp /tmp/ipud-cfg.XXXXXX)
	if [ -f "$DEFAULTS_FILE" ]; then cp "$DEFAULTS_FILE" "$MERGED"; else echo '{}' >"$MERGED"; fi
	cfg=$(jct "$CONFIG_FILE" get ipud 2>/dev/null)
	case "$cfg" in
		"" | null) ;;
		*)
			printf '{"ipud":%s}\n' "$cfg" >"$MERGED.in"
			jct "$MERGED" import "$MERGED.in" >/dev/null 2>&1
			rm -f "$MERGED.in"
			;;
	esac
	cfg=$(jct "$MERGED" get ipud 2>/dev/null)
	rm -f "$MERGED"
	case "$cfg" in "" | null) cfg='{}' ;; esac
	printf '%s' "$cfg"
}

sd_models_json() {
	ipud_sd_models "$1" | {
		sep=
		while read -r n; do
			printf '%s"%s"' "$sep" "$(esc "$n")"
			sep=,
		done
	}
}

full_json() {
	local sd builtin
	ipud_resolve
	sd=$(ipud_get sd_dir)
	builtin=false
	[ -f "$IPUD_BUILTIN/model.img" ] && builtin=true
	printf '{"config":%s,' "$(merged_config)"
	printf '"resolved":{"source":"%s","firmware":"%s","model":"%s","labels":"%s","labels_file":%s,"missing":"%s"},' \
		"$(esc "$IPUD_SOURCE")" "$(esc "$IPUD_FW")" "$(esc "$IPUD_MODEL")" "$(esc "$IPUD_LABELS")" \
		"$([ "$IPUD_LABELS_FILE" = 1 ] && echo true || echo false)" "$(esc "$IPUD_MISSING")"
	printf '"available":{"builtin":%s,"sd_dir":"%s","sd_found":%s,"sd_models":[%s],"sd_firmware":%s},' \
		"$builtin" "$(esc "$sd")" "$([ -n "$sd" ] && [ -d "$sd" ] && echo true || echo false)" \
		"$(sd_models_json "$sd")" "$(bool_file "$sd/ipu_firmware.bin")"
	printf '"files":{"firmware":%s,"model":%s},"status":%s}' \
		"$(bool_file "$IPUD_FW")" "$(bool_file "$IPUD_MODEL")" "$(status_json | tr -d '\n')"
}

case "$REQUEST_METHOD" in
	GET | "")
		case "$QUERY_STRING" in
			*a=status*) send_json "$(status_json | tr -d '\n')" ;;
			*) send_json "$(full_json)" ;;
		esac
		;;
	POST)
		REQ_FILE=$(mktemp /tmp/ipud-req.XXXXXX)
		if [ -n "$CONTENT_LENGTH" ] && [ "$CONTENT_LENGTH" -gt 0 ]; then
			dd bs=1 count="$CONTENT_LENGTH" 2>/dev/null >"$REQ_FILE"
		else
			cat >"$REQ_FILE"
		fi
		grep -q '"ipud"' "$REQ_FILE" ||
			send_json '{"error":{"code":400,"message":"expected {\"ipud\":{...}}"}}' "400 Bad Request"
		jct "$CONFIG_FILE" import "$REQ_FILE" >/dev/null 2>&1 ||
			send_json '{"error":{"code":500,"message":"could not save /etc/thingino.json"}}' "500 Internal Server Error"
		# restart in the background: stop waits for ipud to leave the IPU
		/etc/init.d/S35ipud restart >/dev/null 2>&1 &
		send_json "$(full_json)"
		;;
	*)
		send_json '{"error":{"code":405,"message":"Method not allowed"}}' "405 Method Not Allowed"
		;;
esac
