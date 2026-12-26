#!/bin/sh
# Read or set the RTSP/ONVIF login ([rtsp] username/password) and restart rsd.

# shellcheck disable=SC1091  # auth.sh is installed on the camera, not in the build tree
. /var/www/x/auth.sh
require_auth

ONVIF_CONFIG="/etc/onvif.json"
MAX_LEN=64
REQ_FILE=""

# shellcheck disable=SC2329  # run by the EXIT trap
cleanup() {
	[ -n "$REQ_FILE" ] && rm -f "$REQ_FILE"
}
trap cleanup EXIT

json_escape() {
	printf '%s' "$1" | awk '
		BEGIN { for (i = 1; i < 32; i++) esc[sprintf("%c", i)] = sprintf("\\u%04x", i) }
		{
			if (NR > 1) printf "\\n"
			n = length($0)
			for (i = 1; i <= n; i++) {
				c = substr($0, i, 1)
				if (c == "\\" || c == "\"") printf "\\%s", c
				else if (c in esc) printf "%s", esc[c]
				else printf "%s", c
			}
		}'
}

send_json() {
	printf 'Status: %s\r\n' "${2:-200 OK}"
	printf 'Content-Type: application/json\r\n'
	printf 'Cache-Control: no-store\r\n'
	printf 'Connection: close\r\n'
	printf '\r\n'
	printf '%s\n' "$1"
	exit 0
}

json_error() {
	send_json "{\"error\":{\"message\":\"$(json_escape "$1")\"}}" "${2:-400 Bad Request}"
}

rtsp_get() {
	value=$(raptorctl config get rtsp "$1" 2>/dev/null) || value=""
	printf '%s' "${value:-$2}"
}

valid_credential() {
	[ -n "$1" ] || return 1
	[ "${#1}" -le "$MAX_LEN" ] || return 1
	case "$1" in
		*[!!-~]*) return 1 ;;
	esac
	return 0
}

handle_get() {
	username=$(rtsp_get username "")
	password=$(rtsp_get password "")
	tls=$(rtsp_get tls false)
	case "$tls" in
		true | 1 | yes | on) tls=true default_port=322 ;;
		*) tls=false default_port=554 ;;
	esac
	port=$(rtsp_get port "$default_port")
	endpoint_main=$(rtsp_get endpoint_main stream0)
	endpoint_sub=$(rtsp_get endpoint_sub stream1)
	onvif_port=$(jct "$ONVIF_CONFIG" get server.port 2>/dev/null)
	case "$onvif_port" in
		"" | null) onvif_port=80 ;;
	esac

	send_json "$(printf '{"username":"%s","password":"%s","rtsp_port":"%s","tls":%s,"endpoint_main":"%s","endpoint_sub":"%s","onvif_port":"%s"}' \
		"$(json_escape "$username")" \
		"$(json_escape "$password")" \
		"$(json_escape "$port")" \
		"$tls" \
		"$(json_escape "$endpoint_main")" \
		"$(json_escape "$endpoint_sub")" \
		"$(json_escape "$onvif_port")")"
}

handle_post() {
	REQ_FILE=$(mktemp /tmp/config-rtsp-req.XXXXXX)
	if [ -n "$CONTENT_LENGTH" ]; then
		dd bs=1 count="$CONTENT_LENGTH" 2>/dev/null >"$REQ_FILE"
	else
		cat >"$REQ_FILE"
	fi
	username=$(jct "$REQ_FILE" get username 2>/dev/null)
	password=$(jct "$REQ_FILE" get password 2>/dev/null)

	valid_credential "$username" ||
		json_error "Username: 1 to $MAX_LEN printable characters, no spaces"
	case "$username" in
		*[:\"\\]*) json_error "Username: no colon, double quote or backslash" ;;
	esac
	valid_credential "$password" ||
		json_error "Password: 1 to $MAX_LEN printable characters, no spaces"

	raptorctl config set rtsp username "$username" >/dev/null 2>&1 ||
		json_error "Could not save the username" "500 Internal Server Error"
	raptorctl config set rtsp password "$password" >/dev/null 2>&1 ||
		json_error "Could not save the password" "500 Internal Server Error"

	raptorctl rsd restart >/dev/null 2>&1 ||
		json_error "Saved, but the RTSP server did not restart" "500 Internal Server Error"

	send_json '{"status":"ok"}'
}

command -v raptorctl >/dev/null 2>&1 || json_error "raptorctl not available" "500 Internal Server Error"

case "$REQUEST_METHOD" in
	GET | "") handle_get ;;
	POST) handle_post ;;
	*) json_error "Method not allowed" "405 Method Not Allowed" ;;
esac
