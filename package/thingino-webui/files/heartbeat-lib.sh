#!/bin/sh
# shellcheck disable=SC2018,SC2019

THINGINO_CONFIG="${THINGINO_CONFIG:-/etc/thingino.json}"
THINGINO_NETWORK_RESTART_FLAG="${THINGINO_NETWORK_RESTART_FLAG:-/tmp/network-restart.txt}"
# Touched by thingino-raptor's agent-adapter (AGENT_STREAMER_RESTART_FLAG) on a
# save the daemons apply only at start. Keep the two paths equal.
THINGINO_STREAMER_RESTART_FLAG="${THINGINO_STREAMER_RESTART_FLAG:-/tmp/streamer-restart.txt}"
THINGINO_RSS_RUN_DIR="${THINGINO_RSS_RUN_DIR:-/var/run/rss}"
# The daemons S31raptor and S31raptor-webcam start.
THINGINO_RSS_DAEMONS="${THINGINO_RSS_DAEMONS:-rvd rad rtd rcd rod rsd rsd-555 rhd ric rmr rmd rwd rsp rsr rwc}"
THINGINO_PROC_DIR="${THINGINO_PROC_DIR:-/proc}"
THINGINO_RAPTOR_CONFIG="${THINGINO_RAPTOR_CONFIG:-/etc/raptor.conf}"
THINGINO_RAPTOR_PRIVACY_STATE="${THINGINO_RAPTOR_PRIVACY_STATE:-/run/agent/raptor-privacy}"
THINGINO_IRCUT_MODE_FILE="${THINGINO_IRCUT_MODE_FILE:-/tmp/ircutmode.txt}"

thingino_heartbeat_agent_port() {
	port=
	if command -v jct >/dev/null 2>&1 && [ -f "$THINGINO_CONFIG" ]; then
		port=$(jct "$THINGINO_CONFIG" get agent.port 2>/dev/null | tr -d '\r\n"')
	fi
	case "$port" in
		'' | *[!0-9]*) port=1998 ;;
		0) port=1998 ;;
	esac
	printf '%s' "$port"
}

thingino_heartbeat_agent_url() {
	printf 'http://127.0.0.1:%s' "$(thingino_heartbeat_agent_port)"
}

thingino_heartbeat_agent_request() {
	path=$1
	curl -sS --max-time 2 "$(thingino_heartbeat_agent_url)$path" 2>/dev/null
}

thingino_heartbeat_agent_backend_name() {
	device_json=$(thingino_heartbeat_agent_request /api/v1/device)
	[ -n "$device_json" ] || return 1
	printf '%s\n' "$device_json" |
		sed -n 's/.*"backend"[[:space:]]*:[[:space:]]*{[^}]*"name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' |
		head -n 1
}

thingino_heartbeat_json_string_field() {
	key=$1
	json=$2
	printf '%s\n' "$json" |
		sed -n 's/.*"'"$key"'"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' |
		head -n 1
}

thingino_heartbeat_json_number_field() {
	key=$1
	json=$2
	printf '%s\n' "$json" |
		sed -n 's/.*"'"$key"'"[[:space:]]*:[[:space:]]*\(-\{0,1\}[0-9][0-9]*\(\.[0-9][0-9]*\)\{0,1\}\).*/\1/p' |
		head -n 1
}

thingino_heartbeat_json_bool_field() {
	key=$1
	json=$2
	value=$(printf '%s\n' "$json" |
		sed -n 's/.*"'"$key"'"[[:space:]]*:[[:space:]]*\(true\|false\).*/\1/p' |
		head -n 1)
	case "$value" in
		true | false)
			printf '%s' "$value"
			;;
		*)
			return 1
			;;
	esac
}

thingino_heartbeat_config_get() {
	section=$1
	key=$2
	default_value=$3
	if ! command -v raptorctl >/dev/null 2>&1; then
		printf '%s' "$default_value"
		return 0
	fi
	value=$(raptorctl config get "$section" "$key" 2>/dev/null | tr -d '\r\n"')
	if [ -n "$value" ]; then
		printf '%s' "$value"
	else
		printf '%s' "$default_value"
	fi
}

