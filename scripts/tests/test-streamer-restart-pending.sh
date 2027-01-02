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
	sed -n '/^agent_config_file_preload() {/,/^}/p' "$ADAPTER"
	sed -n '/^agent_conf_staged() {/,/^}/p' "$ADAPTER"
} >"$T/adapter.sh"
# shellcheck disable=SC2034  # read by the extracted functions
AGENT_NL='
'

# shellcheck source=/dev/null  # extracted above
. "$T/adapter.sh"
agent_conf() { value=daemon-$1-$2; }
staged() {
	agent_conf_staged "$1" "$2"
	printf '%s' "$value"
}
AGENT_CONFIG=$T/raptor.conf
cat >"$AGENT_CONFIG" <<'EOF'
[stream0]
nr_vbs = 3 # saved, not yet applied
[rtsp]
endpoint_main = "front"
[osd.logo]
enabled = false
EOF
result "a key saved in the file" "$(staged stream0 nr_vbs)" 3
result "a quoted value" "$(staged rtsp endpoint_main)" front
result "a key not in the file" "$(staged motion cooldown_sec)" daemon-motion-cooldown_sec
result "a key of another section" "$(staged stream1 nr_vbs)" daemon-stream1-nr_vbs
agent_config_file_preload
for k in "stream0 nr_vbs 3" "rtsp endpoint_main front" "motion cooldown_sec daemon-motion-cooldown_sec" \
	"stream1 nr_vbs daemon-stream1-nr_vbs" "rtsp endpoint daemon-rtsp-endpoint" \
	"osd.logo enabled daemon-osd.logo-enabled"; do
	# shellcheck disable=SC2086  # split into section, key and the expected value
	set -- $k
	result "preloaded: [$1] $2" "$(staged "$1" "$2")" "$3"
done

