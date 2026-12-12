#!/bin/sh
# Host test of the staged streamer settings: when the heartbeat reports a
# restart pending (heartbeat-lib.sh), and what the config model reports for a
# start-only key (agent-adapter). The functions are taken from the files
# under test. File times are set with touch -d @<seconds> (GNU or BusyBox).
# Usage: sh scripts/tests/test-streamer-restart-pending.sh
set -u
WT=$(cd "$(dirname "$0")/../.." && pwd)
LIB=$WT/package/thingino-webui/files/heartbeat-lib.sh
ADAPTER=$WT/package/thingino-raptor/files/agent-adapter
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
PASS=0
FAIL=0

result() {
	if [ "$2" = "$3" ]; then
		PASS=$((PASS + 1))
		echo "ok   $1"
	else
		FAIL=$((FAIL + 1))
		echo "FAIL $1: got '$2', want '$3'"
	fi
}

{
	sed -n '/^thingino_heartbeat_rss_pid() {/,/^}/p' "$LIB"
	sed -n '/^thingino_heartbeat_streamer_restart_pending() {/,/^}/p' "$LIB"
} >"$T/hb.sh"
# shellcheck source=/dev/null  # extracted above
. "$T/hb.sh"
# Read by the extracted functions.
# shellcheck disable=SC2034
THINGINO_STREAMER_RESTART_FLAG=$T/flag
# shellcheck disable=SC2034
THINGINO_RSS_RUN_DIR=$T/rss
# shellcheck disable=SC2034
THINGINO_RSS_DAEMONS="rvd rad rsd rmd"
# shellcheck disable=SC2034
THINGINO_PROC_DIR=$T/proc
mkdir "$T/rss" "$T/proc"

pending() {
	if thingino_heartbeat_streamer_restart_pending 2>"$T/err"; then
		got=true
	else
		got=false
	fi
	[ -s "$T/err" ] && got="$got, stderr: $(cat "$T/err")"
	result "$1" "$got" "$2"
}

# A process: <pid> <name>; gone: <pid>
proc() {
	mkdir -p "$T/proc/$1"
	printf '%s\n' "$2" >"$T/proc/$1/comm"
}
gone() { rm -rf "${T:?}/proc/$1"; }
# A daemon's pid file: <name> <time> <pid>
pidfile() {
	printf '%s\n' "$3" >"$T/rss/$1.pid"
	touch -d "@$2" "$T/rss/$1.pid"
}
save() { touch -d "@$1" "$T/flag"; }
start() { # <time>: the stack starts, every daemon with a new pid
	n=$1
	for d in rvd rad rsd rmd; do
		n=$((n + 1))
		proc "$n" "$d"
		pidfile "$d" "$1" "$n"
	done
}

pending "no save" false
save 1000
pending "a save, the stack stopped (no pid files)" true
start 900
pending "a save after the stack started" true
proc 2001 rvd
pidfile rvd 1010 2001
pending "rvd restarted alone (rsd, rad, rmd still old)" true
start 1010
pending "the whole stack started again" false
save 1020
pending "a second save" true
start 1020
pending "a start in the same second as the save (counted as pending)" true
start 1030 # rvd 1031, rad 1032, rsd 1033, rmd 1034
gone 1032
pidfile rad 1000 1032
pending "a stale pid file of rad, which died" false
proc 1032 sh
pending "the stale file's pid reused by another program" false
printf '%s' 1033 >"$T/rss/rsd.pid"
touch -d "@1000" "$T/rss/rsd.pid"
pending "an old pid file without a newline, its daemon running" true
touch -d "@1030" "$T/rss/rsd.pid"
pending "a new pid file without a newline" false
proc 3000 rfs
pidfile rfs 900 3000
pending "a process outside the stack with an old pid file (rfs)" false
gone 1031
pending "rvd's pid file naming a process that is gone" true
proc 1031 rvd
rm -f "$T/rss/rvd.pid"
pending "rvd's pid file removed" true
rm -f "$T/flag"
pending "no flag" false

# The config model's value of a start-only key: the file's, else the daemon's.
{
	sed -n '/^agent_config_file_value() {/,/^}/p' "$ADAPTER"
	sed -n '/^agent_config_file_preload() {/,/^}/p' "$ADAPTER"
	sed -n '/^agent_config_staged_get() {/,/^}/p' "$ADAPTER"
} >"$T/adapter.sh"
# shellcheck disable=SC2034  # read by the extracted functions
AGENT_NL='
'

# shellcheck source=/dev/null  # extracted above
. "$T/adapter.sh"
agent_config_get() { printf 'daemon-%s-%s' "$1" "$2"; }
AGENT_CONFIG=$T/raptor.conf
cat >"$AGENT_CONFIG" <<'EOF'
[stream0]
nr_vbs = 3 # saved, not yet applied
[rtsp]
endpoint_main = "front"
[osd.logo]
enabled = false
EOF
result "a key saved in the file" "$(agent_config_staged_get stream0 nr_vbs)" 3
result "a quoted value" "$(agent_config_staged_get rtsp endpoint_main)" front
result "a key not in the file" "$(agent_config_staged_get motion cooldown_sec)" daemon-motion-cooldown_sec
result "a key of another section" "$(agent_config_staged_get stream1 nr_vbs)" daemon-stream1-nr_vbs
agent_config_file_preload
for k in "stream0 nr_vbs 3" "rtsp endpoint_main front" "motion cooldown_sec daemon-motion-cooldown_sec" \
	"stream1 nr_vbs daemon-stream1-nr_vbs" "rtsp endpoint daemon-rtsp-endpoint" \
	"osd.logo enabled daemon-osd.logo-enabled"; do
	# shellcheck disable=SC2086  # split into section, key and the expected value
	set -- $k
	result "preloaded: [$1] $2" "$(agent_config_staged_get "$1" "$2")" "$3"
done

echo "pass=$PASS fail=$FAIL"
[ "$FAIL" -eq 0 ]
