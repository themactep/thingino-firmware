#!/bin/sh
# Recording configuration for raptor images.
# rmr owns recording natively ([recording] section of raptor.conf); this CGI
# reads/writes those keys through raptorctl and applies them with a targeted
# rmr stop/start (rmr reads its config once at startup; a restart re-reads it
# without touching the streamer or live streams).
# shellcheck disable=SC1091,SC2034,SC2046,SC2086,SC3043

. /var/www/x/auth.sh
require_auth

CONFIG_SECTION="recording"
DEFAULT_STORAGE_PATH="/mnt/mmcblk0p1/raptor"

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
	code="${1:-400}"
	message="$2"
	send_json "{\"error\":{\"code\":$code,\"message\":\"$(json_escape "$message")\"}}" "${3:-400 Bad Request}"
}

json_escape() {
	printf '%s' "$1" | sed \
		-e 's/\\/\\\\/g' \
		-e 's/"/\\"/g' \
		-e "s/\r/\\r/g" \
		-e "s/\n/\\n/g"
}

bool_to_json() {
	[ "${1}" = "true" ] && printf 'true' || printf 'false'
}

normalize_bool() {
	case "${1}" in
		1 | true | TRUE | on | ON | yes | YES) printf 'true' ;;
		*) printf 'false' ;;
	esac
}

is_int_in_range() {
	value=$1
	min=$2
	max=$3
	case "$value" in
		'' | *[!0-9]*) return 1 ;;
	esac
	[ "$value" -ge "$min" ] 2>/dev/null && [ "$value" -le "$max" ] 2>/dev/null
}

config_get() {
	key=$1
	raptorctl config get "$CONFIG_SECTION" "$key" 2>/dev/null | tr -d '\r\n"'
}

config_set() {
	key=$1
	value=$2
	raptorctl config set "$CONFIG_SECTION" "$key" "$value" >/dev/null 2>&1
}

timelapse_enabled() {
	value=$(raptorctl config get timelapse enabled 2>/dev/null | tr -d '\r\n"')
	[ "$value" = "true" ]
}

rmr_running() {
	pidof rmr >/dev/null 2>&1
}

read_config() {
	rec_enabled=$(config_get enabled)
	rec_mode=$(config_get mode)
	rec_stream=$(config_get stream)
	rec_audio=$(config_get audio)
	rec_segment_minutes=$(config_get segment_minutes)
	rec_prebuffer=$(config_get prebuffer_sec)
	rec_clip_length=$(config_get clip_length_sec)
	rec_clip_max_mb=$(config_get clip_max_mb)
	rec_max_storage_mb=$(config_get max_storage_mb)
	rec_storage_path=$(config_get storage_path)
}

defaults() {
	case "$rec_enabled" in true | false) : ;; *) rec_enabled=false ;; esac
	case "$rec_mode" in
		continuous | motion | both) : ;;
		*) rec_mode=continuous ;;
	esac
	case "$rec_stream" in 0 | 1) : ;; *) rec_stream=0 ;; esac
	case "$rec_audio" in true | false) : ;; *) rec_audio=true ;; esac
	case "$rec_segment_minutes" in '' | *[!0-9]*) rec_segment_minutes=5 ;; esac
	case "$rec_prebuffer" in '' | *[!0-9]*) rec_prebuffer=5 ;; esac
	case "$rec_clip_length" in '' | *[!0-9]*) rec_clip_length=60 ;; esac
	case "$rec_clip_max_mb" in '' | *[!0-9]*) rec_clip_max_mb=100 ;; esac
	case "$rec_max_storage_mb" in '' | *[!0-9]*) rec_max_storage_mb=0 ;; esac
	[ -n "$rec_storage_path" ] || rec_storage_path="$DEFAULT_STORAGE_PATH"
}

list_mounts() {
	awk '/cif|fat|nfs|smb/{print $2}' /etc/mtab 2>/dev/null
}

