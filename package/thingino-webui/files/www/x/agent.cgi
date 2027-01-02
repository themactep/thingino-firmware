#!/bin/sh
# shellcheck disable=SC1091

. /var/www/x/auth.sh
require_auth

# The agent's state keeper is not to build beside a write.
if [ "$REQUEST_METHOD" = PATCH ]; then
	true 2>/dev/null >/run/agent/coming
fi

THINGINO_CONFIG="${THINGINO_CONFIG:-/etc/thingino.json}"

# One read of the "agent" object, which jct prints with one key per line.
load_agent_config() {
	agent_port=
	agent_tls=
	agent_token=
	if command -v jct >/dev/null 2>&1 && [ -f "$THINGINO_CONFIG" ]; then
		while IFS= read -r line; do
			value=${line#*: }
			value=${value%,}
			value=${value#\"}
			value=${value%\"}
			case "$line" in
				'  "port": '*) agent_port=$value ;;
				'  "tls": '*) agent_tls=$value ;;
				'  "token": '*\\*)
					# Escaped here, plain from a read of the key alone.
					agent_token=$(jct "$THINGINO_CONFIG" get agent.token 2>/dev/null | tr -d '\n"')
					;;
				'  "token": '*) agent_token=$value ;;
			esac
		done <<EOF
$(jct "$THINGINO_CONFIG" get agent 2>/dev/null)
EOF
	fi
	case "$agent_port" in
		'' | *[!0-9]* | 0) agent_port=1998 ;;
	esac

	agent_urls=http://127.0.0.1:$agent_port
	if [ "$agent_tls" = true ]; then
		if [ "$agent_port" -le 64535 ]; then
			backend_port=$((agent_port + 1000))
		else
			backend_port=$((agent_port - 1))
		fi
		agent_urls="http://127.0.0.1:$backend_port https://127.0.0.1:$agent_port"
	fi
	auth_header=
	[ -z "$agent_token" ] || auth_header="Authorization: Bearer $agent_token"
}

# Set $value to the decoded <text>.
url_decode() {
	rest=$1
	value=
	while :; do
		case "$rest" in
			*+*)
				value="$value${rest%%+*} "
				rest=${rest#*+}
				;;
			*) break ;;
		esac
	done
	rest=$value$rest
	value=
	while :; do
		case "$rest" in
			*%*)
				value="$value${rest%%\%*}\\x"
				rest=${rest#*%}
				;;
			*) break ;;
		esac
	done
	value=$value$rest
	case "$value" in
		*\\*) value=$(printf '%b' "$value") ;;
	esac
}

# Split <query> into $value, the decoded parameter <key>, and $other_params.
split_query_param() {
	key=$1
	query=$2
	found=
	param=
	other_params=
	old_ifs=$IFS
	IFS='&'
	set -f
	for pair in $query; do
		name=${pair%%=*}
		if [ "$name" = "$key" ]; then
			[ -n "$found" ] || param=${pair#*=}
			found=1
		elif [ -n "$name" ]; then
			other_params=$other_params${other_params:+&}$pair
		fi
	done
	set +f
	IFS=$old_ifs
	url_decode "$param"
}

extract_request_uri_path() {
	request_uri=$1
	request_path=${request_uri%%\?*}
	case "$request_path" in
		*/x/agent.cgi/*)
			printf '%s' "${request_path#*/x/agent.cgi}"
			return 0
			;;
	esac
	return 1
}

