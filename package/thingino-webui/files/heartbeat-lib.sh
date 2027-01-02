#!/bin/sh
# shellcheck disable=SC2018,SC2019,SC3043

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

# For agent_exposure_brightness.
# shellcheck source=/dev/null  # installed by thingino-agent
[ ! -r /usr/libexec/agent/lib.sh ] || . /usr/libexec/agent/lib.sh

# Set $hb_now: BusyBox ash has the time as a variable.
thingino_heartbeat_now() {
	# shellcheck disable=SC3028
	hb_now=${EPOCHSECONDS:-$(date +%s)}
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

# Set hb_<name> from the daemons' answers, empty where there is none. The awk
# prints nine lines in a fixed order, "=" and the value. A value is part of
# one input line, so it cannot add a line, and the shell only ever assigns it.
# The lines that name the next answer start with a mark no answer can know.
thingino_heartbeat_raptor_query() {
	local mark IFS='
'
	read -r mark </proc/sys/kernel/random/uuid || mark=$$
	set -f
	# shellcheck disable=SC2046  # one word a line
	set -- $({
		echo "$mark ric"
		raptorctl ric status
		echo "$mark rmr"
		raptorctl rmr status
		echo "$mark exposure"
		raptorctl rvd get-exposure
		echo "$mark motion"
		raptorctl config get motion enabled
		echo "$mark mic"
		raptorctl config get audio enabled
		echo "$mark spk"
		raptorctl config get audio ao_enabled
		echo "$mark ircut_mode"
		raptorctl config get ircut mode
		echo "$mark rec_stream"
		raptorctl config get recording stream
	} 2>/dev/null | awk -v mark="$mark" '
		# The last "key":value of that form on the line, without the key.
		function field(key, form,  rest, v) {
			rest = $0
			form = "\"" key "\"[ \t]*:[ \t]*" form
			while (match(rest, form)) {
				v = substr(rest, RSTART, RLENGTH)
				rest = substr(rest, RSTART + RLENGTH)
			}
			sub(/^[^:]*:[ \t]*/, "", v)
			return v
		}
		function set(name, v) {
			gsub(/["\r]/, "", v)
			if (val[name] == "") val[name] = v
		}
		$1 == mark { from = $2; next }
		from == "ric" { set("state", field("state", "\"[^\"]*\"")); next }
		# In motion mode rmr records only on motion, so armed counts as on.
		from == "rmr" {
			on = field("mode", "\"[^\"]*\"") == "\"motion\"" ? "enabled" : "recording"
			set("recording", field(on, "(true|false)"))
			next
		}
		from == "exposure" {
			set("total_gain", field("total_gain", "-?[0-9]+(\\.[0-9]+)?"))
			set("exposure_us", field("exposure_us", "-?[0-9]+(\\.[0-9]+)?"))
			next
		}
		{ set(from, $0) }
		END {
			n = split("state recording total_gain exposure_us motion mic spk ircut_mode rec_stream", order, " ")
			for (i = 1; i <= n; i++) print "=" val[order[i]]
		}
	')
	set +f
	[ $# -eq 9 ] || set -- = = = = = = = = =
	hb_state=${1#=} hb_recording=${2#=} hb_total_gain=${3#=} hb_exposure_us=${4#=}
	hb_motion=${5#=} hb_mic=${6#=} hb_spk=${7#=} hb_ircut_mode=${8#=} hb_rec_stream=${9#=}
}

# thingino_heartbeat_true <value> <value when empty>
thingino_heartbeat_true() {
	case "${1:-$2}" in
		1 | [Tt][Rr][Uu][Ee] | [Yy][Ee][Ss] | [Oo][Nn]) return 0 ;;
	esac
	return 1
}

thingino_heartbeat_first_line() {
	hb_line=
	[ ! -r "$1" ] || read -r hb_line <"$1"
}

# daynightd replaces ric as the day/night engine when selected (Kconfig
# makes RIC and daynightd mutually exclusive), so the raptor payload
# sources the daynight fields from daynightd the same way json-imp.cgi
# and the agent adapters do (agent PR #1475). Raptor/RIC keeps the mode in
# raptor.conf, so the Auto button state (daynight_enabled) comes from the
# config, not from ric status, whose mode field is the live state.
thingino_heartbeat_raptor_daynight() {
	thingino_heartbeat_first_line "$THINGINO_IRCUT_MODE_FILE"
	case "$hb_line" in
		0) hb_file_mode=night ircut_state=0 ;;
		1) hb_file_mode=day ircut_state=1 ;;
		*) hb_file_mode=unknown ircut_state=null ;;
	esac
	case "$hb_state" in
		day | night) daynight_mode=$hb_state ;;
		*) daynight_mode=$hb_file_mode ;;
	esac
	daynight_brightness=
	daynight_enabled=false
	if thingino_heartbeat_has_daynightd; then
		thingino_heartbeat_first_line /run/thingino/daynight_mode
		case "$hb_line" in
			day | night) daynight_mode=$hb_line ;;
		esac
		case "$(jct "$THINGINO_CONFIG" get daynight.enabled 2>/dev/null)" in
			true | 1) daynight_enabled=true ;;
		esac
		# daynightd telemetry is the photosensing source of truth
		thingino_heartbeat_first_line /run/thingino/daynight_brightness
		daynight_brightness=$hb_line
		return 0
	fi
	case "${hb_ircut_mode:-auto}" in
		[Aa][Uu][Tt][Oo]) daynight_enabled=true ;;
	esac
	# ric owns the filter pins, and the filter follows its state.
	ircut_state=null
	if command -v ircut >/dev/null 2>&1; then
		case "$hb_state" in
			night) ircut_state=0 ;;
			day) ircut_state=1 ;;
		esac
	fi
	if command -v agent_exposure_brightness >/dev/null 2>&1; then
		agent_exposure_brightness "$hb_exposure_us" "$hb_total_gain"
		daynight_brightness=$value
	fi
}

