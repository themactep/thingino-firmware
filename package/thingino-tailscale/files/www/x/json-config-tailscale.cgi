#!/bin/sh
# shellcheck disable=SC1091,SC2329,SC3043

# Check authentication
. /var/www/x/auth.sh
require_auth

DOMAIN="tailscale"
CONFIG_FILE="/etc/tailscale.json"
SERVICE="/etc/init.d/S93tailscale"
SOCKET="/run/tailscale/tailscaled.sock"
PIDFILE="/run/tailscale-supervisor.pid"
LOGIN_PIDFILE="/run/tailscale-login.pid"
LOGIN_ERROR="/run/tailscale-login.err"
API="http://local-tailscaled.sock/localapi/v0"
REQ_FILE=""
STATUS_FILE=""

cleanup() {
	[ -n "$REQ_FILE" ] && rm -f "$REQ_FILE"
	[ -n "$STATUS_FILE" ] && rm -f "$STATUS_FILE"
}
trap cleanup EXIT

json_escape() {
	printf '%s' "$1" | tr -d '\000-\037' | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g'
}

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

json_error() {
	send_json "{\"error\":{\"code\":$1,\"message\":\"$(json_escape "$2")\"}}" "$3"
}

json_ok() {
	send_json "{\"status\":\"ok\",\"message\":\"$(json_escape "$1")\"}"
}

invalid() {
	json_error 422 "$1" "422 Unprocessable Entity"
}

read_value() {
	local value
	value=$(jct "$1" get "$2" 2>/dev/null)
	[ "$value" = "null" ] && value=""
	printf '%s' "$value"
}

# The API is asked directly: starting the tailscale CLI for every status
# request costs too much memory.
api() {
	local path="$1"
	shift
	curl -fsS -m 10 --unix-socket "$SOCKET" "$@" "$API/$path" 2>/dev/null
}

pid_alive() {
	[ -f "$1" ] && kill -0 "$(cat "$1")" 2>/dev/null
}

is_running() {
	pid_alive "$PIDFILE"
}

fetch_status() {
	STATUS_FILE=$(mktemp /tmp/$DOMAIN-status.XXXXXX)
	api "status?peers=false" >"$STATUS_FILE"
}

handle_get() {
	local enabled running=false supported=false pending=false
	local state="" auth_url="" ip="" dns_name="" login_error=""

	[ -x /usr/bin/tailscaled ] && supported=true
	[ "true" = "$(read_value "$CONFIG_FILE" "$DOMAIN.enabled")" ] && enabled=true || enabled=false

	if is_running; then
		running=true
		if fetch_status; then
			state=$(read_value "$STATUS_FILE" BackendState)
			auth_url=$(read_value "$STATUS_FILE" AuthURL)
			ip=$(read_value "$STATUS_FILE" TailscaleIPs.0)
			dns_name=$(read_value "$STATUS_FILE" Self.DNSName)
		fi
		pid_alive "$LOGIN_PIDFILE" && pending=true
		[ -s "$LOGIN_ERROR" ] && login_error=$(cat "$LOGIN_ERROR")
	fi

	send_json "{
\"supported\":$supported,
\"enabled\":$enabled,
\"hostname\":\"$(json_escape "$(read_value "$CONFIG_FILE" "$DOMAIN.hostname")")\",
\"login_server\":\"$(json_escape "$(read_value "$CONFIG_FILE" "$DOMAIN.login_server")")\",
\"running\":$running,
\"state\":\"$(json_escape "$state")\",
\"auth_url\":\"$(json_escape "$auth_url")\",
\"ip\":\"$(json_escape "$ip")\",
\"dns_name\":\"$(json_escape "${dns_name%.}")\",
\"login_pending\":$pending,
\"login_error\":\"$(json_escape "$login_error")\"
}"
}