thingino_heartbeat_bool_json() {
	case "$(printf '%s' "$1" | tr 'A-Z' 'a-z')" in
		1 | true | yes | on)
			printf 'true'
			;;
		0 | false | no | off)
			printf 'false'
			;;
		*)
			printf '%s' "${2:-false}"
			;;
	esac
}

thingino_heartbeat_config_bool_json() {
	printf '%s' "$(thingino_heartbeat_bool_json "$(thingino_heartbeat_config_get "$1" "$2" "$3")")"
}

thingino_heartbeat_command_bool() {
	command_name=$1
	default_value=$2
	if ! command -v "$command_name" >/dev/null 2>&1; then
		printf '%s' "$default_value"
		return 0
	fi
	value=$("$command_name" status 2>/dev/null | tr -d '\r\n')
	case "$value" in
		true | false)
			printf '%s' "$value"
			;;
		*)
			printf '%s' "$default_value"
			;;
	esac
}

thingino_heartbeat_light_state() {
	light_type=$1
	if ! command -v light >/dev/null 2>&1; then
		printf 'null'
		return 0
	fi
	value=$(light "$light_type" read 2>/dev/null | tr -d '\r\n')
	case "$value" in
		0 | 1)
			printf '%s' "$value"
			;;
		*)
			printf 'null'
			;;
	esac
}

thingino_heartbeat_ircut_state() {
	if [ -r "$THINGINO_IRCUT_MODE_FILE" ]; then
		value=$(sed -n '1p' "$THINGINO_IRCUT_MODE_FILE" 2>/dev/null | tr -d '\r\n ')
	fi
	case "$value" in
		0 | 1)
			printf '%s' "$value"
			;;
		*)
			printf 'null'
			;;
	esac
}

thingino_heartbeat_daynight_mode() {
	ric_status=$1
	mode=$(thingino_heartbeat_json_string_field state "$ric_status")
	case "$mode" in
		day | night)
			printf '%s' "$mode"
			return 0
			;;
	esac

	case "$(thingino_heartbeat_ircut_state)" in
		0)
			printf 'night'
			;;
		1)
			printf 'day'
			;;
		*)
			printf 'unknown'
			;;
	esac
}

thingino_heartbeat_daynight_auto_enabled() {
	ric_status=$1
	mode=$(thingino_heartbeat_json_string_field mode "$ric_status")
	[ -n "$mode" ] || mode=$(thingino_heartbeat_config_get ircut mode auto)
	printf '%s' "$(thingino_heartbeat_bool_json "$([ "$mode" = auto ] && printf true || printf false)")"
}

thingino_heartbeat_record_channel() {
	value=$(thingino_heartbeat_config_get recording stream 0)
	case "$value" in
		'' | *[!0-9]*)
			printf '0'
			;;
		*)
			printf '%s' "$value"
			;;
	esac
}

thingino_heartbeat_wireguard_status() {
	if ip link show wg0 2>/dev/null | grep -q 'state UP'; then
		printf '1'
	else
		printf '0'
	fi
}

thingino_heartbeat_raptor_available() {
	[ -f "$THINGINO_RAPTOR_CONFIG" ] && command -v raptorctl >/dev/null 2>&1
}

thingino_heartbeat_has_daynightd() {
	command -v daynightd >/dev/null 2>&1
}

thingino_heartbeat_network_restart_pending() {
	[ -f "$THINGINO_NETWORK_RESTART_FLAG" ] && printf 'true' || printf 'false'
}

# The pid in a daemon's pid file, if a process of that name holds it.
thingino_heartbeat_rss_pid() {
	_hb_p=
	_hb_c=
	[ -f "$THINGINO_RSS_RUN_DIR/$1.pid" ] && read -r _hb_p <"$THINGINO_RSS_RUN_DIR/$1.pid"
	[ -n "$_hb_p" ] && [ -f "$THINGINO_PROC_DIR/$_hb_p/comm" ] &&
		read -r _hb_c <"$THINGINO_PROC_DIR/$_hb_p/comm"
	[ "$_hb_c" = "$1" ]
}

