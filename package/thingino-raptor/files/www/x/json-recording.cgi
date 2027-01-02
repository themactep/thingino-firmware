#!/bin/sh
# shellcheck disable=SC1091,SC2016,SC2086,SC3043

. /var/www/x/auth.sh
require_auth

CONF=/etc/raptor.conf
RMR=/usr/bin/rmr
DEFAULT_PATH=/mnt/mmcblk0p1/raptor
AUTO_MIN_KIB=524288
ALLOWED_ROOTS="/mnt/"

send_json() {
	printf 'Status: %s\r\n' "${2:-200 OK}"
	printf 'Content-Type: application/json\r\n'
	printf 'Cache-Control: no-store\r\n'
	printf 'Connection: close\r\n'
	printf '\r\n'
	[ "${REQUEST_METHOD:-GET}" = HEAD ] || printf '%s\n' "$1"
	exit 0
}

json_error() {
	send_json "{\"error\":{\"code\":$1,\"message\":\"$2\"}}" "${3:-400 Bad Request}"
}

# As rmr reads a boolean: anything else is the key's default ($2).
to_bool() {
	case "$1" in
		[Tt][Rr][Uu][Ee] | [Yy][Ee][Ss] | [Oo][Nn] | 1) _r=true ;;
		[Ff][Aa][Ll][Ss][Ee] | [Nn][Oo] | [Oo][Ff][Ff] | 0) _r=false ;;
		*) _r=$2 ;;
	esac
}

# Digits only, without leading zeros, which rmr would read as octal; else $2.
to_int() {
	case "$1" in
		'' | *[!0-9]*)
			_r=$2
			return
			;;
	esac
	_r=$1
	while :; do
		case "$_r" in
			0?*) _r=${_r#0} ;;
			*) return ;;
		esac
	done
}

# A number as rmr reads it (strtol, base 0): a leading 0 is octal, 0x hex,
# digits up to the first other character; else $2.
conf_int() {
	local v=$1 neg='' base=10 c d n='' i=0
	case "$v" in
		-*) neg=- v=${v#-} ;;
		+*) v=${v#+} ;;
	esac
	case "$v" in
		0[xX][0-9a-fA-F]*) base=16 v=${v#??} ;;
		0*) base=8 ;;
	esac
	while [ -n "$v" ] && [ $i -lt 9 ]; do
		c=${v%"${v#?}"}
		case "$c" in
			[0-7]) d=$c ;;
			[89]) d=$c ;;
			[aA]) d=10 ;;
			[bB]) d=11 ;;
			[cC]) d=12 ;;
			[dD]) d=13 ;;
			[eE]) d=14 ;;
			[fF]) d=15 ;;
			*) break ;;
		esac
		[ "$d" -lt "$base" ] || break
		n=$((${n:-0} * base + d))
		v=${v#?}
		i=$((i + 1))
	done
	if [ -n "$n" ]; then _r=$neg$n; else _r=$2; fi
	[ "$_r" != -0 ] || _r=0
}

# min_free_pct as rmr reads it: a decimal number, "10%" allowed, held to 0-90;
# anything else is as unset, and _r is empty.
conf_pct() {
	local v=${1%"%"} neg=
	v=${v%"${v##*[![:blank:]]}"}
	case "$v" in
		-*) neg=1 v=${v#-} ;;
		+*) v=${v#+} ;;
	esac
	to_int "$v" ''
	[ -n "$_r" ] || return 0
	if [ -n "$neg" ]; then
		_r=0
	elif [ "${#_r}" -gt 2 ] || [ "$_r" -gt 90 ]; then
		_r=90
	fi
}

json_str() {
	case "$1" in
		*[\"\\]* | *"
"*) _r= ;;
		*) _r=$1 ;;
	esac
}

int_in_range() {
	case "$1" in
		'' | *[!0-9]*) return 1 ;;
	esac
	[ "${#1}" -le 9 ] && [ "$1" -ge "$2" ] && [ "$1" -le "$3" ]
}

valid_path() {
	local root
	case "$1" in
		*[!A-Za-z0-9._/-]* | *..* | *//* | */) return 1 ;;
	esac
	[ "${#1}" -le 200 ] || return 1
	for root in $ALLOWED_ROOTS; do
		case "$1" in
			"$root"?*) return 0 ;;
		esac
	done
	return 1
}

