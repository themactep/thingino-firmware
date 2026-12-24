#!/bin/sh
# The web UI's side of S99heartbeat, for json-heartbeat.cgi and
# json-heartbeat-slow.cgi. Shell builtins only while the daemon answers.

HEARTBEAT_LIB="${HEARTBEAT_LIB:-/usr/libexec/thingino-webui/heartbeat-lib.sh}"
HEARTBEAT_RUN="${HEARTBEAT_RUN:-/run/thingino}"
HEARTBEAT_PIDFILE="${HEARTBEAT_PIDFILE:-/var/run/heartbeatd.pid}"

heartbeat_daemon_alive() {
	_hbc_pid=
	_hbc_cmd=
	[ -r "$HEARTBEAT_PIDFILE" ] && read -r _hbc_pid <"$HEARTBEAT_PIDFILE"
	[ -n "$_hbc_pid" ] && [ -r "/proc/$_hbc_pid/cmdline" ] &&
		read -r _hbc_cmd <"/proc/$_hbc_pid/cmdline"
	case "$_hbc_cmd" in *S99heartbeat*) return 0 ;; esac
	return 1
}

# Sets _hbc_stamp to agentctl's stamp, which every saved setting changes.
heartbeat_stamp() {
	_hbc_stamp=
	[ -r "${AGENT_CHANGE_STAMP:-/run/agent/changed}" ] &&
		read -r _hbc_stamp <"${AGENT_CHANGE_STAMP:-/run/agent/changed}"
}

# Sets _hbc_data to the daemon's payload, unless it is over 20 s old or older
# than the last saved setting. A build begun after the client asked will do.
heartbeat_cache_fresh() {
	_hbc_data=
	_hbc_at=
	[ -s "$HEARTBEAT_RUN/heartbeat.json" ] || return 1
	{
		read -r _hbc_data
		read -r _hbc_at _hbc_begun _hbc_seen
	} <"$HEARTBEAT_RUN/heartbeat.json"
	[ -n "$_hbc_at" ] || return 1
	read -r _hbc_now _ </proc/uptime
	[ $((${_hbc_now%%.*} - _hbc_at)) -le "${HEARTBEAT_MAX_AGE:-20}" ] || return 1
	heartbeat_stamp
	[ "$_hbc_stamp" = "$_hbc_seen" ] || {
		[ -n "$_hbc_asked" ] &&
			[ "${_hbc_begun%.*}${_hbc_begun#*.}" -ge "${_hbc_asked%.*}${_hbc_asked#*.}" ]
	}
}

# Sets heartbeat_data. Asks the daemon, and wakes it when it has nothing
# fresh; aggregates here when it does not run or does not answer in 8 s.
heartbeat_fetch() {
	heartbeat_data=
	if heartbeat_daemon_alive; then
		read -r _hbc_asked _ </proc/uptime
		printf '' >"$HEARTBEAT_RUN/heartbeat.want"
		if ! heartbeat_cache_fresh && [ -p "$HEARTBEAT_RUN/heartbeat.wake" ]; then
			echo wake 1<>"$HEARTBEAT_RUN/heartbeat.wake"
			_hbc_n=0
			while ! heartbeat_cache_fresh && [ "$_hbc_n" -lt 40 ]; do
				sleep 0.2 || return 1
				_hbc_n=$((_hbc_n + 1))
			done
		fi
		if heartbeat_cache_fresh; then
			heartbeat_data=$_hbc_data
			return 0
		fi
	fi
	# shellcheck disable=SC1090
	. "$HEARTBEAT_LIB"
	heartbeat_data=$(thingino_heartbeat_payload_shared)
	[ -n "$heartbeat_data" ]
}