# Pending until the whole stack restarts: rvd runs and every running stack
# daemon's pid file is newer than the flag.
thingino_heartbeat_streamer_restart_pending() {
	[ -f "$THINGINO_STREAMER_RESTART_FLAG" ] || return 1
	thingino_heartbeat_rss_pid rvd || return 0
	for _hb_d in $THINGINO_RSS_DAEMONS; do
		[ "$THINGINO_RSS_RUN_DIR/$_hb_d.pid" -nt "$THINGINO_STREAMER_RESTART_FLAG" ] && continue
		thingino_heartbeat_rss_pid "$_hb_d" && return 0
	done
	return 1
}

# daynightd replaces ric as the day/night engine when selected (Kconfig
# makes RIC and daynightd mutually exclusive), so the raptor payload
# sources the daynight fields from daynightd the same way json-imp.cgi
# and the agent adapters do (agent PR #1475).
thingino_heartbeat_raptor_daynight_mode() {
	ric_status=$1
	if thingino_heartbeat_has_daynightd && [ -r /run/thingino/daynight_mode ]; then
		value=$(sed -n '1p' /run/thingino/daynight_mode 2>/dev/null | tr -d '\r\n ')
		case "$value" in
			day | night)
				printf '%s' "$value"
				return 0
				;;
		esac
	fi
	thingino_heartbeat_daynight_mode "$ric_status"
}

# Raptor/RIC owns day/night via raptor.conf, so the Auto button state
# (daynight_enabled) comes from the config, not from ric status (whose
# mode field is the live state, e.g. "night" while still in auto). With
# daynightd selected, /etc/thingino.json is the source instead.
thingino_heartbeat_raptor_daynight_enabled() {
	if thingino_heartbeat_has_daynightd; then
		value=$(jct "$THINGINO_CONFIG" get daynight.enabled 2>/dev/null | tr -d '\r\n"')
		case "$value" in
			true | 1) printf 'true' ;;
			*) printf 'false' ;;
		esac
		return 0
	fi
	mode=$(thingino_heartbeat_config_get ircut mode auto | tr 'A-Z' 'a-z')
	[ "$mode" = auto ] && printf 'true' || printf 'false'
}

# Raptor's ircut command reports ric's day/night state; the prudynt-era
# /tmp/ircutmode.txt file is never written on pure raptor images, but is
# the daynightd convention when daynightd is selected.
thingino_heartbeat_raptor_ircut_state() {
	if thingino_heartbeat_has_daynightd; then
		thingino_heartbeat_ircut_state
		return 0
	fi
	if command -v ircut >/dev/null 2>&1; then
		value=$(ircut read 2>/dev/null | tr -d '\r\n ')
		case "$value" in
			0 | 1)
				printf '%s' "$value"
				return 0
				;;
		esac
	fi
	printf 'null'
}

# Privacy toggles go through the agent, which keeps its own state file;
# /run/prudynt/privacy.active (the native payload's source) never exists
# on raptor.
thingino_heartbeat_raptor_privacy_enabled() {
	if [ -r "$THINGINO_RAPTOR_PRIVACY_STATE" ]; then
		value=$(sed -n '1p' "$THINGINO_RAPTOR_PRIVACY_STATE" 2>/dev/null | tr -d '\r\n')
		case "$value" in
			true | false)
				printf '%s' "$value"
				return 0
				;;
		esac
	fi
	printf 'false'
}

# The raptor color wrapper keeps /tmp/colormode.txt (1 = color, 0 = b&w,
# opposite of the UI convention); before the first manual toggle the file
# is absent, so fall back to the ric day/night state.
thingino_heartbeat_raptor_color_mode() {
	daynight_mode=$1
	if command -v color >/dev/null 2>&1; then
		value=$(color read 2>/dev/null | tr -d '\r\n ')
		case "$value" in
			1)
				printf '0'
				return 0
				;;
			0)
				printf '1'
				return 0
				;;
		esac
	fi
	case "$daynight_mode" in
		day)
			printf '0'
			;;
		night)
			printf '1'
			;;
		*)
			printf 'null'
			;;
	esac
}