# Parsed as raptor's own config reader does; a value of other characters is left out.
read_conf() {
	local sec key val
	while read -r sec key val; do
		case "$sec.$key" in
			recording.enabled) c_recording_enabled=$val ;;
			recording.mode) c_recording_mode=$val ;;
			recording.stream) c_recording_stream=$val ;;
			recording.streams) c_recording_streams=$val ;;
			recording.segment_seconds) c_recording_segment_seconds=$val ;;
			recording.audio) c_recording_audio=$val ;;
			recording.segment_minutes) c_recording_segment_minutes=$val ;;
			recording.storage_path) c_recording_storage_path=$val c_recording_path_hidden= ;;
			recording.path_hidden) c_recording_path_hidden=1 ;;
			recording.max_storage_mb) c_recording_max_storage_mb=$val ;;
			recording.min_free_mb) c_recording_min_free_mb=$val ;;
			recording.min_free_pct) c_recording_min_free_pct=$val ;;
			recording.clip_max_mb) c_recording_clip_max_mb=$val ;;
			recording.clip_max_pct) c_recording_clip_max_pct=$val ;;
			recording.prebuffer_sec) c_recording_prebuffer_sec=$val ;;
			recording.clip_length_sec) c_recording_clip_length_sec=$val ;;
			timelapse.enabled) c_timelapse_enabled=$val ;;
			motion.enabled) c_motion_enabled=$val ;;
		esac
	done <<EOF