# The raptor color wrapper keeps /tmp/colormode.txt (1 = color, 0 = b&w,
# opposite of the UI convention); before the first manual toggle the file
# is absent, so fall back to the day/night state.
thingino_heartbeat_raptor_color_mode() {
	case "$daynight_mode" in
		day) color_mode=0 ;;
		night) color_mode=1 ;;
		*) color_mode=null ;;
	esac
	command -v color >/dev/null 2>&1 || return 0
	thingino_heartbeat_first_line /tmp/colormode.txt
	case "$hb_line" in
		1) color_mode=0 ;;
		0) color_mode=1 ;;
	esac
}

# raptor's light command reads all types in one start, others one by one.
thingino_heartbeat_raptor_lights() {
	hb_lights=$(light states ir850 ir940 white 2>/dev/null)
	case "$hb_lights" in
		*[!01nul\ ]*) hb_lights= ;;
	esac
	case "$hb_lights" in
		[01n]*' '[01n]*' '[01n]*) ;;
		*)
			hb_lights="$(thingino_heartbeat_light_state ir850) $(thingino_heartbeat_light_state ir940) $(thingino_heartbeat_light_state white)"
			;;
	esac
	ir850_state=${hb_lights%% *}
	white_state=${hb_lights##* }
	ir940_state=${hb_lights#* }
	ir940_state=${ir940_state%% *}
}

thingino_heartbeat_raptor_payload() {
	thingino_heartbeat_raptor_query
	thingino_heartbeat_raptor_daynight
	thingino_heartbeat_raptor_color_mode
	thingino_heartbeat_raptor_lights

	rec_ch0=false
	rec_ch1=false
	case "$hb_rec_stream" in
		'' | *[!0-9]*) hb_rec_stream=0 ;;
	esac
	case "$hb_rec_stream" in
		0) rec_ch0=${hb_recording:-false} ;;
		1) rec_ch1=${hb_recording:-false} ;;
	esac

	motion_enabled=false
	! thingino_heartbeat_true "$hb_motion" false || motion_enabled=true
	mic_enabled=false
	! thingino_heartbeat_true "$hb_mic" true || mic_enabled=true
	spk_enabled=false
	! thingino_heartbeat_true "$hb_spk" false || spk_enabled=true

	# Privacy toggles go through the agent, which keeps its own state file.
	thingino_heartbeat_first_line "$THINGINO_RAPTOR_PRIVACY_STATE"
	[ "$hb_line" = true ] && privacy_enabled=true || privacy_enabled=false

	thingino_heartbeat_first_line /sys/class/net/wg0/operstate
	[ "$hb_line" = up ] && wg_status=1 || wg_status=0

	[ -f "$THINGINO_NETWORK_RESTART_FLAG" ] && _hb_nrp=true || _hb_nrp=false
	_hb_srp=false
	thingino_heartbeat_streamer_restart_pending && _hb_srp=true

	thingino_heartbeat_first_line /proc/uptime
	thingino_heartbeat_now
	printf '{"time_now":%s,"uptime":%s,"daynight_brightness":%s,"total_gain":%s,"daynight_mode":"%s","rec_ch0":%s,"rec_ch1":%s,"motion_enabled":%s,"privacy_enabled":%s,"color_mode":%s,"mic_enabled":%s,"spk_enabled":%s,"daynight_enabled":%s,"ircut_state":%s,"ir850_state":%s,"ir940_state":%s,"white_state":%s,"wg_status":%s,"network_restart_pending":%s,"streamer_restart_pending":%s}\n' \
		"$hb_now" "${hb_line%%.*}" "${daynight_brightness:-null}" "${hb_total_gain:-null}" "$daynight_mode" \
		"$rec_ch0" "$rec_ch1" "$motion_enabled" "$privacy_enabled" "$color_mode" "$mic_enabled" "$spk_enabled" \
		"$daynight_enabled" "$ircut_state" "$ir850_state" "$ir940_state" "$white_state" "$wg_status" \
		"$_hb_nrp" "$_hb_srp"
}

