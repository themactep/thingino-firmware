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
	-e "s|/tmp/raptor|$T/tmp/raptor|g" -e "s|\^/mnt/|^$T/sd/|" \
	-e "s|/mnt/mmcblk0p1|$T/sd/default|g" "$SRC" >"$T/send2common"
sed -e "s|/usr/share/send2common|$T/send2common|" -e "s|/run/|$T/run/|g" -e "s|/usr/share/prudynt-helpers|/dev/null|" \
	"$(dirname "$SRC")/raptor-motion" >"$T/raptor-motion"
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
		m=$(ini "$(conf)" recording mode)
		[ "$(ini "$(conf)" recording enabled)" = true ] && on=true
		r=false
		c=false
		[ ! -f "$T/open" ] || case "$m" in motion) r=true ;; both) c=true ;; esac
		echo "{\"recording\":$r,\"clip\":$c,\"enabled\":$on,\"mode\":\"$m\"}"
		;;
	"rmr stop") rmr_stop ;;
	"rvd request-idr") echo idr >>"$T/idr" ;;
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
		echo try >>"$T/tried"
		flock -n "$T/run/send2-raptor-clip.lock" true && echo "$m" >>"$T/unlocked"
		echo "$(ini "$c" recording prebuffer_sec) $(ini "$c" recording write_buffer_kb)" >"$T/buffers"
		ini "$c" recording streams >"$T/streams"
		[ "$(ini "$c" recording enabled)" = true ] || exit 1
		[ -f "$T/hook" ] && . "$T/hook"
		case "$m" in motion | both) ;; *) exit 0 ;; esac
		mkdir -p "$d/clips/day"
		if [ -f "$T/open" ]; then # rmd's clip: "stop" closes it
			echo ip >>"$(cat "$T/open")"
			rm "$T/open"
			exit 0
		fi
		printf cl >"$d/clips/day/new.mp4"
		echo "$d/clips/day/new.mp4" >"$T/grow"
		# a further stream, tagged
		[ -z "$(ini "$c" recording streams | grep ,)" ] || echo sub >"$d/clips/day/new_sub.mp4"
		;;
esac
X
printf '#!/bin/sh\n' >"$T/bin/rmr"
cat >"$T/bin/sleep" <<'X'
#!/bin/sh
# no waiting, but time passes: rmr finishes the clip, a stopped rmr exits
[ "$1" != 0.2 ] || [ -f "$T/exiting" ] || exit 0
echo "$1" >>"$T/slept"
if [ -f "$T/grow" ]; then
	f=$(cat "$T/grow")
	[ "$(cat "$f")" = cli ] && rm "$T/grow" && echo p >>"$f"
	[ "$(cat "$f")" = cl ] && printf i >>"$f"
fi
[ -f "$T/meminfo.later" ] && mv "$T/meminfo.later" "$T/proc/meminfo"
if [ -f "$T/slow" ]; then # so many sleeps until a stopped rmr is gone
	n=$(($(cat "$T/slow") - 1))
	echo "$n" >"$T/slow"
	[ "$n" -gt 0 ] || rm "$T/slow"
	exit 0
fi
[ -f "$T/exiting" ] && rm -rf "${T:?}/proc/$(cat "$T/exiting")" "$T/exiting"
exit 0
X
cat >"$T/bin/mktemp" <<'X'
#!/bin/sh
# a card that is mounted read-only: "[ -w ]" is still true for root
[ -f "$T/read-only" ] && case "$*" in *"$T/card/"*) exit 1 ;; esac
exec /usr/bin/env PATH="${PATH#*:}" mktemp "$@"
X
cat >"$T/bin/ln" <<'X'
#!/bin/sh
# no hard link from a card to /tmp
case "$1 $2" in "-f $T/card/"* | "-f $T/sd/"*) exit 1 ;; esac
exec /usr/bin/env PATH="${PATH#*:}" ln "$@"
X
cat >"$T/bin/stat" <<'X'
#!/bin/sh
# device numbers: the rootfs is 1, a mounted card below $T/sd is 2
[ "$2" = %d ] || exec /usr/bin/env PATH="${PATH#*:}" stat "$@"
case "$3" in "/$T/sd" | "/$T/sd/"*) echo 2 ;; "/$T/tmp" | "/$T/tmp/"*) echo 3 ;; *) echo 1 ;; esac
X
cat >"$T/bin/df" <<'X'
#!/bin/sh
# <1k blocks> of the partition mounted at $T/sd/<n>
echo "Filesystem 1024-blocks Used Available Capacity Mounted on"
shift
for d; do echo "/dev/mmcblk0p${d##*/} $(cat "$d/size") 0 0 0% $d"; done
X
cat >"$T/bin/jct" <<'X'
#!/bin/sh
# two services, both with a video
case "$3" in motion.send2webhook | motion.send2ntfy | *.send_video) echo true ;; esac
X
cat >"$T/bin/send2webhook" <<'X'
#!/bin/sh
. "$T/send2common"
v=$(copy_video) || echo none >>"$T/novideo"
echo "$(cat "$v" 2>/dev/null)." >>"$T/sent"
X
cp "$T/bin/send2webhook" "$T/bin/send2ntfy"
chmod +x "$T/bin/"*

