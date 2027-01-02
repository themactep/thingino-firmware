#!/bin/sh
# Host test of wired_chime_ctl and json-wired-chime.cgi (Wyze Video Doorbell
# v2 wired chime). sysfs gpio is a directory of plain files; usleep records
# the pin levels it sees and advances a fake /proc/uptime, so the trace is
# the pin sequence with the time spent at each step. jct, logger and flock
# are stand-ins.
# Usage: sh scripts/tests/test-wired-chime.sh
set -u
WT=$(cd "$(dirname "$0")/../.." && pwd)
FILES=$WT/package/wyze-accessory/files
CTL=$FILES/wired_chime_ctl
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
		printf "FAIL %s:\n  got:  %s\n  want: %s\n" "$1" "$2" "$3"
	fi
}

mkdir "$T/bin"
# jct get: a key's value, or an object printed like jct does, one
# "  \"key\": value," line per member (later lines win, as with jct set).
cat >"$T/jct-get.awk" <<'EOF'
$1 == k { v = $2; f = 1 }
index($1, k ".") == 1 && index(substr($1, length(k) + 2), ".") == 0 {
	m = substr($1, length(k) + 2)
	if (!(m in val)) order[++n] = m
	val[m] = $2
}
END {
	if (f) { print v; exit 0 }
	if (!n) exit 1
	print "{"
	for (i = 1; i <= n; i++) {
		x = val[order[i]]
		if (x !~ /^([0-9]+|true|false)$/) x = "\"" x "\""
		printf "  \"%s\": %s%s\n", order[i], x, (i < n ? "," : "")
	}
	print "}"
}
EOF
cat >"$T/bin/jct" <<'EOF'
#!/bin/sh
# jct FILE get|set KEY [VALUE], kept as "KEY<TAB>VALUE" lines in $JCT_STORE
echo "$2 $3" >>"$JCT_CALLS"
case "$2" in
	get) awk -F '\t' -f "$JCT_GET" -v k="$3" "$JCT_STORE" ;;
	set) printf '%s\t%s\n' "$3" "$4" >>"$JCT_STORE" ;;