thingino_heartbeat_native_payload() {
	# Quick path: read daynight mode and brightness from daynightd's files.
	# For full sensor data (total_gain, EV, etc), read /run/thingino/daynight_sensors.
	# Also try prudyntctl for mic/spk/image data which only prudynt can provide.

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

	thingino_heartbeat_now
	printf '{"time_now":%s,"uptime":%s,"daynight_brightness":%s,"total_gain":%s,"daynight_mode":"%s","rec_ch0":%s,"rec_ch1":%s,"motion_enabled":%s,"privacy_enabled":%s,"color_mode":%s,"mic_enabled":%s,"spk_enabled":%s,"daynight_enabled":%s,"ircut_state":%s,"ir850_state":%s,"ir940_state":%s,"white_state":%s,"wg_status":%s,"network_restart_pending":%s}\n' \
		"$hb_now" "$uptime" "$daynight_brightness" "$total_gain" "$daynight_mode" "$rec_ch0" "$rec_ch1" \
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

# Every open WebUI tab runs its own SSE heartbeat loop. Share one payload for
# HEARTBEAT_SHARED_TTL seconds, so N tabs cost the same as one. agentctl
# moves AGENT_CHANGE_STAMP on every settings write, which retires the copy.
THINGINO_HEARTBEAT_SHARED="${THINGINO_HEARTBEAT_SHARED:-/tmp/heartbeat.json}"

# Set $heartbeat_data to the shared copy, whose first field is its time.
thingino_heartbeat_shared_read() {
	heartbeat_data=
	[ -s "$_hbs_f" ] || return 1
	_hbs_stamp=${AGENT_CHANGE_STAMP:-/run/agent/changed}
	if [ -e "$_hbs_stamp" ] && ! [ "$_hbs_f" -nt "$_hbs_stamp" ]; then
		return 1
	fi
	read -r heartbeat_data <"$_hbs_f" || return 1
	_hbs_time=${heartbeat_data#*:}
	_hbs_time=${_hbs_time%%,*}
	case "$_hbs_time" in
		'' | *[!0-9]*) return 1 ;;
	esac
	thingino_heartbeat_now
	_hbs_age=$((hb_now - _hbs_time))
	[ "$_hbs_age" -ge 0 ] && [ "$_hbs_age" -lt "${HEARTBEAT_SHARED_TTL:-4}" ]
}

# Create the lock file, or fail if there is one.
thingino_heartbeat_lock() {
	set -C
	{ printf '' >"$_hbs_lock"; } 2>/dev/null
	_hbs_rc=$?
	set +C
	return "$_hbs_rc"
}

# Set $heartbeat_data to a payload at most HEARTBEAT_SHARED_TTL seconds old.
thingino_heartbeat_load() {
	_hbs_f=$THINGINO_HEARTBEAT_SHARED
	_hbs_lock="$_hbs_f.lock"
	thingino_heartbeat_shared_read && return 0
	if ! thingino_heartbeat_lock; then
		_hbs_lage=$(($(date +%s) - $(stat -c %Y "$_hbs_lock" 2>/dev/null || date +%s)))
		if [ "$_hbs_lage" -le 30 ]; then
			# Another request is building it: wait up to 3 s and share it.
			_hbs_end=$(($(date +%s) + 3))
			while [ -e "$_hbs_lock" ] && [ "$(date +%s)" -lt "$_hbs_end" ]; do
				sleep 0.2
			done
			thingino_heartbeat_shared_read && return 0
			heartbeat_data=$(thingino_heartbeat_payload)
			return 0
		fi
		# Left by a killed builder.
		rm -f "$_hbs_lock" 2>/dev/null
		thingino_heartbeat_lock || {
			heartbeat_data=$(thingino_heartbeat_payload)
			return 0
		}
	fi
	# A file of its own, so that a second builder after a stale lock cannot
	# touch it. The subshell keeps the builders off this shell's variables.
	_hbs_tmp="$_hbs_f.$$"
	(thingino_heartbeat_payload) >"$_hbs_tmp" 2>/dev/null
	heartbeat_data=
	read -r heartbeat_data <"$_hbs_tmp"
	[ -z "$heartbeat_data" ] || mv -f "$_hbs_tmp" "$_hbs_f"
	rm -f "$_hbs_tmp" "$_hbs_lock" 2>/dev/null
	return 0
}
