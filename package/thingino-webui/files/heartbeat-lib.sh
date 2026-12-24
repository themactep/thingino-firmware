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

thingino_heartbeat_ircut_state() {
	value=
	if [ -r "$THINGINO_IRCUT_MODE_FILE" ]; then
		IFS= read -r value <"$THINGINO_IRCUT_MODE_FILE" 2>/dev/null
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

# The helpers below set _hb_val instead of printing, so that a field of the
# raptor payload costs no process.

# First scalar value of "key" in a compact JSON object, quotes stripped.
thingino_heartbeat_field() {
	_hb_val=
	case "$2" in
		*"\"$1\":"*)
			_hb_val=${2#*\""$1"\":}
			_hb_val=${_hb_val%%[,\}]*}
			_hb_val=${_hb_val# }
			_hb_val=${_hb_val#\"}
			_hb_val=${_hb_val%\"}
			;;
	esac
}

# raptorctl config get <section> <key>, or the default: one process.
thingino_heartbeat_config_val() {
	_hb_val=$(raptorctl config get "$1" "$2" 2>/dev/null)
	_hb_val=${_hb_val#\"}
	_hb_val=${_hb_val%\"}
	[ -n "$_hb_val" ] || _hb_val=$3
}

# true/false for a config value.
thingino_heartbeat_bool_val() {
	case "$1" in
		1 | [Tt][Rr][Uu][Ee] | [Yy][Ee][Ss] | [Oo][Nn]) _hb_val=true ;;
		0 | [Ff][Aa][Ll][Ss][Ee] | [Nn][Oo] | [Oo][Ff][Ff]) _hb_val=false ;;
		*) _hb_val=${2:-false} ;;
	esac
}

# agent_exposure_brightness of thingino-raptor's agent-adapter, on a log
# scale: 100 us at 1x gain is 100 %, 25 s at 1x is 0 %. Keep them in step.
thingino_heartbeat_exposure_brightness_val() {
	thingino_heartbeat_field exposure_us "$1"
	_hb_us=$_hb_val
	thingino_heartbeat_field total_gain "$1"
	_hb_gain=$_hb_val
	_hb_val=null
	case "$_hb_us$_hb_gain" in '' | *[!0-9]*) return 0 ;; esac
	[ -n "$_hb_us" ] && [ -n "$_hb_gain" ] || return 0
	_hb_e=$((_hb_us * _hb_gain / 256))
	[ "$_hb_e" -ge 1 ] || _hb_e=1
	_hb_x=$_hb_e
	_hb_n=0
	while [ "$_hb_x" -ge 2 ]; do
		_hb_x=$((_hb_x / 2))
		_hb_n=$((_hb_n + 1))
	done
	_hb_m=$((_hb_e * 65536 >> _hb_n))
	_hb_f=0
	_hb_i=0
	while [ "$_hb_i" -lt 8 ]; do
		_hb_m=$((_hb_m * _hb_m / 65536))
		if [ "$_hb_m" -ge 131072 ]; then
			_hb_m=$((_hb_m / 2))
			_hb_f=$((_hb_f * 2 + 1))
		else
			_hb_f=$((_hb_f * 2))
		fi
		_hb_i=$((_hb_i + 1))
	done
	_hb_val=$((((6291 - (_hb_n * 256 + _hb_f)) * 100 + 2295) / 4590))
	[ "$_hb_val" -ge 0 ] || _hb_val=0
	[ "$_hb_val" -le 100 ] || _hb_val=100
}

thingino_heartbeat_raptor_payload() {
	now=$(date +%s)
	read -r uptime _ </proc/uptime 2>/dev/null || uptime=0
	uptime=${uptime%%.*}
	ric_status=$(raptorctl ric status 2>/dev/null)
	rmr_status=$(raptorctl rmr status 2>/dev/null)
	exposure_status=$(raptorctl rvd get-exposure 2>/dev/null)

	thingino_heartbeat_field state "$ric_status"
	ric_state=$_hb_val

	_hb_daynightd=0
	command -v daynightd >/dev/null 2>&1 && _hb_daynightd=1

	# Day/night mode: daynightd's file when it is the engine, else ric's
	# state, else the ircut mode file.
	daynight_mode=
	if [ "$_hb_daynightd" = 1 ] && [ -r /run/thingino/daynight_mode ]; then
		read -r daynight_mode </run/thingino/daynight_mode 2>/dev/null
	fi
	case "$daynight_mode" in
		day | night) ;;
		*)
			case "$ric_state" in
				day | night) daynight_mode=$ric_state ;;
				*)
					_hb_ircut_file=
					[ -r "$THINGINO_IRCUT_MODE_FILE" ] &&
						read -r _hb_ircut_file <"$THINGINO_IRCUT_MODE_FILE" 2>/dev/null
					case "$_hb_ircut_file" in
						0) daynight_mode=night ;;
						1) daynight_mode=day ;;
						*) daynight_mode=unknown ;;
					esac
					;;
			esac
			;;
	esac

	thingino_heartbeat_field total_gain "$exposure_status"
	total_gain=$_hb_val
	case "$total_gain" in '' | *[!0-9.-]*) total_gain=null ;; esac

	if [ "$_hb_daynightd" = 1 ]; then
		# daynightd telemetry is the photosensing source of truth
		daynight_brightness=
		[ -r /run/thingino/daynight_brightness ] &&
			read -r daynight_brightness </run/thingino/daynight_brightness 2>/dev/null
		[ -n "$daynight_brightness" ] || daynight_brightness=null
		_hb_de=$(jct "$THINGINO_CONFIG" get daynight.enabled 2>/dev/null)
		_hb_de=${_hb_de#\"}
		_hb_de=${_hb_de%\"}
		case "$_hb_de" in
			true | 1) daynight_enabled=true ;;
			*) daynight_enabled=false ;;
		esac
		ircut_state=null
		_hb_ircut_file=
		[ -r "$THINGINO_IRCUT_MODE_FILE" ] &&
			read -r _hb_ircut_file <"$THINGINO_IRCUT_MODE_FILE" 2>/dev/null
		case "$_hb_ircut_file" in 0 | 1) ircut_state=$_hb_ircut_file ;; esac
	else
		# From the exposure read above, not from agentctl runtime
		# heartbeat, which loads the whole agent adapter for this number.
		thingino_heartbeat_exposure_brightness_val "$exposure_status"
		daynight_brightness=$_hb_val
		thingino_heartbeat_config_val ircut mode auto
		case "$_hb_val" in
			[Aa][Uu][Tt][Oo]) daynight_enabled=true ;;
			*) daynight_enabled=false ;;
		esac
		# What the ircut wrapper's "read" answers: ric's day/night state.
		ircut_state=null
		if command -v ircut >/dev/null 2>&1; then
			case "$ric_state" in
				night) ircut_state=0 ;;
				day) ircut_state=1 ;;
			esac
		fi
	fi

	# What the color wrapper's "read" answers: /tmp/colormode.txt (1 =
	# color, 0 = b&w, opposite of the UI), else the day/night state.
	color_mode=
	if command -v color >/dev/null 2>&1 && [ -r /tmp/colormode.txt ]; then
		_hb_cm=
		read -r _hb_cm </tmp/colormode.txt 2>/dev/null
		case "$_hb_cm" in
			1) color_mode=0 ;;
			0) color_mode=1 ;;
		esac
	fi
	if [ -z "$color_mode" ]; then
		case "$daynight_mode" in
			day) color_mode=0 ;;
			night) color_mode=1 ;;
			*) color_mode=null ;;
		esac
	fi

	rec_ch0=false
	rec_ch1=false
	thingino_heartbeat_field recording "$rmr_status"
	case "$_hb_val" in true) recording=true ;; *) recording=false ;; esac
	thingino_heartbeat_config_val recording stream 0
	case "$_hb_val" in
		1) rec_ch1=$recording ;;
		'' | *[!0-9]* | 0) rec_ch0=$recording ;;
	esac

	thingino_heartbeat_config_val motion enabled false
	thingino_heartbeat_bool_val "$_hb_val"
	motion_enabled=$_hb_val

	# The microphone and speaker wrappers' "status" is this same read.
	thingino_heartbeat_config_val audio enabled true
	thingino_heartbeat_bool_val "$_hb_val"
	mic_enabled=$_hb_val
	thingino_heartbeat_config_val audio ao_enabled false
	thingino_heartbeat_bool_val "$_hb_val"
	spk_enabled=$_hb_val

	privacy_enabled=false
	if [ -r "$THINGINO_RAPTOR_PRIVACY_STATE" ]; then
		_hb_pv=
		read -r _hb_pv <"$THINGINO_RAPTOR_PRIVACY_STATE" 2>/dev/null
		case "$_hb_pv" in true | false) privacy_enabled=$_hb_pv ;; esac
	fi

	# Slow-changing hardware fields, refreshed every 3rd interval; a
	# board without wg0 costs nothing here.
	_hb_slow_tick=${_hb_slow_tick:-2}
	_hb_slow_tick=$((_hb_slow_tick + 1))
	if [ "$_hb_slow_tick" -ge 3 ]; then
		_hb_slow_tick=0
		_hb_wg=0
		if [ -e /sys/class/net/wg0 ]; then
			_hb_wg=$(thingino_heartbeat_wireguard_status)
		fi
		_hb_ir850=
		_hb_ir940=
		_hb_white=
		if command -v light >/dev/null 2>&1; then
			_hb_ir850=$(light ir850 read 2>/dev/null)
			_hb_ir940=$(light ir940 read 2>/dev/null)
			_hb_white=$(light white read 2>/dev/null)
		fi
	fi
	case "${_hb_ir850:-}" in 0 | 1) ;; *) _hb_ir850=null ;; esac
	case "${_hb_ir940:-}" in 0 | 1) ;; *) _hb_ir940=null ;; esac
	case "${_hb_white:-}" in 0 | 1) ;; *) _hb_white=null ;; esac

	_hb_net=false
	[ -f "$THINGINO_NETWORK_RESTART_FLAG" ] && _hb_net=true
	_hb_srp=false
	thingino_heartbeat_streamer_restart_pending && _hb_srp=true

	printf '{"time_now":%s,"uptime":%s,"daynight_brightness":%s,"total_gain":%s,"daynight_mode":"%s","rec_ch0":%s,"rec_ch1":%s,"motion_enabled":%s,"privacy_enabled":%s,"color_mode":%s,"mic_enabled":%s,"spk_enabled":%s,"daynight_enabled":%s,"ircut_state":%s,"ir850_state":%s,"ir940_state":%s,"white_state":%s,"wg_status":%s,"network_restart_pending":%s,"streamer_restart_pending":%s}\n' \
		"$now" "$uptime" "$daynight_brightness" "$total_gain" "$daynight_mode" \
		"$rec_ch0" "$rec_ch1" "$motion_enabled" "$privacy_enabled" "$color_mode" \
		"$mic_enabled" "$spk_enabled" "$daynight_enabled" "$ircut_state" \
		"$_hb_ir850" "$_hb_ir940" "$_hb_white" "${_hb_wg:-0}" "$_hb_net" \
		"$_hb_srp"
}

