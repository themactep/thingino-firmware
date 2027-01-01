#!/bin/sh
# Read and set the RTSP/ONVIF credentials served by the raptor stack.
#
# The RTSP server (rsd) enables digest authentication when BOTH rtsp
# username and password are set; with either unset the streams and the
# ONVIF service are anonymous. The ONVIF daemon reads the same pair from
# /etc/raptor.conf, so one save updates both. This endpoint reports the
# effective state and lets the access page change the credential pair.

# shellcheck disable=SC1091,SC2317,SC2329  # auth.sh is installed on the camera, not in the build tree; cleanup runs via trap
. /var/www/x/auth.sh
require_auth

emit_json() {
	status="$1"
	shift
	[ -n "$status" ] && printf 'Status: %s\r\n' "$status"
	cat <<EOF
Content-Type: application/json
Cache-Control: no-store
Pragma: no-cache
Connection: close

$1
EOF
	exit 0
}

json_error() {
	status="${1:-400 Bad Request}"
	text="$2"
	code="${3:-error}"
	emit_json "$status" "$(printf '{"error":{"code":"%s","message":"%s"}}' "$(json_escape "$code")" "$(json_escape "$text")")"
}

json_escape() {
	printf '%s' "$1" | sed \
		-e 's/\\/\\\\/g' \
		-e 's/"/\\"/g' \
		-e 's/\r/\\r/g' \
		-e 's/\n/\\n/g'
}

conf_get() {
	raptorctl config get "$1" "$2" 2>/dev/null
}

read_config() {
	username=$(conf_get rtsp username)
	password=$(conf_get rtsp password)
	rtsp_port=$(conf_get rtsp port)
	[ -n "$rtsp_port" ] || rtsp_port="554"
	endpoint_main=$(conf_get rtsp endpoint_main)
	[ -n "$endpoint_main" ] || endpoint_main="ch0"
	endpoint_sub=$(conf_get rtsp endpoint_sub)
	[ -n "$endpoint_sub" ] || endpoint_sub="ch1"
	onvif_port=$(jct /etc/onvif.json get server.port 2>/dev/null)
	[ -n "$onvif_port" ] || onvif_port="80"
}

send_config() {
	printf '{"username":"%s","password":"%s","rtsp_port":"%s","endpoint_main":"%s","endpoint_sub":"%s","onvif_port":"%s"}\n' \
		"$(json_escape "$username")" \
		"$(json_escape "$password")" \
		"$(json_escape "$rtsp_port")" \
		"$(json_escape "$endpoint_main")" \
		"$(json_escape "$endpoint_sub")" \
		"$(json_escape "$onvif_port")"
}

read_body() {
	req_file=$(mktemp /tmp/access-body.XXXXXX)
	if [ -n "$CONTENT_LENGTH" ]; then
		dd bs=1 count="$CONTENT_LENGTH" 2>/dev/null >"$req_file"
	else
		cat >"$req_file"
	fi
}

cleanup() {
	if [ -n "$req_file" ]; then
		rm -f "$req_file"
	fi
}

update_credentials() {
	new_username=$(jct "$req_file" get username 2>/dev/null)
	new_password=$(jct "$req_file" get password 2>/dev/null)

	[ -n "$new_username" ] || json_error "400 Bad Request" "Username is required" "missing_username"
	[ -n "$new_password" ] || json_error "400 Bad Request" "Password is required (digest authentication needs both fields)" "missing_password"

	# Fail before writing anything if the tools are missing.
	command -v raptorctl >/dev/null 2>&1 || json_error "500 Internal Server Error" "raptorctl not available" "no_raptorctl"
	command -v jct >/dev/null 2>&1 || json_error "500 Internal Server Error" "jct not available" "no_jct"

	raptorctl config set rtsp username "$new_username" >/dev/null 2>&1
	raptorctl config set rtsp password "$new_password" >/dev/null 2>&1
	raptorctl config save >/dev/null 2>&1 || json_error "500 Internal Server Error" "Saving /etc/raptor.conf failed" "save_failed"

	# rsd reads the credential pair once at startup; restart the RTSP stack so
	# the new credentials take effect immediately. wsd_simple_server also reads
	# the pair once at startup (load_streamer_auth() in its conf parsing), and
	# S31raptor does not touch it - restart it too when the onvif package is
	# installed, so one save really updates both services.
	if command -v agentctl >/dev/null 2>&1; then
		agentctl restart-streamer >/dev/null 2>&1
	elif [ -x /etc/init.d/S31raptor ]; then
		/etc/init.d/S31raptor restart >/dev/null 2>&1
	fi
	if [ -x /etc/init.d/S96onvif_discovery ]; then
		/etc/init.d/S96onvif_discovery restart >/dev/null 2>&1
	fi

	emit_json "" '{"status":"ok"}'
}

trap cleanup EXIT

case "$REQUEST_METHOD" in
	POST)
		read_body
		update_credentials
		;;
	GET | "")
		read_config
		emit_json "" "$(send_config)"
		;;
	*)
		json_error "405 Method Not Allowed" "Unsupported method" "unsupported_method"
		;;
esac