handle_save() {
	local enabled hostname login_server old_hostname

	enabled=$(read_value "$REQ_FILE" enabled)
	hostname=$(read_value "$REQ_FILE" hostname)
	login_server=$(read_value "$REQ_FILE" login_server)

	case "$enabled" in
		true | false) ;;
		*) invalid "Invalid boolean value" ;;
	esac
	case "$hostname" in
		-* | *- | *[!A-Za-z0-9-]*) invalid "The device name can only have letters, digits and hyphens" ;;
	esac
	[ "${#hostname}" -le 63 ] || invalid "The device name is too long"
	case "$login_server" in
		"") ;;
		*[!A-Za-z0-9:/._~%-]*) invalid "The login server address contains invalid characters" ;;
		http://?* | https://?*) ;;
		*) invalid "The login server must start with https:// or http://" ;;
	esac

	old_hostname=$(read_value "$CONFIG_FILE" "$DOMAIN.hostname")

	[ -f "$CONFIG_FILE" ] || echo '{}' >"$CONFIG_FILE"
	if ! jct "$CONFIG_FILE" set "$DOMAIN.enabled" "$enabled" >/dev/null 2>&1 ||
		! jct "$CONFIG_FILE" set "$DOMAIN.hostname" "$hostname" >/dev/null 2>&1 ||
		! jct "$CONFIG_FILE" set "$DOMAIN.login_server" "$login_server" >/dev/null 2>&1; then
		json_error 500 "Failed to save the settings" "500 Internal Server Error"
	fi

	if [ "$hostname" != "$old_hostname" ] && is_running; then
		api prefs -X PATCH -d "{\"Hostname\":\"$hostname\",\"HostnameSet\":true}" >/dev/null
	fi

	json_ok "Tailscale configuration saved"
}

handle_login() {
	local auth_key hostname login_server key_file=""

	is_running || json_error 409 "Switch Tailscale on first" "409 Conflict"
	fetch_status
	case "$(read_value "$STATUS_FILE" BackendState)" in
		"") json_error 409 "Tailscale is still starting. Try again in a moment." "409 Conflict" ;;
		Running) json_error 409 "Already logged in. Log out first." "409 Conflict" ;;
	esac
	pid_alive "$LOGIN_PIDFILE" && json_error 409 "A login is already in progress" "409 Conflict"

	auth_key=$(read_value "$REQ_FILE" auth_key)
	case "$auth_key" in
		*[!A-Za-z0-9_.?=\&-]*) invalid "The auth key contains invalid characters" ;;
	esac
	hostname=$(read_value "$CONFIG_FILE" "$DOMAIN.hostname")
	login_server=$(read_value "$CONFIG_FILE" "$DOMAIN.login_server")

	set -- up --reset --accept-dns=false --timeout=90s
	[ -n "$hostname" ] && set -- "$@" --hostname="$hostname"
	[ -n "$login_server" ] && set -- "$@" --login-server="$login_server"
	if [ -n "$auth_key" ]; then
		key_file=$(mktemp /tmp/$DOMAIN-key.XXXXXX)
		printf '%s' "$auth_key" >"$key_file"
		set -- "$@" --auth-key="file:$key_file"
	fi

	rm -f "$LOGIN_ERROR"
	(
		trap - EXIT
		export GOGC=20 GOMEMLIMIT=20MiB
		if ! output=$(tailscale "$@" 2>&1); then
			printf '%s\n' "$output" | sed '/^[[:space:]]*$/d' | tail -n 1 >"$LOGIN_ERROR"
		fi
		[ -n "$key_file" ] && rm -f "$key_file"
		rm -f "$LOGIN_PIDFILE"
	) </dev/null >/dev/null 2>&1 &
	echo $! >"$LOGIN_PIDFILE"

	json_ok "Login started"
}

handle_logout() {
	is_running || json_error 409 "Switch Tailscale on first" "409 Conflict"
	api logout -X POST >/dev/null ||
		json_error 502 "Failed to log out" "502 Bad Gateway"
	rm -f "$LOGIN_ERROR"
	json_ok "Logged out"
}

handle_service() {
	if [ "$1" = force ] && is_running; then
		rm -f "$LOGIN_ERROR"
		json_ok "Tailscale is $2"
	fi
	"$SERVICE" "$1" >/dev/null 2>&1 ||
		json_error 500 "Failed to switch Tailscale $2" "500 Internal Server Error"
	rm -f "$LOGIN_ERROR"
	json_ok "Tailscale is $2"
}

handle_post() {
	REQ_FILE=$(mktemp /tmp/$DOMAIN-req.XXXXXX)
	case "$CONTENT_LENGTH" in
		"" | *[!0-9]*) json_error 400 "No POST data received" "400 Bad Request" ;;
	esac
	head -c "$CONTENT_LENGTH" >"$REQ_FILE"

	case "$(read_value "$REQ_FILE" action)" in
		"") handle_save ;;
		login) handle_login ;;
		logout) handle_logout ;;
		start) handle_service force on ;;
		stop) handle_service stop off ;;
		*) invalid "Unknown action" ;;
	esac
}

case "$REQUEST_METHOD" in
	GET | "") handle_get ;;
	POST) handle_post ;;
	*) json_error 405 "Method not allowed" "405 Method Not Allowed" ;;
esac