mounts_json() {
	local saved_ifs="$IFS"
	IFS='
'
	set -- $(list_mounts)
	IFS="$saved_ifs"
	local first=1
	printf '['
	for mount in "$@"; do
		[ -z "$mount" ] && continue
		if [ $first -eq 0 ]; then printf ','; fi
		printf '"%s"' "$(json_escape "$mount")"
		first=0
	done
	printf ']'
}

build_state_payload() {
	cat <<EOF
{
  "recording": {
    "enabled": $(bool_to_json "$rec_enabled"),
    "mode": "$(json_escape "$rec_mode")",
    "stream": $rec_stream,
    "audio": $(bool_to_json "$rec_audio"),
    "segment_minutes": $rec_segment_minutes,
    "prebuffer_sec": $rec_prebuffer,
    "clip_length_sec": $rec_clip_length,
    "clip_max_mb": $rec_clip_max_mb,
    "max_storage_mb": $rec_max_storage_mb
  },
  "storage_path": "$(json_escape "$rec_storage_path")",
  "mounts": $(mounts_json)
}
EOF
}

send_state_response() {
	local message="$1"
	read_config
	defaults
	local data
	data=$(build_state_payload)
	if [ -n "$message" ]; then
		send_json "{\"ok\":true,\"message\":\"$(json_escape "$message")\",\"data\":$data}"
	else
		send_json "{\"ok\":true,\"data\":$data}"
	fi
}

apply_recorder() {
	# rmr reads config once at startup; make the saved settings take effect.
	# A targeted rmr stop/start does not touch rvd, the rings, or live viewers.
	APPLY_NOTE=""
	if [ "$rec_enabled" = "true" ]; then
		if rmr_running; then
			raptorctl rmr stop >/dev/null 2>&1
			usleep 300000
		fi
		raptorctl rmr start >/dev/null 2>&1
		APPLY_NOTE=" Recorder restarted."
	elif [ "$old_enabled" = "true" ]; then
		if timelapse_enabled; then
			# rmr stays up for timelapse; restart drops recording only.
			raptorctl rmr stop >/dev/null 2>&1
			usleep 300000
			raptorctl rmr start >/dev/null 2>&1
			APPLY_NOTE=" Recorder restarted (timelapse kept running)."
		else
			raptorctl rmr stop >/dev/null 2>&1
			APPLY_NOTE=" Recorder stopped."
		fi
	fi
}

urldecode() {
	# POSIX printf %b does not decode \xHH (dash/busybox ash print it
	# literally), so percent-escapes are decoded in awk instead.
	printf '%s' "$1" | sed 's/+/ /g' | awk '{
		s = $0; out = ""
		for (i = 1; i <= length(s); i++) {
			c = substr(s, i, 1)
			if (c == "%") {
				h = substr(s, i + 1, 2)
				v = index("0123456789abcdef", tolower(substr(h, 1, 1))) - 1
				v = v * 16 + index("0123456789abcdef", tolower(substr(h, 2, 1))) - 1
				out = out sprintf("%c", v)
				i += 2
			} else {
				out = out c
			}
		}
		print out
	}'
}

read_request_body() {
	request_body=""
	[ "$REQUEST_METHOD" = "POST" ] || return
	local length="${CONTENT_LENGTH:-0}"
	case "$length" in
		'' | *[!0-9]*) length=0 ;;
	esac
	if [ "$length" -gt 0 ] 2>/dev/null; then
		request_body=$(dd bs=1 count="$length" 2>/dev/null)
	else
		request_body=""
	fi
}

parse_form_data() {
	local data="$1" pair key value
	[ -z "$data" ] && return
	local oldifs="$IFS"
	IFS='&'
	for pair in $data; do
		IFS="$oldifs"
		case "$pair" in
			*=*)
				key="${pair%%=*}"
				value="${pair#*=}"
				;;
			*)
				key="$pair"
				value=""
				;;
		esac
		key=$(urldecode "$key")
		value=$(urldecode "$value")
		case "$key" in
			action) POST_action="$value" ;;
			stream) POST_stream="$value" ;;
			enabled) POST_enabled="$value" ;;
			mode) POST_mode="$value" ;;
			audio) POST_audio="$value" ;;
			segment_minutes) POST_segment_minutes="$value" ;;
			prebuffer_sec) POST_prebuffer_sec="$value" ;;
			clip_length_sec) POST_clip_length_sec="$value" ;;
			clip_max_mb) POST_clip_max_mb="$value" ;;
			max_storage_mb) POST_max_storage_mb="$value" ;;
			storage_path) POST_storage_path="$value" ;;
			*) : ;;
		esac
		IFS='&'
	done
	IFS="$oldifs"
}

