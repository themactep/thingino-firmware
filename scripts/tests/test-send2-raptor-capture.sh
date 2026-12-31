#!/bin/sh
# Host test of the raptor send2 clip capture (send2common): which recorder
# settings a capture runs with, what it leaves behind, and that it never
# writes raptor.conf, so a camera that dies during one boots with its own
# settings. raptorctl, rmr and the process tools are stand-ins; the fixed paths
# of the file under test are moved below a work directory.
# Usage: sh scripts/tests/test-send2-raptor-capture.sh [send2common]
set -u
WT=$(cd "$(dirname "$0")/../.." && pwd)
SRC=${1:-$WT/package/thingino-raptor/files/send2common}
T=$(mktemp -d)
export TMPDIR="$T"
STAND_INS=$T/bin:$PATH
trap 'rm -rf "$T"' EXIT
export T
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

sed -e "s|/usr/bin/rmr|$T/bin/rmr|g" -e "s|/etc/raptor.conf|$T/raptor.conf|g" \
	-e "s|/run/|$T/run/|g" -e "s|/proc/|$T/proc/|g" \
	-e "s|/tmp/raptor|$T/tmp/raptor|g" "$SRC" >"$T/send2common"
mkdir "$T/bin"

# ---- stand-ins. rmr is $T/rmr while it runs: "<pid> <config file>"
cat >"$T/bin/lib" <<'X'
# the value of [$2] $3 in config file $1; the last one counts
ini() {
	awk -v s="[$2]" -v k="$3" '/^\[/ { on = $0 == s; next }
		on && $1 == k && $2 == "=" { v = $3 } END { print v }' "$1"
}
up() { [ -f "$T/rmr" ]; }
conf() { cut -d' ' -f2 "$T/rmr"; }
# rmr exits when neither recording nor timelapse is on
rmr_start() {
	[ ! -f "$T/exiting" ] || echo "$1" >>"$T/overlap"
	[ ! -f "$T/broken" ] || [ "$1" = "$T/raptor.conf" ] || return 0
	case "$(ini "$1" recording enabled) $(ini "$1" timelapse enabled)" in *true* | *yes*) ;; *) return 0 ;; esac
	n=$(($(cat "$T/pids") + 1))
	echo "$n" >"$T/pids"
	mkdir -p "$T/proc/$n"
	printf 'rmr\0-c\0%s\0' "$1" >"$T/proc/$n/cmdline"
	echo 0 >"$T/proc/$n/oom_score_adj"
	# the parent it left behind, not reaped yet
	mkdir -p "$T/proc/9$n"
	: >"$T/proc/9$n/cmdline"
	echo "$n $1" >"$T/rmr"
	[ "$1" = "$T/raptor.conf" ] || : >"$1.lock"
}
rmr_stop() {
	up || return 1
	# it takes a while to exit
	cut -d' ' -f1 "$T/rmr" >"$T/exiting"
	rm "$T/rmr"
	# S31raptor's watcher, once, in the gap
	if [ -f "$T/watcher" ]; then
		rm -rf "${T:?}/proc/$(cat "$T/exiting")" "$T/watcher" "$T/exiting"
		rmr_start "$T/raptor.conf"
	fi
	return 0
}
X
cat >"$T/bin/pidof" <<'X'
#!/bin/sh
. "$T/bin/lib"
case "$1" in
	rmr)
		if up; then
			read -r p _ <"$T/rmr"
			echo "9$p $p"
		elif [ -f "$T/exiting" ]; then
			cat "$T/exiting"
		fi
		;;
	rvd) [ -f "$T/rvd" ] && echo 1 ;;
esac
X
cat >"$T/bin/start-stop-daemon" <<'X'
#!/bin/sh
. "$T/bin/lib"
up && exit 1
(: >&8) 2>/dev/null || (: >&9) 2>/dev/null && echo "$*" >>"$T/lock.held"
for c; do :; done
rmr_start "$c"
X
cat >"$T/bin/raptorctl" <<'X'
#!/bin/sh
. "$T/bin/lib"
set_key() { # <section> <key> <value>, as "config set": into raptor.conf
	echo "$*" >>"$T/writes"
	awk -v s="[$1]" -v k="$2" -v v="$3" '/^\[/ { on = $0 == s }
		on && $1 == k { $0 = k " = " v } { print }' "$T/raptor.conf" >"$T/conf.new"
	mv "$T/conf.new" "$T/raptor.conf"
}
case "$1 $2" in
	"config get")
		f=$T/raptor.conf
		up && f=$(conf)
		ini "$f" "$3" "$4"
		;;
	"config set") set_key "$3" "$4" "$5" ;;
	"rmr status")
		up || exit 1
		on=false
		[ "$(ini "$(conf)" recording enabled)" = true ] && on=true
		echo "{\"recording\":false,\"clip\":false,\"enabled\":$on}"
		;;
	"rmr stop") rmr_stop ;;
	"rmr restart")
		up || exit 1 # the same process again, by exec
		;;
	"test-motion "*)
		up || exit 1
		c=$(conf)
		m=$(ini "$c" recording mode)
		d=$(ini "$c" recording storage_path)
		echo "$m $(ini "$c" recording enabled) $(ini "$c" timelapse enabled)" >"$T/during"
		cp "$T/raptor.conf" "$T/conf.during"
		flock -n "$T/run/send2-raptor-clip.lock" true && echo "$m" >>"$T/unlocked"
		[ "$(ini "$c" recording enabled)" = true ] || exit 1
		[ -f "$T/hook" ] && . "$T/hook"
		case "$m" in motion | both) ;; *) exit 0 ;; esac
		mkdir -p "$d/clips/day"
		printf cl >"$d/clips/day/new.mp4"
		echo "$d/clips/day/new.mp4" >"$T/grow"
		;;