$(awk '
	{
		n = length($0)
		sub(/\r$/, "")
		l = $0
		gsub(/^[ \t]+|[ \t]+$/, "", l)
	}
	n > 511 || l == "" || l ~ /^[#;]/ { next } # raptor drops an over-long line whole
	l ~ /^\[/ {
		if (!index(l, "]")) next
		s = substr(l, 2)
		sub(/\].*$/, "", s)
		gsub(/^[ \t]+|[ \t]+$/, "", s)
		s = tolower(s)
		next
	}
	s != "recording" && s != "motion" && s != "timelapse" { next }
	{
		i = index(l, "=")
		if (!i) next
		k = substr(l, 1, i - 1)
		v = substr(l, i + 1)
		gsub(/^[ \t]+|[ \t]+$/, "", k)
		gsub(/^[ \t]+|[ \t]+$/, "", v)
		sub(/[ \t]+#.*$/, "", v)
		k = tolower(k)
		if (k == "storage_path") {
			# Shown as it is set, spaces included; a save still holds a new one to valid_path.
			if (v ~ /["\\[:cntrl:]]/) k = "path_hidden"
		} else if (k == "min_free_pct") {
			if (v !~ /^[0-9+-]+[ \t]*%?$/) v = ""
		} else if (k == "max_storage_mb" || k == "min_free_mb") {
			sub(/[^A-Za-z0-9+-].*$/, "", v) # the number in "500 MB"
		} else if (v !~ /^[A-Za-z0-9._\/:,+ -]*$/) next
		print s, k, v
	}' "$CONF" 2>/dev/null)
EOF
}

load_settings() {
	read_conf
	to_bool "${c_recording_enabled:-}" false
	s_enabled=$_r
	case "${c_recording_mode:-}" in
		motion | both) s_mode=$c_recording_mode ;;
		*) s_mode=continuous ;;
	esac
	conf_int "${c_recording_stream:-}" 0
	s_stream=$_r
	json_str "${c_recording_streams:-}"
	s_streams=$_r
	to_bool "${c_recording_audio:-}" true
	s_audio=$_r
	conf_int "${c_recording_segment_minutes:-}" 5
	s_segment_minutes=$_r
	[ "$s_segment_minutes" -gt 0 ] || s_segment_minutes=5
	conf_int "${c_recording_segment_seconds:-}" 0
	s_segment_seconds=$_r
	s_storage_path=${c_recording_storage_path:-}
	conf_int "${c_recording_max_storage_mb:-}" 0
	s_max_storage_mb=$_r
	conf_int "${c_recording_min_free_mb:-}" 0
	s_min_free_mb=$_r
	conf_pct "${c_recording_min_free_pct:-}"
	s_min_free_pct=$_r
	# What rmr takes for an unset share: 10 when nothing else limits the recording.
	s_min_free_pct_default=0
	[ "$s_min_free_mb" -gt 0 ] || [ "$s_max_storage_mb" -gt 0 ] || [ -n "$s_storage_path" ] ||
		[ -n "${c_recording_path_hidden:-}" ] || s_min_free_pct_default=10
	# rmr's default cap for clips is 100 MB, none when a share of the card is set.
	conf_int "${c_recording_clip_max_pct:-}" 0
	[ "$_r" -gt 0 ] && _r=0 || _r=100
	conf_int "${c_recording_clip_max_mb:-}" "$_r"
	s_clip_max_mb=$_r
	conf_int "${c_recording_prebuffer_sec:-}" 5
	s_prebuffer_sec=$_r
	[ "$s_prebuffer_sec" -ge 0 ] || s_prebuffer_sec=0
	[ "$s_prebuffer_sec" -le 5 ] || s_prebuffer_sec=5
	conf_int "${c_recording_clip_length_sec:-}" 60
	s_clip_length_sec=$_r
	to_bool "${c_timelapse_enabled:-}" false
	tl_enabled=$_r
	to_bool "${c_motion_enabled:-}" false
	motion_enabled=$_r
}

probe_rmr() {
	local out rest
	rmr_running=false
	rmr_status=null
	rmr_path=
	pidof rmr >/dev/null 2>&1 || return 0
	rmr_running=true
	out=$(raptorctl rmr status 2>/dev/null)
	case "$out" in
		'{'*'}') ;;
		*) return 0 ;;
	esac
	case "$out" in
		*"
"*) return 0 ;;
	esac
	rmr_status=$out
	case "$out" in
		*'"storage_path":'*)
			rest=${out#*\"storage_path\":}
			rest=${rest# }
			rest=${rest#\"}
			rmr_path=${rest%%\"*}
			;;
	esac
}

start_daemon() {
	local p
	[ -x "/usr/bin/$1" ] || return 1
	env -i PATH="$PATH" sh -c '
		if [ -r /etc/default/raptor ]; then
			set -a
			. /etc/default/raptor
			set +a
		fi
		exec start-stop-daemon -S -b -x "/usr/bin/$1" -- -c "$2"
	' sh "$1" "$CONF" >/dev/null 2>&1 9>&-
	sleep 1
	for p in $(pidof "$1" 2>/dev/null); do
		echo -500 >"/proc/$p/oom_score_adj" 2>/dev/null
	done
	pidof "$1" >/dev/null 2>&1
}

stop_daemon() {
	local pid i=0
	pid=$(pidof "$1") || return 0
	kill $pid 2>/dev/null
	while [ $i -lt 30 ] && pidof "$1" >/dev/null 2>&1; do
		sleep 0.1 2>/dev/null || sleep 1
		i=$((i + 1))
	done
	pidof "$1" >/dev/null 2>&1 || return 0
	kill -9 $pid 2>/dev/null
	i=0
	while [ $i -lt 20 ] && pidof "$1" >/dev/null 2>&1; do
		sleep 0.1 2>/dev/null || sleep 1
		i=$((i + 1))
	done
	! pidof "$1" >/dev/null 2>&1
}

# rmr re-reads its config by re-executing itself; done when a new pid answers.
restart_rmr() {
	local old p i=0
	old=$(pidof rmr) || return 1
	raptorctl rmr restart >/dev/null 2>&1 || return 1
	while [ $i -lt 50 ]; do
		sleep 0.2 2>/dev/null || sleep 1
		i=$((i + 1))
		p=$(pidof rmr) || continue
		case " $p " in
			*" $old "*) continue ;;
		esac
		raptorctl rmr status >/dev/null 2>&1 && return 0
	done
	return 1
}

# On media as rmr counts it: the deepest existing folder is not on "/".
probe_storage() {
	local anc=$1
	st_on_media=false
	st_writable=false
	st_device=
	st_mount=
	st_total=null
	st_avail=null
	case "$anc" in
		/*) ;;
		*) return 0 ;;
	esac
	while [ ! -e "$anc" ]; do
		anc=${anc%/*}
		[ -n "$anc" ] || anc=/
	done
	# shellcheck disable=SC2046
	set -- $(stat -L -c %d "$anc" / 2>/dev/null)
	[ $# -eq 2 ] && [ "$1" != "$2" ] && st_on_media=true
	[ "$st_on_media" = true ] || return 0
	# shellcheck disable=SC2046
	set -- $(df -kP "$anc" 2>/dev/null | awk 'NR == 2 { print $1, $2, $4, $6 }')
	[ $# -eq 4 ] || return 0
	# root passes -w on a read-only mount; rmr's own check does not
	case ",$(awk -v m="$4" '$2 == m { o = $4 } END { print o }' /proc/mounts 2>/dev/null)," in
		*,ro,*) ;;
		*) [ -w "$anc" ] && st_writable=true ;;
	esac
	json_str "$1"
	st_device=$_r
	to_int "$2" null
	st_total=$_r
	to_int "$3" null
	st_avail=$_r
	json_str "$4"
	st_mount=$_r
}

state_json() {
	local built=false motion_built=false too_small=false path spath
	[ -x "$RMR" ] && built=true
	[ -x /usr/bin/rmd ] && motion_built=true
	probe_rmr
	path=$s_storage_path
	[ -n "$path" ] || path=${rmr_path:-$DEFAULT_PATH}
	probe_storage "${path%/}"
	# rmr stands by on a card partition it picked itself that is under 512 MB
	if [ -z "$s_storage_path" ] && [ -z "${c_recording_path_hidden:-}" ] && [ -n "$rmr_path" ] && [ "$st_total" != null ]; then
		case "$st_device" in
			/dev/mmcblk*) [ "$st_total" -lt "$AUTO_MIN_KIB" ] && too_small=true ;;
		esac
	fi
	json_str "$path"
	path=$_r
	json_str "$s_storage_path"
	spath=$_r
	_r="{\"built\":$built,\
\"settings\":{\"enabled\":$s_enabled,\"mode\":\"$s_mode\",\"stream\":$s_stream,\"streams\":\"$s_streams\",\
\"audio\":$s_audio,\"segment_minutes\":$s_segment_minutes,\"segment_seconds\":$s_segment_seconds,\"storage_path\":\"$spath\",\
\"max_storage_mb\":$s_max_storage_mb,\"min_free_mb\":$s_min_free_mb,\
\"min_free_pct\":${s_min_free_pct:-null},\"min_free_pct_default\":$s_min_free_pct_default,\
\"clip_max_mb\":$s_clip_max_mb,\"prebuffer_sec\":$s_prebuffer_sec,\"clip_length_sec\":$s_clip_length_sec},\
\"timelapse_enabled\":$tl_enabled,\"motion_enabled\":$motion_enabled,\"motion_built\":$motion_built,\
\"rmr\":{\"running\":$rmr_running,\"status\":$rmr_status},\
\"storage\":{\"path\":\"$path\",\"on_media\":$st_on_media,\"writable\":$st_writable,\"too_small\":$too_small,\
\"device\":\"$st_device\",\"mount\":\"$st_mount\",\"total_kib\":$st_total,\"avail_kib\":$st_avail}}"
}

send_state() {
	load_settings
	state_json
	if [ -n "$1" ]; then
		send_json "{\"ok\":true,\"message\":\"$1\",\"data\":$_r}"
	fi
	send_json "{\"ok\":true,\"data\":$_r}"
}

urldecode() {
	printf '%s' "$1" | awk '
		BEGIN {
			for (i = 1; i < 256; i++) hex[sprintf("%02x", i)] = sprintf("%c", i)
		}
		{
			gsub(/[+]/, " ")
			out = ""
			while (match($0, /%[0-9A-Fa-f][0-9A-Fa-f]/)) {
				out = out substr($0, 1, RSTART - 1) hex[tolower(substr($0, RSTART + 1, 2))]
				$0 = substr($0, RSTART + 3)
			}
			printf "%s", out $0
		}'
}

parse_pairs() {
	local pair key value oldifs=$IFS
	set -f
	IFS='&'
	for pair in $1; do
		IFS=$oldifs
		key=${pair%%=*}
		case "$pair" in
			*=*) value=${pair#*=} ;;
			*) value= ;;
		esac
		case "$value" in
			*[%+]*) value=$(urldecode "$value") ;;
		esac
		case "$key" in
			action) Q_action=$value ;;
			enabled) Q_enabled=$value ;;
			mode) Q_mode=$value ;;
			stream) Q_stream=$value ;;
			audio) Q_audio=$value ;;
			segment_minutes) Q_segment_minutes=$value ;;
			storage_path) Q_storage_path=$value ;;
			max_storage_mb) Q_max_storage_mb=$value ;;
			min_free_mb) Q_min_free_mb=$value ;;
			min_free_pct) Q_min_free_pct=$value ;;
			clip_max_mb) Q_clip_max_mb=$value ;;
			prebuffer_sec) Q_prebuffer_sec=$value ;;
			clip_length_sec) Q_clip_length_sec=$value ;;
		esac
		IFS='&'
	done
	IFS=$oldifs
	set +f
}

# field_num <posted> <was posted> <current> <min> <max> <message>: the value to
# write in _r. Only a changed value is held to the page's range.
field_num() {
	_r=$3
	[ -n "$2" ] || return 0
	[ "$1" = "$3" ] && return 0
	to_int "$1" x
	[ "$_r" = "$3" ] && return 0
	int_in_range "$_r" "$4" "$5" || json_error 422 "$6" "422 Unprocessable Entity"
}

set_key() {
	[ "$2" = "$3" ] && return 0
	raptorctl config set recording "$1" "$3" >/dev/null 2>&1 || write_failed=1
	changed=1
}

# A limit of the recording, in the pass (set, then clear) that its new value belongs to.
set_limit() {
	if [ "$3" = "$4" ]; then
		[ "$pass" = clear ] || return 0
	else
		[ "$pass" = set ] || return 0
	fi
	[ -n "$write_failed" ] || set_key "$1" "$2" "$3"
}

do_save() {
	local n_enabled n_mode n_stream n_audio n_segment n_path n_max n_free n_pct n_cmax n_prebuf n_clip
	local msg pass want=false
	# Not while S31raptor starts or stops the stack (it holds this lock). Taken
	# before the settings are read, so that the save compares against what it
	# changes and saving again still sees the change.
	if command -v flock >/dev/null 2>&1 && [ -d /var/run/rss ]; then
		exec 9>>/var/run/rss/.lock
		flock -n 9 ||
			json_error 409 "The streamer or recorder is busy, so nothing was saved: save again in a moment" "409 Conflict"
	fi

	load_settings
	[ -x "$RMR" ] || json_error 409 "The recorder (rmr) is not part of this image" "409 Conflict"

	to_bool "${Q_enabled-$s_enabled}" false
	n_enabled=$_r
	to_bool "${Q_audio-$s_audio}" "$s_audio"
	n_audio=$_r
	n_mode=${Q_mode-$s_mode}
	case "$n_mode" in
		continuous | motion | both) ;;
		*) json_error 422 "Mode must be continuous, motion or both" "422 Unprocessable Entity" ;;
	esac
	field_num "${Q_stream-}" "${Q_stream+x}" "$s_stream" 0 1 "Stream must be 0 (main) or 1 (sub)"
	n_stream=$_r
	field_num "${Q_segment_minutes-}" "${Q_segment_minutes+x}" "$s_segment_minutes" 1 60 \
		"Segment length must be 1 to 60 minutes"
	n_segment=$_r
	field_num "${Q_max_storage_mb-}" "${Q_max_storage_mb+x}" "$s_max_storage_mb" 0 4000000 \
		"Size cap must be 0 (none) to 4000000 MB"
	n_max=$_r
	field_num "${Q_min_free_mb-}" "${Q_min_free_mb+x}" "$s_min_free_mb" 0 100000 \
		"Free space to keep must be 0 (none) to 100000 MB"
	n_free=$_r
	if [ -n "${Q_min_free_pct+x}" ] && [ -z "$Q_min_free_pct" ]; then
		n_pct= # back to rmr's default
	else
		field_num "${Q_min_free_pct-}" "${Q_min_free_pct+x}" "$s_min_free_pct" 0 90 \
			"Free space to keep must be 0 (none) to 90 % of the storage, or empty for the default"
		n_pct=$_r
	fi
	field_num "${Q_clip_max_mb-}" "${Q_clip_max_mb+x}" "$s_clip_max_mb" 0 4000000 \
		"Clip quota must be 0 (none) to 4000000 MB"
	n_cmax=$_r
	field_num "${Q_prebuffer_sec-}" "${Q_prebuffer_sec+x}" "$s_prebuffer_sec" 0 5 \
		"Pre-buffer must be 0 to 5 seconds"
	n_prebuf=$_r
	field_num "${Q_clip_length_sec-}" "${Q_clip_length_sec+x}" "$s_clip_length_sec" 5 3600 \
		"Clip length must be 5 to 3600 seconds"
	n_clip=$_r
	# Empty: rmr picks the path itself.
	n_path=${Q_storage_path-$s_storage_path}
	n_path=${n_path%/}
	[ "$n_path" = "${s_storage_path%/}" ] && n_path=$s_storage_path
	if [ -n "$n_path" ] && [ "$n_path" != "$s_storage_path" ]; then
		valid_path "$n_path" ||
			json_error 422 "Storage path must be a folder under /mnt/, its names made of letters, digits, dot, dash and underscore" "422 Unprocessable Entity"
	fi

	write_failed=
	changed=
	set_key mode "$s_mode" "$n_mode"
	set_key stream "$s_stream" "$n_stream"
	set_key audio "$s_audio" "$n_audio"
	set_key segment_minutes "$s_segment_minutes" "$n_segment"
	# With none of these set rmr deletes down to its default share, so a save that
	# is cut short must not have cleared one before the other is in.
	for pass in set clear; do
		set_limit storage_path "$s_storage_path" "$n_path" ""
		set_limit max_storage_mb "$s_max_storage_mb" "$n_max" 0
		set_limit min_free_mb "$s_min_free_mb" "$n_free" 0
		set_limit min_free_pct "$s_min_free_pct" "$n_pct" ""
	done
	set_key clip_max_mb "$s_clip_max_mb" "$n_cmax"
	set_key prebuffer_sec "$s_prebuffer_sec" "$n_prebuf"
	set_key clip_length_sec "$s_clip_length_sec" "$n_clip"
	set_key enabled "$s_enabled" "$n_enabled"
	[ -z "$write_failed" ] ||
		json_error 500 "Could not write the configuration; nothing was restarted" "500 Internal Server Error"

	msg="Recording settings saved"
	{ [ "$n_enabled" = true ] || [ "$tl_enabled" = true ]; } && want=true
	if pidof rmr >/dev/null 2>&1; then
		if [ "$want" != true ]; then
			if stop_daemon rmr; then
				msg="$msg; the recorder stopped (recording and timelapse are off)."
			else
				msg="$msg, but the recorder could not be stopped; see the log."
			fi
		elif [ -n "$changed" ]; then
			# An rmr just started by S31raptor's watcher may refuse a restart.
			if restart_rmr || { stop_daemon rmr && start_daemon rmr; }; then
				msg="$msg; the recorder restarted to apply them (a file in progress was closed and a new one started)."
			else
				msg="$msg, but the recorder did not restart; see the log."
			fi
		else
			msg="$msg; nothing changed for the recorder."
		fi
	elif [ "$want" = true ]; then
		if start_daemon rmr; then
			msg="$msg; the recorder started."
		else
			msg="$msg, but the recorder did not start; see the log."
		fi
	else
		msg="$msg."
	fi
	# These writes bypass agentctl; drop its cached reads and the heartbeat
	# copy, which an answer built while rmr was starting would outlive.
	if [ -n "$changed" ] && command -v agentctl >/dev/null 2>&1; then
		agentctl invalidate >/dev/null 2>&1 || true
	fi
	send_state "$msg"
}

case "${REQUEST_METHOD:-GET}" in
	GET | HEAD)
		send_state ""
		;;
	POST)
		length=${CONTENT_LENGTH:-0}
		case "$length" in
			'' | *[!0-9]*) length=0 ;;
		esac
		[ "$length" -le 4096 ] || json_error 413 "Request too large" "413 Payload Too Large"
		body=
		[ "$length" -gt 0 ] && body=$(head -c "$length")
		parse_pairs "$body"
		case "${Q_action:-}" in
			save) do_save ;;
			*) json_error 400 "Unknown action" ;;
		esac
		;;
	*)
		json_error 405 "Method not allowed" "405 Method Not Allowed"
		;;
esac