thingino_heartbeat_raptor_payload() {
	now=$(date +%s)
	uptime=$(cut -d '.' -f 1 /proc/uptime 2>/dev/null || printf '0')
	ric_status=$(raptorctl ric status 2>/dev/null || true)
	rmr_status=$(raptorctl rmr status 2>/dev/null || true)

	daynight_mode=$(thingino_heartbeat_raptor_daynight_mode "$ric_status")
	daynight_enabled=$(thingino_heartbeat_raptor_daynight_enabled)
	if thingino_heartbeat_has_daynightd; then
		# daynightd telemetry is the photosensing source of truth
		daynight_brightness="null"
		if [ -r /run/thingino/daynight_brightness ]; then
			_v=$(cat /run/thingino/daynight_brightness 2>/dev/null | tr -d '\n')
			[ -n "$_v" ] && daynight_brightness=$_v
		fi
		total_gain=$(thingino_heartbeat_json_number_field total_gain "$(raptorctl rvd get-exposure 2>/dev/null || true)")
	else
		# Only the exposure figures are needed: the full heartbeat resource
		# builds every field this payload already has (about 0.6 s on a T41).
		_hb=$(agentctl runtime exposure 2>/dev/null || true)
		daynight_brightness=$(thingino_heartbeat_json_number_field daynight_brightness "$_hb")
		[ -n "$daynight_brightness" ] || daynight_brightness=null
		total_gain=$(thingino_heartbeat_json_number_field total_gain "$_hb")
	fi
	[ -n "$total_gain" ] || total_gain=null

	color_mode=$(thingino_heartbeat_raptor_color_mode "$daynight_mode")

	rec_ch0=false
	rec_ch1=false
	recording=$(thingino_heartbeat_json_bool_field recording "$rmr_status" || printf 'false')
	# In motion mode rmr records only on motion, so armed counts as on.
	if [ "$(thingino_heartbeat_json_string_field mode "$rmr_status")" = motion ]; then
		recording=$(thingino_heartbeat_json_bool_field enabled "$rmr_status" || printf 'false')
	fi
	case "$(thingino_heartbeat_record_channel)" in
		0)
			rec_ch0=$recording
			;;
		1)
			rec_ch1=$recording
			;;
	esac

	_hb_srp=false
	thingino_heartbeat_streamer_restart_pending && _hb_srp=true

	printf '{"time_now":%s,"uptime":%s,"daynight_brightness":%s,"total_gain":%s,"daynight_mode":"%s","rec_ch0":%s,"rec_ch1":%s,"motion_enabled":%s,"privacy_enabled":%s,"color_mode":%s,"mic_enabled":%s,"spk_enabled":%s,"daynight_enabled":%s,"ircut_state":%s,"ir850_state":%s,"ir940_state":%s,"white_state":%s,"wg_status":%s,"network_restart_pending":%s,"streamer_restart_pending":%s}\n' \
		"$now" \
		"$uptime" \
		"$daynight_brightness" \
		"$total_gain" \
		"$daynight_mode" \
		"$rec_ch0" \
		"$rec_ch1" \
		"$(thingino_heartbeat_config_bool_json motion enabled false)" \
		"$(thingino_heartbeat_raptor_privacy_enabled)" \
		"$color_mode" \
		"$(thingino_heartbeat_command_bool microphone "$(thingino_heartbeat_config_bool_json audio enabled true)")" \
		"$(thingino_heartbeat_command_bool speaker "$(thingino_heartbeat_config_bool_json audio ao_enabled false)")" \
		"$daynight_enabled" \
		"$(thingino_heartbeat_raptor_ircut_state)" \
		"$(thingino_heartbeat_light_state ir850)" \
		"$(thingino_heartbeat_light_state ir940)" \
		"$(thingino_heartbeat_light_state white)" \
		"$(thingino_heartbeat_wireguard_status)" \
		"$(thingino_heartbeat_network_restart_pending)" \
		"$_hb_srp"
}