esac
EOF
# usleep: log "<ms> 59=v 52=v 53=v", advance the clock, and send SIGTERM to
# the caller when the hold of $INTERRUPT_MS starts.
cat >"$T/bin/usleep" <<'EOF'
#!/bin/sh
ms=$(($1 / 1000))
lv() { cat "$GPIO_DIR/gpio$1/value"; }
echo "$ms 59=$(lv 59) 52=$(lv 52) 53=$(lv 53)" >>"$TRACE"
read -r up _ <"$UPTIME_FILE"
cs=$((${up%.*} * 100 + ${up#*.}))
cs=$((cs + ms / 10))
printf '%d.%02d 0.00\n' $((cs / 100)) $((cs % 100)) >"$UPTIME_FILE"
if [ "$ms" = "${INTERRUPT_MS:-}" ] && [ "$(lv 53)" = 1 ]; then
	kill -TERM "$PPID"
fi
EOF
cat >"$T/bin/logger" <<'EOF'
#!/bin/sh
shift 2
echo "$*" >>"$LOG"
EOF
cat >"$T/bin/flock" <<'EOF'
#!/bin/sh
[ "${FLOCK_BUSY:-0}" = 1 ] && exit 1
exit 0
EOF
chmod +x "$T/bin/"*
PATH="$T/bin:$PATH"
export JCT_STORE="$T/store" GPIO_DIR="$T/gpio" RUN_DIR="$T/run" UPTIME_FILE="$T/uptime"
export TRACE="$T/trace" LOG="$T/log" CONFIG_FILE="$T/thingino.json" JCT_GET="$T/jct-get.awk" JCT_CALLS="$T/jct-calls"

# reset [key value ...]: the VDB2 pins, enabled with defaults, plus overrides
reset() {
	rm -rf "$GPIO_DIR" "$RUN_DIR"
	for p in 51 52 53 59; do
		mkdir -p "$GPIO_DIR/gpio$p"
		echo 0 >"$GPIO_DIR/gpio$p/value"
		echo in >"$GPIO_DIR/gpio$p/direction"
	done
	echo 1 >"$GPIO_DIR/gpio51/value"
	: >"$GPIO_DIR/export"
	: >"$TRACE"
	: >"$LOG"
	: >"$JCT_CALLS"
	echo "100.00 0.00" >"$UPTIME_FILE"
	printf 'gpio.wired_chime_power\t59 52\ngpio.wired_chime_switch\t53\ngpio.wired_chime_power_ok\t51\n' >"$JCT_STORE"
	printf 'wired_chime.enabled\ttrue\n' >>"$JCT_STORE"
	while [ $# -ge 2 ]; do
		printf '%s\t%s\n' "$1" "$2" >>"$JCT_STORE"
		shift 2
	done
}

run() {
	${SH:-sh} "$CTL" "$@" >"$T/out" 2>"$T/err"
	echo $? >"$T/rc"
}

trace() { tr '\n' '|' <"$TRACE"; }
levels() { echo "59=$(cat "$GPIO_DIR/gpio59/value") 52=$(cat "$GPIO_DIR/gpio52/value") 53=$(cat "$GPIO_DIR/gpio53/value")"; }
field() { sed -n "s/.*\"$1\":\"\{0,1\}\([^,\"}]*\).*/\1/p" "$RUN_DIR/status.json"; }

STOCK="30 59=1 52=0 53=0|30 59=1 52=1 53=0|200 59=1 52=1 53=1|1000 59=1 52=1 53=0|30 59=1 52=0 53=0|"
IDLE="59=0 52=0 53=0"

reset
run ring button
result "ring: stock sequence and timing" "$(trace)" "$STOCK"
result "ring: outputs low after" "$(levels)" "$IDLE"
result "ring: status result" "$(field result) $(field source) $(field count)" "rang button 1"
result "ring: logged" "$(cat "$LOG")" "rang (button, mechanical, 200 ms)"

# On the camera every jct call costs a fork of a shell wrapper and a config
# check; a press must not wait for one per key.
result "ring: config read with two jct calls" "$(tr '\n' ',' <"$JCT_CALLS")" "get wired_chime,get gpio,"

reset wired_chime.type digital
run ring
result "digital: holds digital_ms" "$(sed -n 3p "$TRACE")" "1000 59=1 52=1 53=1"

reset wired_chime.type digital wired_chime.digital_ms 99999
run ring
result "digital: hold capped at 10 s" "$(sed -n 3p "$TRACE")" "10000 59=1 52=1 53=1"

reset wired_chime.pulse_ms 99999
run ring
result "mechanical: pulse capped at 2 s" "$(sed -n 3p "$TRACE")" "2000 59=1 52=1 53=1"

reset wired_chime.pulse_ms 0250
run ring
result "leading zero is decimal" "$(sed -n 3p "$TRACE")" "250 59=1 52=1 53=1"

reset wired_chime.pulse_ms abc
run ring
result "bad number falls back to the default" "$(sed -n 3p "$TRACE")" "200 59=1 52=1 53=1"

reset wired_chime.delay_ms 1500
run ring
result "delay before the sequence" "$(sed -n 1p "$TRACE")" "1500 59=0 52=0 53=0"

reset
printf 'wired_chime.enabled\tfalse\n' >>"$JCT_STORE"
run ring button
result "disabled: no ring" "$(cat "$T/rc") $(trace)" "0 "

run test
result "test rings while disabled" "$(trace)" "$STOCK"

reset
run test 500
result "test: hold override" "$(sed -n 3p "$TRACE")" "500 59=1 52=1 53=1"

reset
run test 1x
result "test: bad hold refused" "$(cat "$T/rc") $(trace)" "1 "

reset
echo 0 >"$GPIO_DIR/gpio51/value"
run ring button
result "power low: rechecked after 100 ms, no ring" "$(cat "$T/rc") $(trace)" "1 100 59=0 52=0 53=0|"
result "power low: status" "$(field result)" "power_low"
result "power low: logged" "$(cat "$LOG")" "backup power not ready (gpio 51 low), not ringing"

reset wired_chime.require_ok false
echo 0 >"$GPIO_DIR/gpio51/value"
run ring
result "require_ok false rings anyway" "$(trace)" "$STOCK"

reset
printf 'gpio.wired_chime_power_ok\t\n' >>"$JCT_STORE"
echo 0 >"$GPIO_DIR/gpio51/value"
run ring
result "no power-ok pin: no check" "$(trace)" "$STOCK"

reset
run ring button
: >"$TRACE"
run ring button
result "cooldown: second press within 2 s ignored" "$(trace)$(field result) $(field count)" "cooldown 1"
echo "105.00 0.00" >"$UPTIME_FILE"
run ring button
result "cooldown: rings again after it" "$(trace)$(field count)" "${STOCK}2"

reset
# A prefix assignment on a function call persists in POSIX shells: export it.
export FLOCK_BUSY=1
run ring button
unset FLOCK_BUSY
result "busy: press ignored" "$(trace)$(cat "$LOG")" "busy, button press ignored"

reset
export INTERRUPT_MS=200
run ring button
unset INTERRUPT_MS
result "SIGTERM during hold: released in order" "$(trace)" "$STOCK"
result "SIGTERM during hold: outputs low, exit 1" "$(levels) $(cat "$T/rc")" "$IDLE 1"

if [ "$(id -u)" != 0 ]; then
	reset
	chmod 444 "$GPIO_DIR/gpio52/value"
	run ring
	result "power path stuck low: no chime switch" "$(cat "$T/rc") $(trace)" "1 30 59=1 52=0 53=0|1000 59=1 52=0 53=0|30 59=1 52=0 53=0|"
	result "power path stuck low: logged" "$(cat "$LOG")" "power path gpio 52 did not go high, not ringing"
	chmod 644 "$GPIO_DIR/gpio52/value"
fi

reset
printf 'gpio.wired_chime_switch\t\n' >>"$JCT_STORE"
run ring
result "no gpio.wired_chime_switch: error" "$(cat "$T/rc") $(trace)" "1 "

reset
echo 1 >"$GPIO_DIR/gpio53/value"
run safe
result "safe: outputs set to low, power-ok an input" \
	"$(cat "$GPIO_DIR/gpio59/direction" "$GPIO_DIR/gpio52/direction" "$GPIO_DIR/gpio53/direction" "$GPIO_DIR/gpio51/direction" | tr '\n' ' ')" \
	"low low low in "
rm -rf "$GPIO_DIR/gpio59"
run safe
result "safe: exports a missing pin" "$(cat "$GPIO_DIR/export")" "59"

reset
echo 1 >"$GPIO_DIR/gpio53/value"
export FLOCK_BUSY=1
run safe
unset FLOCK_BUSY
result "safe: waits 25 s for a running ring, then forces" \
	"$(wc -l <"$TRACE" | tr -d ' ') $(cat "$GPIO_DIR/gpio53/direction") $(cat "$LOG")" \
	"250 low a ring is still running, forcing outputs low"

reset
run ring button
run status
if command -v python3 >/dev/null; then
	got=$(python3 -c 'import json,sys; d=json.load(sys.stdin); print(d["enabled"], d["power_ok"], d["levels"], d["last"]["result"], d["busy"])' <"$T/out" 2>&1)
	result "status: valid JSON" "$got" "True True {'59': 0, '52': 0, '53': 0, '51': 1} rang False"
fi

# watch: an output left high with no ring running is released; sleep ends the loop.
reset
cat >"$T/bin/sleep" <<'EOF'
#!/bin/sh
kill -TERM "$PPID"
EOF
chmod +x "$T/bin/sleep"
echo 1 >"$GPIO_DIR/gpio53/value"
{ run watch; } 2>/dev/null
result "watch: stuck output released" "$(levels)" "$IDLE"
result "watch: logged" "$(cat "$LOG")" "outputs high with no ring running: 53, releasing"
rm "$T/bin/sleep"

# json-wired-chime.cgi save validation
printf 'require_auth() { :; }\n' >"$T/auth.sh"
sed "s#/var/www/x/auth.sh#$T/auth.sh#; s#^CONFIG_FILE=.*#CONFIG_FILE=$CONFIG_FILE#; s#^CTL=.*#CTL=$CTL#; s#/etc/init.d/S15wired-chime#$T/none#g" \
	"$FILES/www/x/json-wired-chime.cgi" >"$T/cgi"
good='"enabled":true,"type":"mechanical","require_ok":true,"pulse_ms":200,"digital_ms":1000,"delay_ms":0,"cooldown_ms":2000,"step_ms":30,"recover_ms":1000'
post() {
	: >"$JCT_STORE"
	body="{\"action\":\"save\",$1}"
	printf '%s' "$body" | CONTENT_LENGTH=${#body} REQUEST_METHOD=POST ${SH:-sh} "$T/cgi" >"$T/out" 2>/dev/null
	if grep -q '^Status: 200' "$T/out"; then
		printf 'stored %s' "$(awk -F '\t' -v k="wired_chime.$2" '$1 == k { print $2 }' "$JCT_STORE")"
	else
		printf 'refused'
	fi
}
# The jct stand-in reads the request too: keep "key<TAB>value" lines for it.
cat >"$T/bin/jct" <<'EOF'
#!/bin/sh
case "$1" in
	*/wired-chime-req.*)
		sed 's/[{}]//g' "$1" | tr ',' '\n' | sed 's/^"\([^"]*\)":"\{0,1\}\([^"]*\)"\{0,1\}$/\1\t\2/' |
			awk -F '\t' -v k="$3" '$1 == k { print $2; f = 1 } END { exit !f }'
		;;
	*)
		case "$2" in
			get) awk -F '\t' -f "$JCT_GET" -v k="$3" "$JCT_STORE" ;;
			set) printf '%s\t%s\n' "$3" "$4" >>"$JCT_STORE" ;;
		esac
		;;
esac
EOF
chmod +x "$T/bin/jct"
result "cgi save: valid" "$(post "$good" pulse_ms)" "stored 200"
result "cgi save: digital" "$(post "$(echo "$good" | sed 's/mechanical/digital/')" type)" "stored digital"
result "cgi save: bad type" "$(post "$(echo "$good" | sed 's/mechanical/buzzer/')")" "refused"
result "cgi save: pulse over 2000" "$(post "$(echo "$good" | sed 's/"pulse_ms":200/"pulse_ms":2001/')")" "refused"
result "cgi save: leading zero" "$(post "$(echo "$good" | sed 's/"pulse_ms":200/"pulse_ms":"0200"/')")" "refused"
result "cgi save: negative" "$(post "$(echo "$good" | sed 's/"step_ms":30/"step_ms":-1/')")" "refused"
result "cgi save: enabled not a bool" "$(post "$(echo "$good" | sed 's/"enabled":true/"enabled":"yes"/')")" "refused"

reset wired_chime.type digital wired_chime.pulse_ms 0250 wired_chime.step_ms x wired_chime.require_ok false
REQUEST_METHOD=GET ${SH:-sh} "$T/cgi" >"$T/out" 2>/dev/null
if command -v python3 >/dev/null; then
	got=$(sed '1,/^\r\{0,1\}$/d' "$T/out" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(json.dumps(d["settings"], sort_keys=True), d["status"]["configured"])' 2>&1)
	result "cgi get: settings, bad values at defaults" "$got" \
		'{"cooldown_ms": 2000, "delay_ms": 0, "digital_ms": 1000, "enabled": true, "pulse_ms": 200, "recover_ms": 1000, "require_ok": false, "step_ms": 30, "type": "digital"} True'
fi

# U-Boot holds the VDB2 chime outputs low from power-on.
printf '/dts-v1/;\n' >"$T/leaf.dts"
sh "$WT/package/thingino-uboot/inject-uboot-gpio-dt.sh" \
	"$WT/configs/cameras/wyze_vdb2_t31x_sc301iot_atbm6031/thingino.json" "$T/leaf.dts" t31x >/dev/null
got=$(awk '/chime_off_/ { n = $1 } /output-/ && n { sub(";", "", $1); print n, $1; n = "" }' "$T/leaf.dts" | tr '\n' ' ')
result "u-boot: chime outputs hogged low" "$got" "chime_off_59 output-low chime_off_52 output-low chime_off_53 output-low "

# The doorbell_event press hook rings for the doorbell button only.
mkdir -p "$T/hookbin"
printf '#!/bin/sh\necho "$*" >>"%s/hook-calls"\n' "$T" >"$T/hookbin/wired_chime_ctl"
chmod +x "$T/hookbin/wired_chime_ctl"
rm -f "$T/hook-calls"
PATH="$T/hookbin:$PATH" sh "$FILES/wired-chime-hook" button_press day
PATH="$T/hookbin:$PATH" sh "$FILES/wired-chime-hook" motion_alert night
result "hook: rings on button_press only" "$(cat "$T/hook-calls" 2>/dev/null)" "ring button"

echo "pass=$PASS fail=$FAIL"
[ "$FAIL" -eq 0 ]