esac
X
printf '#!/bin/sh\n' >"$T/bin/rmr"
cat >"$T/bin/sleep" <<'X'
#!/bin/sh
# no waiting, but time passes: rmr finishes the clip, a stopped rmr exits
if [ -f "$T/grow" ]; then
	f=$(cat "$T/grow")
	[ "$(cat "$f")" = cli ] && rm "$T/grow" && echo p >>"$f"
	[ "$(cat "$f")" = cl ] && printf i >>"$f"
fi
if [ -f "$T/slow" ]; then # so many sleeps until a stopped rmr is gone
	n=$(($(cat "$T/slow") - 1))
	echo "$n" >"$T/slow"
	[ "$n" -gt 0 ] || rm "$T/slow"
	exit 0
fi
[ -f "$T/exiting" ] && rm -rf "${T:?}/proc/$(cat "$T/exiting")" "$T/exiting"
exit 0
X
chmod +x "$T/bin/"*

# ---- a camera: <recording enabled> <mode> <timelapse enabled> <card: yes|no>
camera() {
	rm -rf "$T/run" "$T/proc" "$T/tmp" "$T/card" "$T/rmr" "$T/writes" "$T/during" \
		"$T/hook" "$T/watcher" "$T/broken" "$T/clip" "$T/lock.held" "$T/exiting" "$T/overlap" "$T/slow" "$T/unlocked" "$T/grow"
	mkdir "$T/run" "$T/proc" "$T/tmp"
	[ "$4" = yes ] && mkdir "$T/card"
	echo 100 >"$T/pids"
	: >"$T/rvd"
	printf '[recording]\nenabled = %s\nmode = %s\nstorage_path = %s\n\n[timelapse]\nenabled = %s\n' \
		"$1" "$2" "$T/card" "$3" >"$T/raptor.conf"
	cp "$T/raptor.conf" "$T/conf.before"
	# shellcheck source=/dev/null
	(. "$T/bin/lib" && rmr_start "$T/raptor.conf")
	[ -f "$T/rmr" ] && echo -500 >"$T/proc/101/oom_score_adj"
}
# the recorder now: off, or whether it runs on the camera's own config
rmr_now() {
	[ -f "$T/rmr" ] || {
		echo off
		return
	}
	read -r p c <"$T/rmr"
	[ "$c" = "$T/raptor.conf" ] && c=own || c=other
	echo "$c, oom $(cat "$T/proc/$p/oom_score_adj")"
}
same() { cmp -s "$T/conf.before" "$1" && echo same || echo changed; }
left() { (cd "$T" && find run tmp/raptor card -type f ! -name "send2-raptor-clip.lock" 2>/dev/null | sort | tr '\n' ' '); }
capture() {
	(
		PATH=$STAND_INS
		# shellcheck source=/dev/null
		. "$T/send2common"
		(thingino_send2_raptor_capture_locked "$T/clip" 1)
	) >/dev/null 2>&1 9>"$T/lock"
	echo $?
}
# <name> <rc> <during> <after: rmr> <files left>
check() {
	result "$1: exit status" "$(capture)" "$2"
	[ "$2" = 0 ] && result "$1: the clip" "$(cat "$T/clip" 2>/dev/null)" clip
	result "$1: mode, recording and timelapse during it" "$(cat "$T/during" 2>/dev/null)" "$3"
	result "$1: raptor.conf during it" "$(same "$T/conf.during")" same
	result "$1: raptor.conf after it" "$(same "$T/raptor.conf")" same
	result "$1: raptor.conf writes" "$(wc -l 2>/dev/null <"$T/writes" || echo 0)" 0
	result "$1: rmr after it" "$(rmr_now)" "$4"
	result "$1: files left" "$(left)" "$5"
	result "$1: no rmr keeps a caller's lock" "$(cat "$T/lock.held" 2>/dev/null)" ""
	result "$1: the clip lock is held" "$(cat "$T/unlocked" 2>/dev/null)" ""
	result "$1: no rmr starts before the last one is gone" "$(cat "$T/overlap" 2>/dev/null)" ""
}