process_runtime_action() {
	# Live REC button: rmr's enable/disable override the running daemon
	# without touching the config file or the configured boot behaviour.
	case "$POST_action" in
		start_rec)
			if ! rmr_running; then
				json_error 409 "Recorder is not running; enable recording and save first" "409 Conflict"
			fi
			raptorctl rmr enable >/dev/null 2>&1
			send_state_response "Recording started."
			;;
		stop_rec)
			if ! rmr_running; then
				json_error 409 "Recorder is not running" "409 Conflict"
			fi
			raptorctl rmr disable >/dev/null 2>&1
			send_state_response "Recording stopped."
			;;
		*)
			json_error 422 "Unknown action"
			;;
	esac
}

process_form() {
	read_config
	old_enabled="$rec_enabled"

	rec_enabled=$(normalize_bool "$POST_enabled")
	rec_audio=$(normalize_bool "$POST_audio")
	rec_mode="$POST_mode"
	rec_stream="$POST_stream"
	rec_segment_minutes="$POST_segment_minutes"
	rec_prebuffer="$POST_prebuffer_sec"
	rec_clip_length="$POST_clip_length_sec"
	rec_clip_max_mb="$POST_clip_max_mb"
	rec_max_storage_mb="$POST_max_storage_mb"
	rec_storage_path="$POST_storage_path"

	case "$rec_mode" in continuous | motion | both) : ;; *) rec_mode=continuous ;; esac
	case "$rec_stream" in 0 | 1) : ;; *) rec_stream=0 ;; esac

	if ! is_int_in_range "$rec_segment_minutes" 1 1440; then
		json_error 422 "Segment duration must be an integer between 1 and 1440 minutes"
	fi
	if ! is_int_in_range "$rec_prebuffer" 0 5; then
		json_error 422 "Motion pre-buffer must be an integer between 0 and 5 seconds"
	fi
	if ! is_int_in_range "$rec_clip_length" 5 3600; then
		json_error 422 "Motion clip length must be an integer between 5 and 3600 seconds"
	fi
	if ! is_int_in_range "$rec_clip_max_mb" 0 1048576; then
		json_error 422 "Motion clips quota must be zero or greater"
	fi
	if ! is_int_in_range "$rec_max_storage_mb" 0 1048576; then
		json_error 422 "Storage limit must be zero or greater"
	fi

	case "$rec_storage_path" in
		"") json_error 422 "Storage path cannot be empty" ;;
		/*) : ;;
		*) json_error 422 "Storage path must be absolute" ;;
	esac

	config_set enabled "$rec_enabled"
	config_set mode "$rec_mode"
	config_set stream "$rec_stream"
	config_set audio "$rec_audio"
	config_set segment_minutes "$rec_segment_minutes"
	config_set prebuffer_sec "$rec_prebuffer"
	config_set clip_length_sec "$rec_clip_length"
	config_set clip_max_mb "$rec_clip_max_mb"
	config_set max_storage_mb "$rec_max_storage_mb"
	config_set storage_path "$rec_storage_path"
	raptorctl config save >/dev/null 2>&1 || true

	apply_recorder

	send_state_response "Recording settings updated.${APPLY_NOTE:-}"
}

REQUEST_METHOD=${REQUEST_METHOD:-GET}

case "$REQUEST_METHOD" in
	GET | HEAD)
		send_state_response ""
		;;
	POST)
		read_request_body
		parse_form_data "$request_body"
		case "$POST_action" in
			start_rec | stop_rec) process_runtime_action ;;
			*) process_form ;;
		esac
		;;
	*)
		json_error 405 "Method not allowed" "405 Method Not Allowed"
		;;
esac
