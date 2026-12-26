#!/bin/sh
# Host test of the web UI heartbeat daemon (S99heartbeat) and its client side
# (heartbeat-client.sh), with a payload that counts its own runs, says when the
# lights and wg were read again ("slow") and takes $T/takes seconds.
# Usage: [SH="busybox sh"] sh scripts/tests/test-heartbeat-daemon.sh
set -u
F=$(cd "$(dirname "$0")/../.." && pwd)/package/thingino-webui/files
SH=${SH:-busybox sh}
T=$(mktemp -d)
export HEARTBEAT_MAX_AGE=4
export HEARTBEAT_RUN="$T/run" HEARTBEAT_PIDFILE="$T/pid" HEARTBEAT_INTERVAL=1
export LIB_DIR="$T" HEARTBEAT_LIB="$T/heartbeat-lib.sh" AGENT_CHANGE_STAMP="$T/changed" T
trap '$SH "$T/S99heartbeat" stop; rm -rf "$T"' EXIT
PASS=0
FAIL=0
cp "$F/S99heartbeat" "$F/heartbeat-client.sh" "$T/"
cat >"$HEARTBEAT_LIB" <<'EOF'
thingino_heartbeat_payload() {
	echo x >>"$T/built"
	[ ! -f "$T/takes" ] || sleep "$(cat "$T/takes")"
	_hb_slow_tick=$((${_hb_slow_tick:-2} + 1))
	[ "$_hb_slow_tick" -lt 3 ] || _hb_slow_tick=0
	[ "$_hb_slow_tick" -ne 0 ] || echo x >>"$T/slow"
	echo "{\"n\":$(wc -l <"$T/built")}"
}
thingino_heartbeat_payload_shared() { echo '{"local":1}'; }
EOF

daemon() { $SH "$T/S99heartbeat" "$1"; }
# shellcheck disable=SC2016  # expanded by the inner shell
fetch() { $SH -c '. "$T/heartbeat-client.sh"; heartbeat_fetch; echo "$heartbeat_data"'; }
count() { if [ -f "$T/$1" ]; then wc -l <"$T/$1"; else echo 0; fi; }
built() { count built; }
save() { echo "$1" >"$AGENT_CHANGE_STAMP"; }
check() {
	if test "$2" "$3" "$4"; then
		PASS=$((PASS + 1))
		echo "ok   $1"
	else
		FAIL=$((FAIL + 1))
		echo "FAIL $1: [ $2 $3 $4 ]"
	fi
}

check "no daemon: the client aggregates" "$(fetch)" = '{"local":1}'
daemon start
pid=$(cat "$HEARTBEAT_PIDFILE")
sleep 3
check "no client: the daemon builds nothing" "$(built)" -eq 0
check "the first client gets the daemon's payload" "$(fetch)" = '{"n":1}'
fetch >"$T/a" &
fetch >"$T/b" &
wait %1 %2 2>/dev/null || wait
check "two more clients share it" "$(cat "$T/a" "$T/b" | sort -u | wc -l)" -eq 1
sleep 1.2
n=$(built)
m=$(count slow)
save 1
fetch >"$T/a"
check "a saved setting retires the payload" "$(built)" -gt "$n"
check "and the lights are read again for the next one" "$(count slow)" -gt "$m"
t=$(date +%s)
for i in 2 3 4 5; do
	save "$i"
	fetch >"$T/a"
done
check "a client gets a payload right after each of four saves" "$(($(date +%s) - t))" -le 3
touch -d '2030-01-01 00:00' "$AGENT_CHANGE_STAMP"
t=$(date +%s)
fetch >"$T/a"
check "also when the clock was set back since the save" "$(($(date +%s) - t))" -le 1
save 6
sleep 1
fetch >/dev/null
sleep 6
n=$(built)
sleep 3
check "the daemon rests once the clients are gone" "$(built)" -eq "$n"
check "and empties its payload" "$(wc -c <"$HEARTBEAT_RUN/heartbeat.json")" -eq 0
m=$(count slow)
fetch >/dev/null
check "after a rest the lights are read again" "$(count slow)" -gt "$m"
daemon start
check "a second start keeps the running daemon" "$(cat "$HEARTBEAT_PIDFILE")" -eq "$pid"
fetch >/dev/null
kill -STOP "$pid"
sleep 5
check "a hung daemon's payload is not served" "$(fetch)" = '{"local":1}'
kill -CONT "$pid"
fetch >/dev/null
kill -9 "$pid"
sleep 0.3
check "a killed daemon's last payload is not served" "$(fetch)" = '{"local":1}'
daemon restart
check "restart brings it back" "$(fetch | cut -c1-4)" = '{"n"'
echo 0.5 >"$T/takes"
crowd() {
	t=$(date +%s)
	rm -f "$T"/crowd.*
	for i in 1 2 3 4 5 6 7 8; do
		fetch >"$T/crowd.$i" &
	done
	wait
	check "eight clients at once $1 are served by one daemon" "$(cat "$T"/crowd.* | grep -c '"n"')" -eq 8
	check "and soon" "$(($(date +%s) - t))" -le 3
}
sleep 6
crowd "after a rest"
save 7
crowd "after a save"
# At the interval of a camera, which the other checks shorten.
daemon stop
HEARTBEAT_INTERVAL=5 $SH "$T/S99heartbeat" start
fetch >/dev/null
sleep 2
save 8
fetch >"$T/a" &
sleep 0.3
save 9
t=$(date +%s)
wait
check "a setting saved during a build does not delay the payload" "$(($(date +%s) - t))" -le 2
# Saves in a row, each one moving the stamp more than once.
echo 1.5 >"$T/takes"
sleep 6
(i=10 && while [ "$i" -lt 40 ]; do save "$i" && i=$((i + 1)) && sleep 0.5; done) &
saver=$!
n=$(built)
slowest=0
for i in 1 2 3; do
	t=$(date +%s)
	fetch >"$T/a"
	t=$(($(date +%s) - t))
	[ "$t" -le "$slowest" ] || slowest=$t
	grep -q '"n"' "$T/a" || slowest=99
	sleep 2
done
check "steady saves: a client waits for one build or two" "$slowest" -le 4
check "and the daemon does not build without a pause" "$(($(built) - n))" -le 4
kill "$saver"
sleep 6
echo 2.2 >"$T/takes"
HEARTBEAT_INTERVAL=5 $SH "$T/S99heartbeat" restart
sleep 1
n=$(built)
crowd "during a slow build"
sleep 2
check "and from one build" "$(($(built) - n))" -eq 1
rm "$T/takes"
pid=$(cat "$HEARTBEAT_PIDFILE")
check "the kernel may take the daemon when memory runs out" "$(cat "/proc/$pid/oom_score_adj")" -eq 800
daemon stop
sleep 0.3
check "stop ends it" "$(kill -0 "$pid" 2>/dev/null && echo up || echo gone)" = gone
check "and removes its files" "$(find "$HEARTBEAT_RUN" -mindepth 1 | wc -l)" -eq 0
i=0
while [ "$i" -lt 15 ]; do
	daemon restart 2>/dev/null &
	daemon restart 2>/dev/null &
	wait
	i=$((i + 1))
done
sleep 2
n=0
for p in /proc/[0-9]*; do
	grep -qs "$T/S99heartbeat" "$p/cmdline" && n=$((n + 1))
done
check "restarts at the same time leave no second daemon" "$n" -le 1
daemon stop
echo "pass=$PASS fail=$FAIL"
[ "$FAIL" -eq 0 ]