camera false continuous false no
check "recording off, no card" 0 "motion true false" off ""
camera false continuous false yes
check "recording off, card" 0 "motion true false" off "card/clips/day/new.mp4 "
camera true continuous false yes
check "continuous" 0 "both true false" "own, oom -500" ""
camera true continuous false no
check "continuous, no card" 0 "motion true false" "own, oom -500" ""
camera false continuous true yes
check "timelapse only" 0 "motion true true" "own, oom -500" "card/clips/day/new.mp4 "
camera true motion false yes
check "motion mode" 0 "motion true false" "own, oom -500" "card/clips/day/new.mp4 "
result "motion mode: rmr was not restarted" "$(cat "$T/pids")" 101
camera true motion false yes
rm "$T/rmr"
check "recording on, rmr not running" 0 "motion true false" "own, oom 0" "card/clips/day/new.mp4 "

camera true continuous false yes
printf 'rmr\0' >"$T/proc/101/cmdline" # "raptorctl rmr start" passes no config
check "continuous, rmr started by raptorctl" 0 "both true false" "own, oom -500" ""

camera true continuous false yes
: >"$T/watcher"
check "the watcher restarts rmr in between" 0 "both true false" "own, oom -500" ""

camera true continuous false yes
echo 100 >"$T/slow"
check "rmr takes 20 s to exit" 0 "both true false" "own, oom -500" ""

camera true continuous false yes
echo 200 >"$T/slow"
rm -f "$T/conf.during"
result "rmr takes 40 s to exit: exit status" "$(capture)" 1
result "rmr takes 40 s to exit: rmr after it" "$(rmr_now)" "own, oom -500"

camera yes continuous false yes
rm "$T/rmr"
check "recording = yes, rmr not running" 0 "both true false" "own, oom 0" ""

camera true continuous false yes
: >"$T/broken"
rm -f "$T/conf.during"
result "rmr does not start for the capture: exit status" "$(capture)" 1
result "rmr does not start for the capture: rmr after it" "$(rmr_now)" "own, oom -500"
result "rmr does not start for the capture: files left" "$(left)" ""

camera false continuous false no
# shellcheck disable=SC2016 # expanded in the stand-in
echo 'kill -KILL $PPID; exit 1' >"$T/hook"
capture >/dev/null
result "the camera dies during a capture: raptor.conf" "$(same "$T/raptor.conf")" same
rm "$T/hook"
check "or only the script, the next capture" 0 "motion true false" off ""
camera true continuous false yes
# shellcheck disable=SC2016 # expanded in the stand-in
echo 'kill -KILL $PPID; exit 1' >"$T/hook"
capture >/dev/null
rm "$T/hook"
check "the same with continuous recording" 0 "both true false" "own, oom -500" ""

# what a capture that wrote raptor.conf left there
camera true motion false no
mkdir -p "$T/tmp/raptor/capture.OLD"
sed -i "s|= $T/card|= $T/tmp/raptor/capture.OLD|" "$T/raptor.conf"
cp "$T/raptor.conf" "$T/conf.before"
check "a leftover path in raptor.conf" 0 "motion true false" "own, oom -500" ""

camera true continuous false yes
# shellcheck disable=SC2016 # expanded in the stand-in
echo 'kill -TERM $PPID; exit 1' >"$T/hook"
result "stopped by a signal: exit status" "$(capture)" 1
result "stopped by a signal: raptor.conf" "$(same "$T/raptor.conf")" same
result "stopped by a signal: rmr after it" "$(rmr_now)" "own, oom -500"
result "stopped by a signal: files left" "$(left)" ""

camera true continuous false yes
# shellcheck disable=SC2016 # expanded in the stand-in
echo 'rm "$T/rvd"; rmr_stop; exit 1' >"$T/hook"
capture >/dev/null
result "the streamer is stopped during a capture: rmr stays off" "$(rmr_now)" off

camera true continuous false yes
# shellcheck disable=SC2016 # expanded in the stand-in
echo 'rmr_stop; rmr_start "$T/raptor.conf"; cut -d" " -f1 "$T/rmr" >"$T/new"; exit 1' >"$T/hook"
capture >/dev/null
result "the streamer is restarted during a capture: its rmr is left alone" \
	"$(cut -d' ' -f1 "$T/rmr")" "$(cat "$T/new")"

camera false continuous false yes
echo 'set_key recording enabled true; set_key recording mode both' >"$T/hook"
capture >/dev/null
result "recording switched on during a capture: rmr after it" "$(rmr_now)" "own, oom 0"
result "recording switched on during a capture: the settings" \
	"$(sed -n '2,3p' "$T/raptor.conf" | tr '\n' ' ')" "enabled = true mode = both "

camera true continuous false yes
echo 'set_key recording enabled false' >"$T/hook"
capture >/dev/null
result "recording switched off during a capture: rmr after it" "$(rmr_now)" off

echo "$PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