# A start-only write of the value the next start would read anyway is
# answered as applied and leaves the flag alone, unless an earlier change is
# still waiting for a restart; a real change stages it. The file is read as
# raptor parses it, quotes and inner blanks kept.
{
	sed -n '/^agent_read() {/,/^}/p' "$ADAPTER"
	sed -n '/^agent_var() {/,/^}/p' "$ADAPTER"
	sed -n '/^agent_unload() {/,/^}/p' "$ADAPTER"
	sed -n '/^agent_config_set() {/,/^}/p' "$ADAPTER"
	sed -n '/^agent_config_raptor_value() {/,/^}/p' "$ADAPTER"
	sed -n '/^agent_config_stage() {/,/^}/p' "$ADAPTER"
	sed -n '/^agent_rss_running() {/,/^}/p' "$ADAPTER"
	sed -n '/^agent_streamer_restart_pending() {/,/^}/p' "$ADAPTER"
	sed -n '/^agent_print_setting_restart() {/,/^}/p' "$ADAPTER"
} >"$T/stage.sh"
# shellcheck source=/dev/null  # extracted above
. "$T/stage.sh"
# shellcheck disable=SC2034  # read by the extracted functions
AGENT_STREAMER_RESTART_FLAG=$T/sflag
# shellcheck disable=SC2034
AGENT_RSS_RUN_DIR=$T/srss
# shellcheck disable=SC2034
AGENT_RSS_DAEMONS="rvd rmd"
# shellcheck disable=SC2034
AGENT_PROC_DIR=$T/sproc
mkdir "$T/srss" "$T/sproc" "$T/sproc/301" "$T/sproc/302"
echo rvd >"$T/sproc/301/comm"
echo rmd >"$T/sproc/302/comm"
echo 301 >"$T/srss/rvd.pid"
echo 302 >"$T/srss/rmd.pid"
touch -d @1000 "$T/srss/rvd.pid" "$T/srss/rmd.pid"
AGENT_CONFIG=$T/stage.conf
cat >"$AGENT_CONFIG" <<'EOF2'
[stream0]
nr_vbs = 3 # saved
profile=2
[rtsp]
endpoint_main = "front"
endpoint_sub = front door
[osd]
text = a#b
[Motion]
COOLDOWN_SEC = 7
cooldown_sec = 9
EOF2
# raptor drops a line over 511 bytes (raptor-common MAX_LINE 512), so the
# 3 above stays what the next start reads.
printf '[stream0]\nnr_vbs = 4%510s\n' '' >>"$AGENT_CONFIG"
# The limit itself: 511 bytes are read, 512 are dropped (each ends in a
# non-blank byte after a comment, so neither is trimmed shorter).
printf '[stream2]\nnr_vbs = 6 #%498sx\nnr_vbs = 7 #%499sx\n' '' '' >>"$AGENT_CONFIG"
raptorctl() { [ "$1 $2" = "config set" ] && printf '%s %s=%s\n' "$3" "$4" "$5" >>"$T/sets"; }
agent_print_setting_update() { echo applied; }
agent_setting_path_label() { printf '%s' "$1"; }
agent_json_value_or() { printf '%s' "$1"; }
# One setting: <name> <want reply> <want flag> then section key value triples.
# Before it, no restart is pending, or with PENDING=1 an earlier change is
# (the flag older than nothing); "flag" means the setting touched the flag.
staged() {
	_name=$1 _want=$2 _flag=$3
	shift 3
	rm -f "$T/sflag"
	[ -z "${PENDING:-}" ] || touch -d @2000 "$T/sflag"
	# shellcheck disable=SC2034  # read by the extracted functions
	AGENT_CONFIG_WRITES=
	while [ $# -ge 3 ]; do
		agent_config_stage "$1" "$2" "$3"
		shift 3
	done
	_got=$(agent_print_setting_restart path key value | sed 's/^{.*restart_required":\["streaming"\].*/restart/')
	if [ -f "$T/sflag" ] && [ "$T/sflag" -nt "$T/srss/rmd.pid" ] && [ "$(date -r "$T/sflag" +%s)" != 2000 ]; then
		_got="$_got, flag"
	else
		_got="$_got, no flag"
	fi
	result "$_name" "$_got" "$_want, $_flag"
}
staged "the file's value again" applied "no flag" stream0 nr_vbs 3
staged "a file value without blanks" applied "no flag" stream0 profile 2
staged "quotes are part of raptor's value" restart flag rtsp endpoint_main front
staged "the quoted value as raptor reads it" applied "no flag" rtsp endpoint_main '"front"'
staged "an inner blank is part of the value" restart flag rtsp endpoint_sub frontdoor
staged "a # after no blank is not a comment" restart flag osd text a
staged "sections and keys without case, the last line wins" applied "no flag" motion cooldown_sec 9
staged "the daemon's value, no file key" applied "no flag" stream1 nr_vbs daemon-stream1-nr_vbs
staged "a line raptor drops is not read" restart flag stream0 nr_vbs 4
staged "a 511-byte line is read" applied "no flag" stream2 nr_vbs 6
staged "a 512-byte line is dropped" restart flag stream2 nr_vbs 7
staged "the same, then a change" restart flag stream0 nr_vbs 3 rtsp endpoint_main back
staged "a change, then the same" restart flag rtsp endpoint_main back stream0 nr_vbs 3
# A change is staged (flag newer than both pid files): a repeat is still staged.
PENDING=1
staged "the same while a restart is pending" restart flag stream0 nr_vbs 3
# Every daemon restarted after the flag: nothing is pending any more.
touch -d @3000 "$T/srss/rvd.pid" "$T/srss/rmd.pid"
staged "the same after the restart" applied "no flag" stream0 nr_vbs 3
# rvd down: pending, as the heartbeat says.
rm -f "$T/srss/rvd.pid"
staged "the same with rvd down" restart flag stream0 nr_vbs 3
PENDING=
result "every write still written" "$(wc -l <"$T/sets" | tr -d ' ')" 18
# The adapter's copy of the pending test follows heartbeat-lib.sh's. An
# extraction that finds nothing fails, so both coming back empty is no match.
same_as_lib() {
	_ad=$(sed -n "s/^$2=.*:-\\(.*\\)}\$/\\1/p" "$ADAPTER")
	_lib=$(sed -n "s/^$3=.*:-\\(.*\\)}\"\$/\\1/p" "$LIB")
	result "$1" "${_ad:-<no $2 in the adapter>}" "${_lib:-<no $3 in heartbeat-lib.sh>}"
}
same_as_lib "the same daemons as heartbeat-lib.sh" AGENT_RSS_DAEMONS THINGINO_RSS_DAEMONS
same_as_lib "the same run directory as heartbeat-lib.sh" AGENT_RSS_RUN_DIR THINGINO_RSS_RUN_DIR
same_as_lib "the same flag as heartbeat-lib.sh" AGENT_STREAMER_RESTART_FLAG THINGINO_STREAMER_RESTART_FLAG

echo "pass=$PASS fail=$FAIL"
[ "$FAIL" -eq 0 ]