thingino_heartbeat_native_payload() {
	# Quick path: read daynight mode and brightness from daynightd's files.
	# For full sensor data (total_gain, EV, etc), read /run/thingino/daynight_sensors.
	# Also try prudyntctl for mic/spk/image data which only prudynt can provide.

	now=$(date +%s)
	uptime=$(cut -d '.' -f 1 /proc/uptime 2>/dev/null || printf '0')

	# daynightd is the single source of truth for photosensing
	daynight_mode="unknown"
	if [ -r /run/thingino/daynight_mode ]; then
		daynight_mode=$(cat /run/thingino/daynight_mode 2>/dev/null | tr -d '\n')
	fi

	daynight_brightness="null"
	if [ -r /run/thingino/daynight_brightness ]; then
		_v=$(cat /run/thingino/daynight_brightness 2>/dev/null | tr -d '\n')
		[ -n "$_v" ] && daynight_brightness=$_v
	fi

	# Sensor telemetry from daynightd's JSON file.
	# Use brightness_percent for the button display (0-100, user-friendly).
	# ev_log2 / primary_signal are available in the sensor file for charts.
	total_gain="null"
	if [ -r /run/thingino/daynight_sensors ] && command -v jct >/dev/null 2>&1; then
		_bp=$(jct /run/thingino/daynight_sensors get brightness_percent 2>/dev/null | tr -d '\n"')
		[ -n "$_bp" ] && [ "$_bp" != "null" ] && total_gain=$_bp
	fi

	_color_mode="null"
	case "$daynight_mode" in
		day) _color_mode=0 ;;
		night) _color_mode=1 ;;
	esac

	# Audio and image from prudyntctl (prudynt still owns these)
	mic_enabled=0
	spk_enabled=0
	unset _mic_queried _spk_queried
	if command -v prudyntctl >/dev/null 2>&1; then
		_tmp=$(mktemp)
		if timeout 1 prudyntctl json '{"audio":{"mic_enabled":null,"spk_enabled":null},"image":{"running_mode":null}}' >"$_tmp" 2>/dev/null; then
			_mic_val=$(jct "$_tmp" get audio.mic_enabled 2>/dev/null | tr -d '\n"')
			case "$_mic_val" in true | 1)
				mic_enabled=1
				_mic_queried=1
				;;
			*)
				mic_enabled=0
				_mic_queried=1
				;;
			esac
			_spk_val=$(jct "$_tmp" get audio.spk_enabled 2>/dev/null | tr -d '\n"')
			case "$_spk_val" in true | 1)
				spk_enabled=1
				_spk_queried=1
				;;
			*)
				spk_enabled=0
				_spk_queried=1
				;;
			esac
			# Always prefer image.running_mode from prudynt for color_mode
			# (it reflects actual ISP state, unlike daynight_mode which is the
			# photosensing policy and may not match after a manual toggle)
			_cm=$(jct "$_tmp" get image.running_mode 2>/dev/null | tr -d '\n"')
			case "$_cm" in 1) _color_mode=1 ;; 0) _color_mode=0 ;; esac
		fi
		rm -f "$_tmp"
	fi

	daynight_enabled="false"
	if [ -f /etc/thingino.json ] && command -v jct >/dev/null 2>&1; then
		_val=$(jct /etc/thingino.json get daynight.enabled 2>/dev/null | tr -d '\n"')
		case "$_val" in true | 1) daynight_enabled=1 ;; *) daynight_enabled=0 ;; esac
	fi

	rec_ch0=0
	rec_ch1=0
	[ -f /run/prudynt/mp4ctl-ch0.active ] && rec_ch0=1
	[ -f /run/prudynt/mp4ctl-ch1.active ] && rec_ch1=1

	motion_enabled=0
	[ -f /run/prudynt/motion.active ] && motion_enabled=1

	privacy_enabled=0
	[ -f /run/prudynt/privacy.active ] && privacy_enabled=1

	# mic/spk: prefer prudyntctl query, fall back to runtime files
	if [ -z "${_mic_queried:-}" ]; then
		mic_enabled=0
		[ -f /run/prudynt/mic.active ] && mic_enabled=1
		spk_enabled=0
		[ -f /run/prudynt/spk.active ] && spk_enabled=1
	fi

	wg_status="0"
	if command -v wg >/dev/null 2>&1; then
		case "$(wg show wg0 2>/dev/null)" in
			*"latest handshake"*) wg_status="1" ;;
		esac
	fi

	printf '{"time_now":%s,"uptime":%s,"daynight_brightness":%s,"total_gain":%s,"daynight_mode":"%s","rec_ch0":%s,"rec_ch1":%s,"motion_enabled":%s,"privacy_enabled":%s,"color_mode":%s,"mic_enabled":%s,"spk_enabled":%s,"daynight_enabled":%s,"ircut_state":%s,"ir850_state":%s,"ir940_state":%s,"white_state":%s,"wg_status":%s,"network_restart_pending":%s}\n' \
		"$now" "$uptime" "$daynight_brightness" "$total_gain" "$daynight_mode" "$rec_ch0" "$rec_ch1" \
		"$motion_enabled" "$privacy_enabled" "$_color_mode" "$mic_enabled" "$spk_enabled" \
		"$daynight_enabled" \
		"$(thingino_heartbeat_ircut_state)" \
		"$(thingino_heartbeat_light_state ir850)" \
		"$(thingino_heartbeat_light_state ir940)" \
		"$(thingino_heartbeat_light_state white)" \
		"$wg_status" \
		"$(thingino_heartbeat_network_restart_pending)"
}