# ---- a camera: <recording enabled> <mode> <timelapse enabled> <card: yes|no>
camera() {
	rm -rf "$T/run" "$T/proc" "$T/tmp" "$T/card" "$T/sd" "$T/rmr" "$T/writes" "$T/during" \
		"$T/hook" "$T/watcher" "$T/broken" "$T/clip" "$T/got" "$T/type" "$T/lock.held" "$T/exiting" "$T/overlap" "$T/slow" "$T/open" "$T/idr" "$T/slept" "$T/novideo" "$T/read-only" "$T/unlocked" "$T/grow"
	mkdir "$T/run" "$T/proc" "$T/tmp"
	: >"$T/proc/mounts"
	rm -f "$T/sent" "$T/tried"
	ram 2000 20000 1000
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
# <MemFree> <Cached> <Shmem>, in kB
ram() { printf 'MemTotal: 65536 kB\nMemFree: %s kB\nCached: %s kB\nSwapCached: 9999 kB\nShmem: %s kB\n' "$@" >"$T/proc/meminfo"; }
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
left() { (cd "$T" && find run tmp/raptor card sd -type f ! -name "send2-raptor-clip.lock" 2>/dev/null | sort | tr '\n' ' '); }
capture() {
	(
		PATH=$STAND_INS
		# shellcheck source=/dev/null
		. "$T/send2common"
		thingino_send2_raptor_capture_locked "$T/clip" "${1:-1}"
		rc=$?
		# what a send2 service reads, before it cleans up
		cat "$T/clip" >"$T/got"
		if [ -L "$T/clip" ]; then echo symlink; else echo "$(stat -c %h "$T/clip") name"; fi >"$T/type"
		exit "$rc"
	) >/dev/null 2>&1 9>"$T/lock"
	echo $?
}
# <name> <rc> <during> <after: rmr> <files left>
check() {
	result "$1: exit status" "$(capture)" "$2"
	[ "$2" = 0 ] && result "$1: the clip" "$(cat "$T/got" 2>/dev/null)" clip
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
check "recording off, card" 0 "motion true false" off ""
camera true continuous false yes
check "continuous" 0 "both true false" "own, oom -500" ""
camera true continuous false no
check "continuous, no card" 0 "motion true false" "own, oom -500" ""
camera false continuous true yes
check "timelapse only" 0 "motion true true" "own, oom -500" ""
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

# ---- memory: /tmp is RAM, and so is what rmr buffers
camera false continuous false yes
capture >/dev/null
result "a clip on the card is not copied into RAM" "$(cat "$T/type")" symlink
result "small buffers in an rmr that runs for the clip" "$(cat "$T/buffers")" "0 256"
# asked for in the background
keyframes() {
	i=0
	while [ ! -f "$T/idr" ] && [ $i -lt "$1" ]; do
		sleep 0.1
		i=$((i + 1))
	done
	cat "$T/idr" 2>/dev/null
}
result "a new rmr: a keyframe for the clip" "$(keyframes 50)" idr
camera true motion false yes
capture >/dev/null
result "the user's own rmr begins with one: none asked for" "$(keyframes 3)" ""
camera true continuous false yes
capture >/dev/null
result "nor is one that is dropped once sent" "$(cat "$T/type"), left: $(left)" "symlink, left: "
result "continuous recording keeps its write buffer" "$(cat "$T/buffers")" "0 "
camera false continuous false no
capture >/dev/null
result "a clip in RAM is there once" "$(cat "$T/type")" "1 name"

streams() { sed -i "s/^mode = .*/&\nstreams = $1/" "$T/raptor.conf"; }
for card in yes no; do
	camera false continuous false $card
	streams main,sub
	capture >/dev/null
	result "two streams recorded, card: $card" "$(cat "$T/streams")" main
	camera false continuous false $card
	streams sub:x
	capture >/dev/null
	result "only the sub stream recorded, card: $card" "$(cat "$T/streams")" sub
done
camera true continuous false yes
streams main,sub
capture >/dev/null
result "continuous, two streams: sent, left" "$(cat "$T/got"), $(left)" "clip, "
camera true motion false yes
streams main,sub
capture >/dev/null
result "motion mode, two streams: sent, left" "$(cat "$T/got"), $(left)" \
	"clip, card/clips/day/new.mp4 card/clips/day/new_sub.mp4 "

camera false continuous false yes
: >"$T/read-only"
check "a card that is read-only" 0 "motion true false" off ""
result "a card that is read-only: the clip is in RAM" "$(cat "$T/type")" "1 name"

for card in yes no; do
	camera false continuous false $card
	# shellcheck disable=SC2016 # expanded in the stand-in
	echo 'mkdir -p "$d/clips/day"; : >"$d/clips/day/new.mp4"; exit 0' >"$T/hook"
	result "an empty clip, card: $card: exit status" "$(capture)" 1
	result "an empty clip, card: $card: left" "$(left)$(ls "$T/tmp/raptor" 2>/dev/null)" ""
done
camera true motion false yes
mkdir -p "$T/card/clips/day"
echo old >"$T/card/clips/day/old.mp4"
echo 'exit 0' >"$T/hook"
result "motion mode, only an older clip: exit status" "$(capture)" 1

camera false continuous false no
sed -i "s|= $T/card|= $T/sd/raptor|" "$T/raptor.conf"
cp "$T/raptor.conf" "$T/conf.before"
mkdir "$T/sd"
check "a mounted card without rmr's folder" 0 "motion true false" off ""
result "a mounted card without rmr's folder: made" "$(ls "$T/sd")" raptor

# storage_path unset: the largest partition, and none below 512 MB
partitions() {
	camera false continuous false no
	sed -i '/^storage_path/d' "$T/raptor.conf"
	n=0
	for size; do
		n=$((n + 1))
		mkdir -p "$T/sd/$n"
		echo "$size" >"$T/sd/$n/size"
		echo "/dev/mmcblk0p$n $T/sd/$n vfat rw 0 0" >>"$T/proc/mounts"
	done
	echo "$(capture) $(cat "$T/type") $(cd "$T/sd" 2>/dev/null && ls -d ./*/raptor 2>/dev/null)"
}
result "no storage_path, three partitions" "$(partitions 65536 600000 30000000)" "0 symlink ./3/raptor"
result "no storage_path, only a small partition" "$(partitions 65536)" "0 1 name "
result "no storage_path, no card" "$(partitions)" "0 1 name "
camera false continuous false no
sed -i '/^storage_path/d' "$T/raptor.conf"
mkdir -p "$T/sd/default"
capture >/dev/null
result "no storage_path, something else mounted for the card" "$(cat "$T/type") $(ls "$T/sd/default")" "symlink raptor"

# 3 Mbit/s when the bitrate is unset: 10 s are 3660 kB
refused() {
	rm -f "$T/during"
	result "$1: exit status" "$(capture 10)" 1
	result "$1: rmr was not touched" "$(cat "$T/during" 2>/dev/null), $(rmr_now)" ", $2"
	result "$1: files left" "$(left)" ""
}
camera false continuous false no
ram 1500 8200 3500
refused "no card, a clip that does not fit in RAM" off
camera true continuous false no
ram 1500 8200 3500
refused "no card, continuous, a clip that does not fit in RAM" "own, oom -500"
camera false continuous false no
ram 1500 8200 1000
printf '[stream0]\nbitrate = 1000000\n' >>"$T/raptor.conf"
cp "$T/raptor.conf" "$T/conf.before"
check "no card, a smaller clip that fits" 0 "motion true false" off ""
camera false continuous false yes
ram 1500 8200 3500
check "a card, the same RAM" 0 "motion true false" off ""
# after a killed capture, whose rmr was recording too
camera true continuous false yes
# shellcheck disable=SC2016 # expanded in the stand-in
echo 'kill -KILL $PPID; exit 1' >"$T/hook"
capture >/dev/null
rm "$T/hook"
ram 1100 6700 3700
refused "a killed capture, then hardly any RAM left" "own, oom -500"
# <card> <the least RAM> <stream>: the clip's size at rvd's default bitrates
for limit in "yes 5200 main" "no 8862 main" "no 6420 sub"; do
	# shellcheck disable=SC2086 # three arguments
	set -- $limit
	for less in 1 0; do
		camera false continuous false "$1"
		streams "$3"
		ram 0 $(($2 - less)) 0
		result "card: $1, $3 stream, $(($2 - less)) kB of RAM: exit status" "$(capture 10)" $less
	done
done
camera false continuous false no
sed -i "s/^mode = .*/&\nstream = 1/" "$T/raptor.conf"
ram 0 6420 0
result "the older key, stream = 1: its size" "$(capture 10)" 0
camera false continuous false no
result "a clip length of 08s" "$(capture 08s)" 0
camera true continuous false yes
ram 1100 6700 3700
refused "continuous on a card, hardly any RAM left" "own, oom -500"
camera false continuous false yes
ram 1100 6700 3700
cp "$T/proc/meminfo" "$T/meminfo.now"
ram 1500 8200 3500
mv "$T/proc/meminfo" "$T/meminfo.later"
mv "$T/meminfo.now" "$T/proc/meminfo"
result "a card, enough RAM a second later" "$(capture 10)" 0
camera true motion false yes
ram 1100 6700 3700
refused "motion mode on a card, hardly any RAM left" "own, oom -500"

camera true motion false no
mkdir -p "$T/tmp/raptor/capture.OLD"
sed -i "s|= $T/card|= $T/tmp/raptor/capture.OLD|" "$T/raptor.conf"
ram 1500 8200 3500
result "a leftover path in raptor.conf, little RAM: exit status" "$(capture 10)" 1
camera true continuous false no
mkdir -p "$T/tmp/raptor/capture.OLD"
sed -i "s|= $T/card|= $T/tmp/raptor/capture.OLD|" "$T/raptor.conf"
cp "$T/raptor.conf" "$T/conf.before"
check "a leftover path, continuous" 0 "motion true false" "own, oom -500" ""
camera true motion false no
sed -i "s|= $T/card|= $T/tmp/raptor/capture.OLD|" "$T/raptor.conf"
cp "$T/raptor.conf" "$T/conf.before"
mkdir -p "$T/sd/1"
echo 30000000 >"$T/sd/1/size"
echo "/dev/mmcblk0p1 $T/sd/1 vfat rw 0 0" >"$T/proc/mounts"
check "a leftover path, a card" 0 "motion true false" "own, oom -500" "sd/1/size "

# ---- raptor-motion: one capture for all services
motion() {
	env PATH="$STAND_INS" "$@" THINGINO_JSON="$T/raptor.conf" MOTION_ALARM="$T/run/alarm" \
		sh "$T/raptor-motion" start 2>&1 | cat >/dev/null
	rm -f "$T/run/alarm" "$T/run/raptor-motion.lock"
}
for state in "false continuous yes" "true continuous yes" "false continuous no"; do
	# shellcheck disable=SC2086 # three arguments
	set -- $state
	camera "$1" "$2" false "$3"
	motion
	result "raptor-motion ($state): sent" "$(tr '\n' ' ' <"$T/sent")" "clip. clip. "
	result "raptor-motion ($state): services without a video" "$(cat "$T/novideo" 2>/dev/null)" ""
	result "raptor-motion ($state): captures" "$(wc -l <"$T/tried")" 1
	result "raptor-motion ($state): under the clip lock" "$(cat "$T/unlocked" 2>/dev/null)" ""
	result "raptor-motion ($state): files left" "$(left)" ""
done
# rmd has a clip open since the motion began: that one is sent, by one capture
for mode in motion both; do
	camera true $mode false yes
	mkdir -p "$T/card/clips/day"
	printf cl >"$T/card/clips/day/rmd.mp4"
	echo "$T/card/clips/day/rmd.mp4" >"$T/open"
	motion
	result "raptor-motion ($mode, a clip is open): sent" "$(tr '\n' ' ' <"$T/sent")" "clip. clip. "
	result "raptor-motion ($mode, a clip is open): captures" "$(wc -l <"$T/tried")" 1
	result "raptor-motion ($mode, a clip is open): no wait before the capture" "$(grep -cx 10 "$T/slept")" 0
	result "raptor-motion ($mode, a clip is open): files left" "$(left)" "card/clips/day/rmd.mp4 "
done
camera false continuous false yes
motion SEND2_SKIP_VIDEO=true
result "raptor-motion, told from outside to skip the video: sent" "$(tr '\n' ' ' <"$T/sent")" "clip. clip. "
camera false continuous false yes
echo 'exit 1' >"$T/hook"
motion
result "raptor-motion, no clip: sent" "$(tr '\n' ' ' <"$T/sent")" ". . "
result "raptor-motion, no clip: services without a video" "$(tr '\n' ' ' <"$T/novideo")" "none none "
result "raptor-motion, no clip: tried once" "$(wc -l <"$T/tried")" 1

echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
