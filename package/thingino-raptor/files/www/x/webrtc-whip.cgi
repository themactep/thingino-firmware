#!/bin/sh
# shellcheck disable=SC1091

. /var/www/x/auth.sh
require_auth

set -eu

# WHIP proxy backend. rwd binds its HTTP endpoint on all interfaces
# (http_port, default 8554); this proxy targets loopback by default so
# browser signaling flows through the authenticated web server. Deployments
# that restrict rwd to loopback at the firewall, or run rwd on a separate
# device, can point the proxy at a different backend:
#
#   raptorctl config set webrtc whip_backend 'https://192.168.1.10:8554'
#
# The value is admin-controlled config (apply: restart raptor), never client
# input. It is validated against an allowlist (https scheme only, IPv4/
# hostname or bracketed IPv6 host, optional numeric port, no userinfo, no
# path or query); unset or invalid values fall back to the loopback default.

get_webrtc_value() {
	key="$1"
	raptorctl config get webrtc "$key" 2>/dev/null | tr -d ' \t\r\n'
}

is_valid_backend() {
	# Accepts exactly https://<host>[:<port>] and sets valid_backend to the
	# normalized form. The scheme is accepted in any case.
	backend="$1"
	case "$backend" in
		[Hh][Tt][Tt][Pp][Ss]://*) ;;
		*) return 1 ;;
	esac
	rest="${backend#*://}"
	case "$rest" in
		*@* | */* | *\?* | *\#*) return 1 ;;
	esac
	port=""
	case "$rest" in
		\[*\]:*)
			port="${rest##*\]:}"
			host="${rest%:*}"
			[ -n "$port" ] || return 1
			;;
		\[*\]) host="$rest" ;;
		\[* | *\]*) return 1 ;;
		*:*)
			port="${rest##*:}"
			host="${rest%:*}"
			[ -n "$port" ] || return 1
			;;
		*) host="$rest" ;;
	esac
	case "$host" in
		\[*\])
			host="${host#\[}"
			host="${host%\]}"
			case "$host" in
				'' | :: | *[!0-9A-Fa-f:.]*) return 1 ;;
			esac
			case "$host" in
				*[0-9A-Fa-f]*) ;;
				*) return 1 ;;
			esac
			host_out="[$host]"
			;;
		'') return 1 ;;
		*[!0-9a-zA-Z.-]*) return 1 ;;
		*)
			case "$host" in
				*[0-9A-Za-z]*) ;;
				*) return 1 ;;
			esac
			[ "$host" = "0.0.0.0" ] && return 1
			host_out="$host"
			;;
	esac
	case "$port" in
		'') valid_backend="https://$host_out" ;;
		*[!0-9]*) return 1 ;;
		*)
			[ "$port" -ge 1 ] && [ "$port" -le 65535 ] || return 1
			valid_backend="https://$host_out:$port"
			;;
	esac
	return 0
}

BACKEND_BASE="https://127.0.0.1:8554"
backend="$(get_webrtc_value whip_backend || true)"
valid_backend=""
if [ -n "$backend" ] && is_valid_backend "$backend"; then
	BACKEND_BASE="$valid_backend"
fi

# rwd serves a self-signed certificate. Only skip TLS verification for the
# loopback default; a configured remote backend is verified normally.
CURL_INSECURE=""
case "$BACKEND_BASE" in
	https://127.0.0.1 | https://127.0.0.1:* | https://\[::1\] | https://\[::1\]:* | https://localhost | https://localhost:*)
		CURL_INSECURE="-k"
		;;
esac

whip_curl() {
	if [ -n "$CURL_INSECURE" ]; then
		curl -k -sS "$@"
	else
		curl -sS "$@"
	fi
}

send_json() {
	code="$1"
	body="$2"
	printf 'Status: %s\r\n' "$code"
	printf 'Content-Type: application/json\r\n\r\n'
	printf '%s' "$body"
}

status_line() {
	code="$1"
	case "$code" in
		200) echo "200 OK" ;;
		201) echo "201 Created" ;;
		204) echo "204 No Content" ;;
		400) echo "400 Bad Request" ;;
		401) echo "401 Unauthorized" ;;
		403) echo "403 Forbidden" ;;
		404) echo "404 Not Found" ;;
		405) echo "405 Method Not Allowed" ;;
		409) echo "409 Conflict" ;;
		500) echo "500 Internal Server Error" ;;
		502) echo "502 Bad Gateway" ;;
		503) echo "503 Service Unavailable" ;;
		*) echo "502 Bad Gateway" ;;
	esac
}

json_escape() {
	printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e ':a;N;$!ba;s/\n/\\n/g'
}

qs_get() {
	key="$1"
	printf '%s' "${QUERY_STRING:-}" | tr '&' '\n' | grep "^${key}=" | head -1 | cut -d= -f2-
}

url_decode() {
	encoded="$(printf '%s' "${1-}" | sed 's/%/\\x/g')"
	printf '%b' "$encoded"
}

webrtc_user="$(get_webrtc_value username || true)"
webrtc_pass="$(get_webrtc_value password || true)"

if [ "${REQUEST_METHOD:-}" = "POST" ]; then
	stream_raw="$(qs_get stream)"
	stream="$(url_decode "${stream_raw:-0}")"
	[ -n "$stream" ] || stream="0"
	case "$stream" in
		*[!0-9]*)
			send_json "400 Bad Request" '{"error":"invalid_stream"}'
			exit 0
			;;
	esac

	body_file="$(mktemp /tmp/webrtc-whip-body.XXXXXX)"
	hdr_file="$(mktemp /tmp/webrtc-whip-hdr.XXXXXX)"
	req_file="$(mktemp /tmp/webrtc-whip-req.XXXXXX)"
	trap 'rm -f "$body_file" "$hdr_file" "$req_file"' EXIT INT TERM

	cat >"$req_file"

	if [ -n "$webrtc_user" ] || [ -n "$webrtc_pass" ]; then
		curl_rc=0
		whip_curl -D "$hdr_file" -o "$body_file" \
			-u "$webrtc_user:$webrtc_pass" \
			-H 'Content-Type: application/sdp' \
			--data-binary @"$req_file" \
			"$BACKEND_BASE/whip?stream=$stream" || curl_rc=$?
	else
		curl_rc=0
		whip_curl -D "$hdr_file" -o "$body_file" \
			-H 'Content-Type: application/sdp' \
			--data-binary @"$req_file" \
			"$BACKEND_BASE/whip?stream=$stream" || curl_rc=$?
	fi

	if [ "$curl_rc" -ne 0 ]; then
		send_json "502 Bad Gateway" '{"error":"backend_unreachable"}'
		exit 0
	fi

	status="$(awk 'toupper($1) ~ /^HTTP\// {code=$2} END {print code}' "$hdr_file")"
	[ -n "$status" ] || status=500
	location="$(grep -i '^Location:' "$hdr_file" | tail -1 | cut -d' ' -f2- | tr -d '\r\n')"
	sdp="$(cat "$body_file")"

	if [ "$status" -ge 200 ] && [ "$status" -lt 300 ]; then
		printf 'Status: %s\r\n' "$(status_line "$status")"
		[ -n "$location" ] && printf 'Location: %s\r\n' "$location"
		printf 'Content-Type: application/sdp\r\n\r\n'
		printf '%s' "$sdp"
	else
		printf 'Status: %s\r\n' "$(status_line "$status")"
		printf 'Content-Type: text/plain\r\n\r\n'
		printf '%s' "$sdp"
	fi

	exit 0
fi

if [ "${REQUEST_METHOD:-}" = "DELETE" ]; then
	session_raw="$(qs_get session)"
	session="$(url_decode "${session_raw:-}")"

	# Raptor returns a relative /whip/<id> Location. Allow its absolute form
	# too, but keep DELETE on the fixed backend because curl may attach credentials.
	session_id=""
	case "$session" in
		'')
			send_json "400 Bad Request" '{"error":"missing_session"}'
			exit 0
			;;
		/whip/*)
			session_id="${session#/whip/}"
			;;
		"$BACKEND_BASE"/whip/*)
			session_id="${session#"$BACKEND_BASE"/whip/}"
			;;
		*)
			send_json "400 Bad Request" '{"error":"invalid_session"}'
			exit 0
			;;
	esac

	case "$session_id" in
		'' | . | .. | *[!0-9A-Za-z._-]*)
			send_json "400 Bad Request" '{"error":"invalid_session"}'
			exit 0
			;;
	esac

	target="$BACKEND_BASE/whip/$session_id"

	if [ -n "$webrtc_user" ] || [ -n "$webrtc_pass" ]; then
		code="$(whip_curl -o /dev/null -w '%{http_code}' -u "$webrtc_user:$webrtc_pass" -X DELETE "$target" || true)"
	else
		code="$(whip_curl -o /dev/null -w '%{http_code}' -X DELETE "$target" || true)"
	fi

	[ -n "$code" ] || code=502
	printf 'Status: %s\r\n\r\n' "$(status_line "$code")"
	exit 0
fi

if [ "${REQUEST_METHOD:-}" = "OPTIONS" ]; then
	printf 'Status: 204 No Content\r\n\r\n'
	exit 0
fi

send_json "405 Method Not Allowed" '{"error":"method_not_allowed"}'