thingino_heartbeat_payload() {
	if thingino_heartbeat_raptor_available; then
		thingino_heartbeat_raptor_payload
	else
		thingino_heartbeat_native_payload
	fi
}

# Every open WebUI tab runs its own SSE heartbeat loop, and a payload costs
# about 0.5 s of shell work on a loaded SoC. Share one payload for
# HEARTBEAT_SHARED_TTL seconds, so N tabs cost the same as one. agentctl
# moves AGENT_CHANGE_STAMP on every settings write, which retires the copy.
THINGINO_HEARTBEAT_SHARED="${THINGINO_HEARTBEAT_SHARED:-/tmp/heartbeat.json}"

thingino_heartbeat_shared_valid() {
	[ -s "$_hbs_f" ] || return 1
	_hbs_stamp=${AGENT_CHANGE_STAMP:-/run/agent/changed}
	if [ -e "$_hbs_stamp" ] && ! [ "$_hbs_f" -nt "$_hbs_stamp" ]; then
		return 1
	fi
	_hbs_age=$(($(date +%s) - $(stat -c %Y "$_hbs_f" 2>/dev/null || echo 0)))
	[ "$_hbs_age" -ge 0 ] && [ "$_hbs_age" -lt "${HEARTBEAT_SHARED_TTL:-4}" ]
}

thingino_heartbeat_payload_shared() {
	_hbs_f=$THINGINO_HEARTBEAT_SHARED
	_hbs_lock="$_hbs_f.lock"
	# cat fails if the file was replaced away after the check; build then.
	if thingino_heartbeat_shared_valid && cat "$_hbs_f" 2>/dev/null; then
		return 0
	fi
	if ! mkdir "$_hbs_lock" 2>/dev/null; then
		_hbs_lage=$(($(date +%s) - $(stat -c %Y "$_hbs_lock" 2>/dev/null || date +%s)))
		if [ "$_hbs_lage" -le 30 ]; then
			# Another request is building it: wait up to 3 s and share it.
			_hbs_end=$(($(date +%s) + 3))
			while [ -d "$_hbs_lock" ] && [ "$(date +%s)" -lt "$_hbs_end" ]; do
				sleep 0.2
			done
			if thingino_heartbeat_shared_valid && cat "$_hbs_f" 2>/dev/null; then
				return 0
			fi
			thingino_heartbeat_payload
			return 0
		fi
		# Left by a killed builder.
		rmdir "$_hbs_lock" 2>/dev/null
		mkdir "$_hbs_lock" 2>/dev/null || {
			thingino_heartbeat_payload
			return 0
		}
	fi
	_hbs_tmp="$_hbs_f.$$"
	# A subshell keeps the builders off this function's variables.
	(thingino_heartbeat_payload) >"$_hbs_tmp" 2>/dev/null
	if [ -s "$_hbs_tmp" ]; then
		cat "$_hbs_tmp"
		mv -f "$_hbs_tmp" "$_hbs_f"
	else
		rm -f "$_hbs_tmp"
	fi
	rmdir "$_hbs_lock" 2>/dev/null
	return 0
}
