#!/bin/sh
# shellcheck disable=SC1091

. /var/www/x/auth.sh
require_auth

THINGINO_CONFIG="${THINGINO_CONFIG:-/etc/thingino.json}"

# Every agent request of the web UI runs this proxy, so it starts as few
# processes as it can: one jct read, shell builtins, and curl's answer relayed.
_agent=
if command -v jct >/dev/null 2>&1 && [ -f "$THINGINO_CONFIG" ]; then
	_agent=$(jct "$THINGINO_CONFIG" get agent 2>/dev/null)
fi

# Sets _cfg to the value of key $1 of the agent object: a string without its
# quotes, or a number or true/false as written; empty when it is not there.
read_agent_config() {
	_cfg=
	case "$_agent" in
		*"\"$1\":"*) ;;
		*) return 0 ;;
	esac
	_cfg=${_agent#*\""$1"\":}
	while :; do
		case "$_cfg" in
			[' 	']*) _cfg=${_cfg#?} ;;
			*) break ;;
		esac
	done
	case "$_cfg" in
		\"*)
			_cfg=${_cfg#\"}
			_cfg=${_cfg%%\"*}
			;;
		*)
			_cfg=${_cfg%%[,\}
]*}
			_cfg=${_cfg%%[' 	']*}
			;;
	esac
}

read_agent_config port
AGENT_PORT=$_cfg
case "$AGENT_PORT" in
	'' | *[!0-9]* | 0) AGENT_PORT=1998 ;;
esac
read_agent_config tls
if [ "$_cfg" = true ]; then
	if [ "$AGENT_PORT" -le 64535 ]; then
		AGENT_BACKEND_PORT=$((AGENT_PORT + 1000))
	else
		AGENT_BACKEND_PORT=$((AGENT_PORT - 1))
	fi
	AGENT_URLS="http://127.0.0.1:$AGENT_BACKEND_PORT https://127.0.0.1:$AGENT_PORT"
else
	AGENT_URLS="http://127.0.0.1:$AGENT_PORT"
fi
AGENT_BASE_URL=${AGENT_BASE_URL:-${AGENT_URLS%% *}}
read_agent_config token
case "$_cfg" in
	*\\*) _cfg=$(jct "$THINGINO_CONFIG" get agent.token 2>/dev/null) ;;
esac
auth_header=
[ -n "$_cfg" ] && auth_header="Authorization: Bearer $_cfg"

url_decode() {
	value="$(echo "$1" | sed 's/+/ /g')"
	printf '%b' "$(echo "$value" | sed 's/%/\\x/g')"
}

# Sets _param. The web UI escapes only the slashes of an agent path, which
# need no process to undo; anything else takes url_decode.
extract_query_param() {
	key=$1
	query=$2
	_param=
	old_ifs=$IFS
	IFS='&'
	for pair in $query; do
		name=${pair%%=*}
		value=${pair#*=}
		[ "$name" = "$key" ] || continue
		IFS=$old_ifs
		while :; do
			case "$value" in
				*%2[Ff]*) value=${value%%%2[Ff]*}/${value#*%2[Ff]} ;;
				*) break ;;
			esac
		done
		case "$value" in
			*[%+]*) _param=$(url_decode "$value") ;;
			*) _param=$value ;;
		esac
		return 0
	done
	IFS=$old_ifs
	return 1
}

# Sets _stripped.
strip_query_param() {
	key=$1
	query=$2
	result=
	old_ifs=$IFS
	IFS='&'
	for pair in $query; do
		name=${pair%%=*}
		[ -n "$name" ] || continue
		[ "$name" = "$key" ] && continue
		if [ -n "$result" ]; then
			result="$result&$pair"
		else
			result=$pair
		fi
	done
	IFS=$old_ifs
	_stripped=$result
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

# Relay curl's answer (-D -: headers, then body). Returns 3, with nothing
# printed, when curl got none; any other status means the agent answered.
relay_curl() {
	curl "$@" | {
		while :; do
			IFS=' ' read -r _proto code text || exit 3
			code=${code%[[:space:]]}
			case "$code" in
				'' | *[!0-9]*) exit 3 ;;
			esac
			text=${text%[[:space:]]}
			answer_type=
			while IFS= read -r line; do
				line=${line%[[:space:]]}
				[ -n "$line" ] || break
				case "$line" in
					[Cc]ontent-[Tt]ype:*)
						answer_type=${line#*:}
						answer_type=${answer_type# }
						;;
				esac
			done
			# An interim answer such as 100 Continue comes before the real one.
			case "$code" in
				1??) ;;
				*) break ;;
			esac
		done
		send_status "$code ${text:-OK}" "${answer_type:-application/json}"
		cat
	}
}

TARGET_PATH=${PATH_INFO:-}
case "$TARGET_PATH" in
	/api/v1 | /api/v1/*) ;;
	*) TARGET_PATH= ;;
esac
if [ -z "$TARGET_PATH" ] && extract_query_param agent_path "${QUERY_STRING:-}"; then
	TARGET_PATH=$_param
fi
[ -n "$TARGET_PATH" ] || TARGET_PATH=$(extract_request_uri_path "${REQUEST_URI:-}")
[ -n "$TARGET_PATH" ] || json_error '400 Bad Request' 'Missing agent path.'
# The proxy only ever targets the local listener, so the path must stay within
# the agent API namespace. This blocks a crafted agent_path such as "@host"
# from redirecting curl to a non-local address via URL userinfo.
case "$TARGET_PATH" in
	/api/v1 | /api/v1/*) ;;
	*) json_error '400 Bad Request' 'Invalid agent path.' ;;
esac

TARGET_URL="$AGENT_BASE_URL$TARGET_PATH"
strip_query_param agent_path "${QUERY_STRING:-}"
FORWARD_QUERY=$_stripped
if [ -n "$FORWARD_QUERY" ]; then
	TARGET_URL="$TARGET_URL?$FORWARD_QUERY"
fi

if [ "${REQUEST_METHOD:-GET}" = GET ] && is_event_stream_request; then
	send_status '200 OK' 'text/event-stream'
	set -- -sS -N -H "Accept: ${HTTP_ACCEPT:-text/event-stream}"
	[ -n "$auth_header" ] && set -- "$@" -H "$auth_header"
	exec curl "$@" "$TARGET_URL"
fi

BODY_FILE=
if [ -n "$CONTENT_LENGTH" ] && [ "$CONTENT_LENGTH" -gt 0 ] 2>/dev/null; then
	BODY_FILE=$(mktemp /tmp/agent-cgi-body.XXXXXX) || json_error '500 Internal Server Error' 'Unable to create temporary body file.'
	dd bs=1 count="$CONTENT_LENGTH" of="$BODY_FILE" 2>/dev/null || {
		rm -f "$BODY_FILE"
		json_error '500 Internal Server Error' 'Unable to read request body.'
	}
fi

set -- -sS -D - -X "${REQUEST_METHOD:-GET}"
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

for candidate in $AGENT_URLS; do
	TARGET_URL="$candidate$TARGET_PATH"
	if [ -n "$FORWARD_QUERY" ]; then
		TARGET_URL="$TARGET_URL?$FORWARD_QUERY"
	fi
	case "$candidate" in
		https://*) set -- "$@" -k ;;
	esac
	relay_curl "$@" "$TARGET_URL"
	if [ $? -ne 3 ]; then
		[ -z "$BODY_FILE" ] || rm -f "$BODY_FILE"
		exit 0
	fi
done
[ -z "$BODY_FILE" ] || rm -f "$BODY_FILE"
json_error '502 Bad Gateway' 'Camera agent request failed.'