thingino_heartbeat_native_payload() {
	# Shell builtins where possible; the slow hardware fields (wg, lights)
	# are cached between intervals.

	now=$(date +%s)

	read -r uptime _ </proc/uptime 2>/dev/null || uptime=0
	uptime=${uptime%%.*}

	daynight_mode="unknown"
	[ -r /run/thingino/daynight_mode ] &&
		read -r daynight_mode </run/thingino/daynight_mode 2>/dev/null

	daynight_brightness="null"
	if [ -r /run/thingino/daynight_brightness ]; then
		read -r daynight_brightness </run/thingino/daynight_brightness 2>/dev/null
		[ -n "$daynight_brightness" ] || daynight_brightness="null"
	fi

	total_gain="null"
	if [ -r /run/thingino/daynight_sensors ] && command -v jct >/dev/null 2>&1; then
		_bp=$(jct /run/thingino/daynight_sensors get brightness_percent 2>/dev/null)
		_bp=${_bp#\"}
		_bp=${_bp%\"}
		[ -n "$_bp" ] && [ "$_bp" != "null" ] && total_gain=$_bp
	fi

	_color_mode="null"
	case "$daynight_mode" in
		day) _color_mode=0 ;;
		night) _color_mode=1 ;;
	esac

	mic_enabled=0
	[ -f /run/prudynt/mic.active ] && mic_enabled=1
	spk_enabled=0
	[ -f /run/prudynt/spk.active ] && spk_enabled=1

	# Prefer prudynt's running_mode (actual ISP state) for color_mode;
	# fall back to daynight_mode (photosensing policy).
	if [ -r /run/prudynt/running_mode ]; then
		read -r _cm </run/prudynt/running_mode 2>/dev/null
		case "$_cm" in 1) _color_mode=1 ;; 0) _color_mode=0 ;; esac
	fi

	daynight_enabled="false"
	if [ -f /etc/thingino.json ] && command -v jct >/dev/null 2>&1; then
		_val=$(jct /etc/thingino.json get daynight.enabled 2>/dev/null)
		_val=${_val#\"}
		_val=${_val%\"}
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

	ircut_state=$(thingino_heartbeat_ircut_state)

	# Slow-changing hardware fields, refreshed every 3rd interval.
	_hb_slow_tick=${_hb_slow_tick:-2}
	_hb_slow_tick=$((_hb_slow_tick + 1))
	if [ "$_hb_slow_tick" -ge 3 ]; then
		_hb_slow_tick=0
		_hb_wg=0
		if command -v wg >/dev/null 2>&1; then
			case "$(wg show wg0 2>/dev/null)" in
				*"latest handshake"*) _hb_wg=1 ;;
			esac
		fi
		_hb_ir850=$(light ir850 read 2>/dev/null)
		_hb_ir940=$(light ir940 read 2>/dev/null)
		_hb_white=$(light white read 2>/dev/null)
	fi
	case "${_hb_ir850:-}" in 0 | 1) ;; *) _hb_ir850=null ;; esac
	case "${_hb_ir940:-}" in 0 | 1) ;; *) _hb_ir940=null ;; esac
	case "${_hb_white:-}" in 0 | 1) ;; *) _hb_white=null ;; esac

	printf '{"time_now":%s,"uptime":%s,"daynight_brightness":%s,"total_gain":%s,"daynight_mode":"%s","rec_ch0":%s,"rec_ch1":%s,"motion_enabled":%s,"privacy_enabled":%s,"color_mode":%s,"mic_enabled":%s,"spk_enabled":%s,"daynight_enabled":%s,"ircut_state":%s,"ir850_state":%s,"ir940_state":%s,"white_state":%s,"wg_status":%s,"network_restart_pending":%s}\n' \
		"$now" "$uptime" "$daynight_brightness" "$total_gain" "$daynight_mode" "$rec_ch0" "$rec_ch1" \
		"$motion_enabled" "$privacy_enabled" "$_color_mode" "$mic_enabled" "$spk_enabled" \
		"$daynight_enabled" "$ircut_state" "${_hb_ir850}" "${_hb_ir940}" "${_hb_white}" "${_hb_wg:-0}" \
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