is_event_stream_request() {
	case "$TARGET_PATH" in
		/api/v1/events | /api/v1/events/*)
			return 0
			;;
	esac
	return 1
}

send_status() {
	status_line=$1
	content_type=$2
	printf 'Status: %s\r\n' "$status_line"
	printf 'Content-Type: %s\r\n' "$content_type"
	printf 'Cache-Control: no-store\r\n'
	printf 'Pragma: no-cache\r\n'
	printf 'Connection: close\r\n'
	printf '\r\n'
}

json_error() {
	status_line=${1:-502 Bad Gateway}
	message=$2
	send_status "$status_line" 'application/json'
	printf '{"error":{"message":"%s"}}\n' "$(printf '%s' "$message" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e 's/\r/\\r/g' -e ':a;N;$!ba;s/\n/\\n/g')"
	exit 0
}

TARGET_PATH=${PATH_INFO:-}
case "$TARGET_PATH" in
	/api/v1 | /api/v1/*) ;;
	*) TARGET_PATH= ;;
esac
split_query_param agent_path "${QUERY_STRING:-}"
FORWARD_QUERY=$other_params
[ -n "$TARGET_PATH" ] || TARGET_PATH=$value
[ -n "$TARGET_PATH" ] || TARGET_PATH=$(extract_request_uri_path "${REQUEST_URI:-}")
[ -n "$TARGET_PATH" ] || json_error '400 Bad Request' 'Missing agent path.'
# The proxy only ever targets the local listener, so the path must stay within
# the agent API namespace. This blocks a crafted agent_path such as "@host"
# from redirecting curl to a non-local address via URL userinfo.
case "$TARGET_PATH" in
	/api/v1 | /api/v1/*) ;;
	*) json_error '400 Bad Request' 'Invalid agent path.' ;;
esac

load_agent_config
REQUEST_PATH=$TARGET_PATH${FORWARD_QUERY:+?$FORWARD_QUERY}

if [ "${REQUEST_METHOD:-GET}" = GET ] && is_event_stream_request; then
	send_status '200 OK' 'text/event-stream'
	TARGET_URL="${AGENT_BASE_URL:-${agent_urls%% *}}$REQUEST_PATH"
	if [ -n "$HTTP_ACCEPT" ]; then
		if [ -n "$auth_header" ]; then
			exec curl -sS -N -H "$auth_header" -H "Accept: $HTTP_ACCEPT" "$TARGET_URL"
		else
			exec curl -sS -N -H "Accept: $HTTP_ACCEPT" "$TARGET_URL"
		fi
	else
		if [ -n "$auth_header" ]; then
			exec curl -sS -N -H "$auth_header" -H 'Accept: text/event-stream' "$TARGET_URL"
		else
			exec curl -sS -N -H 'Accept: text/event-stream' "$TARGET_URL"
		fi
	fi
fi

BODY_FILE=
RESPONSE_FILE=
# uhttpd SIGKILLs this CGI when the client disconnects, so cleanup cannot rely
# on the main script's exit paths alone: the relay runs in a subshell whose
# trap removes the temporary files even after that kill (issue #2612).
relay_cleanup() {
	rm -f "$BODY_FILE" "$RESPONSE_FILE" 2>/dev/null
}
(
	BODY_FILE=
	RESPONSE_FILE=
	trap relay_cleanup EXIT
	trap 'exit 1' HUP INT TERM PIPE

	if [ -n "$CONTENT_LENGTH" ] && [ "$CONTENT_LENGTH" -gt 0 ] 2>/dev/null; then
		BODY_FILE=$(mktemp /tmp/agent-cgi-body.XXXXXX) || json_error '500 Internal Server Error' 'Unable to create temporary body file.'
		dd bs=1 count="$CONTENT_LENGTH" of="$BODY_FILE" 2>/dev/null || json_error '500 Internal Server Error' 'Unable to read request body.'
		# dd exits 0 on a short read, so a client that disconnected mid-body
		# would otherwise be relayed truncated; the EXIT trap removes the file.
		[ "$(wc -c <"$BODY_FILE")" -eq "$CONTENT_LENGTH" ] || exit 1
	fi

	RESPONSE_FILE=$(mktemp /tmp/agent-cgi-out.XXXXXX) || json_error '500 Internal Server Error' 'Unable to create temporary response file.'

	set -- -sS -i -o "$RESPONSE_FILE" -X "${REQUEST_METHOD:-GET}"
	if [ -n "$CONTENT_TYPE" ]; then
		set -- "$@" -H "Content-Type:$CONTENT_TYPE"
	fi
	if [ -n "$HTTP_ACCEPT" ]; then
		set -- "$@" -H "Accept:$HTTP_ACCEPT"
	fi
	if [ -n "$auth_header" ]; then
		set -- "$@" -H "$auth_header"
	fi
	if [ -n "$BODY_FILE" ]; then
		set -- "$@" --data-binary "@$BODY_FILE"
	fi

	curl_failed=1
	for candidate in $agent_urls; do
		case "$candidate" in
			https://*) insecure_flag='-k' ;;
			*) insecure_flag= ;;
		esac
		if curl "$@" ${insecure_flag:+"$insecure_flag"} "$candidate$REQUEST_PATH"; then
			curl_failed=0
			break
		fi
	done
	if [ "$curl_failed" -ne 0 ]; then
		json_error '502 Bad Gateway' 'Camera agent request failed.'
	fi

	# The shell reads the headers byte by byte, so cat continues at the body.
	CR=$(printf '\r')
	STATUS_LINE='502 Bad Gateway'
	CONTENT_TYPE='application/json'
	{
		while IFS= read -r line; do
			line=${line%"$CR"}
			case "$line" in
				'') break ;;
				HTTP/*' '*' '*) STATUS_LINE=${line#* } ;;
				HTTP/*' '*) STATUS_LINE="${line#* } Bad Gateway" ;;
				'Content-Type: '?*) CONTENT_TYPE=${line#*: } ;;
			esac
		done
		send_status "$STATUS_LINE" "$CONTENT_TYPE"
		cat
	} <"$RESPONSE_FILE"
)
