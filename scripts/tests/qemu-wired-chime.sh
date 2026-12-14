#!/bin/sh
# QEMU test of the Wyze Video Doorbell v2 wired chime on a built image: the
# pin sequence from the pin trace, the button, the backup power gate, the
# cooldown and the monitor. Needs a qemu-dev session of the VDB2 image:
#   scripts/qemu-dev up wyze_vdb2_t31x_sc301iot_atbm6031 --sensor sc301iot
#   sh scripts/tests/qemu-wired-chime.sh [SESSION]
# Leaves wired_chime.enabled as it found it.
set -u
WT=$(cd "$(dirname "$0")/../.." && pwd)
QD="$WT/scripts/qemu-dev"
S=${1:-}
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

# qd COMMAND ARG...: qemu-dev on session $S, or on the only session
qd() {
	c=$1
	shift
	if [ -n "$S" ]; then
		"$QD" "$c" "$S" "$@"
	else
		"$QD" "$c" "$@"
	fi
}
cam() { qd sh -- "$1" 2>&1 | tr -d '\r'; }
pin() { qd gpio "$@" >/dev/null; }
# Pin changes of 59, 52 and 53 after line $1 of the log, as "t gpio old new"
# (a log line ends "out 0 -> out 1  <pc>").
changes() {
	qd gpio --log | tail -n +"$(($1 + 1))" |
		awk '$3 == 59 || $3 == 52 || $3 == 53 { print $1, $3, $(NF - 4), $(NF - 1) }'
}
mark() { qd gpio --log | wc -l; }
# wait_ring MARK: up to 15 s for the six edges of a ring after MARK
wait_ring() {
	i=0
	while [ "$(changes "$1" | wc -l)" -lt 6 ] && [ $i -lt 15 ]; do
		sleep 1
		i=$((i + 1))
	done
}
press() {
	pin 7=0
	sleep 0.3
	pin 7=1
}

# Sequence check: the six edges in stock order, with each gap in ms within
# a range (QEMU and the shell add some time to each step).
check_ring() {
	echo "$2" | awk -v name="$1" '
		{ t[NR] = $1; e[NR] = $2 " " $4 }
		END {
			want = "59 1|52 1|53 1|53 0|52 0|59 0"
			got = ""
			for (i = 1; i <= NR; i++) got = got (i > 1 ? "|" : "") e[i]
			if (got != want) { print "order " got; exit }
			split("20 200|20 200|180 450|950 1400|20 200", r, "|")
			for (i = 2; i <= 6; i++) {
				split(r[i - 1], lim, " ")
				ms = (t[i] - t[i - 1]) * 1000
				if (ms < lim[1] || ms > lim[2]) { printf "gap %d %.0f ms\n", i - 1, ms; exit }
			}
			print "ok"
		}'
}

was=$(cam 'jct /etc/thingino.json get wired_chime.enabled')
cam 'jct /etc/thingino.json set wired_chime.enabled false; /etc/init.d/S15wired-chime restart' >/dev/null

result "rings from the doorbell press hook" \
	"$(cam '[ -x /usr/share/doorbell/press.d/50-wired-chime ] && grep -c "^KEY_1 PRESS 0 doorbell_event --press button_press$" /etc/thingino-button.conf')" "1"
result "no button rule of its own" \
	"$(cam 'grep -c wired_chime /etc/thingino-button.conf')" "0"
result "outputs low and power ok at boot" \
	"$(cam 'wired_chime_ctl status' | sed -n 's/.*"power_ok":\([a-z]*\).*"levels":\({[^}]*}\).*/\1 \2/p')" \
	'true {"59":0,"52":0,"53":0,"51":1}'
# The first change of each output after reset is U-Boot's hog driving it low.
result "U-Boot holds the outputs low" \
	"$(qd gpio --log | awk '($3 == 59 || $3 == 52 || $3 == 53) && $NF != "ext" && !s[$3]++ { print $3, $(NF - 2), $(NF - 1) }' | tr '\n' ' ')" \
	"59 out 0 52 out 0 53 out 0 "
result "outputs never muxed to UART0" "$(qd gpio --log | awk '($3 >= 51 && $3 <= 53) && /UART/' | wc -l | tr -d ' ')" "0"

m=$(mark)
cam 'wired_chime_ctl test' >/dev/null
result "test: stock sequence and timing" "$(check_ring test "$(changes "$m")")" "ok"

m=$(mark)
press
sleep 3
result "button while disabled: no ring" "$(changes "$m")" ""

cam 'jct /etc/thingino.json set wired_chime.enabled true; /etc/init.d/S15wired-chime restart' >/dev/null
m=$(mark)
press
wait_ring "$m"
result "button: rings" "$(check_ring button "$(changes "$m")")" "ok"
first=$(qd gpio --log | tail -n +"$((m + 1))" | awk '$3 == 7 && $NF == "ext" { print $1; exit }')
up=$(changes "$m" | awk 'NR == 1 { print $1 }')
ms=$(awk -v a="$first" -v b="$up" 'BEGIN { printf "%.0f", (b - a) * 1000 }')
echo "     press to chime: $ms ms"
result "button: chime starts within 1.5 s of the press" "$([ "${up:-0}" != 0 ] && [ "$ms" -ge 0 ] && [ "$ms" -lt 1500 ] && echo yes)" "yes"
result "button: status" "$(cam 'wired_chime_ctl status' | sed -n 's/.*"result":"\([a-z_]*\)","source":"\([a-z]*\)".*/\1 \2/p')" "rang button"

sleep 2
m=$(mark)
press
sleep 0.5
press
wait_ring "$m"
sleep 3
result "second press during the ring and cooldown: one ring" "$(changes "$m" | grep -c ' 53 0 1$')" "1"

sleep 2
pin 51=0
m=$(mark)
press
sleep 3
result "backup power low: no ring" "$(changes "$m")" ""
result "backup power low: logged" \
	"$(cam 'logread | tail -n 50 | grep -c "backup power not ready (gpio 51 low)"' | tail -n 1 | awk '{ print ($1 > 0) }')" "1"
pin 51=1
sleep 2
result "monitor logged the power-ok edges" \
	"$(cam 'logread | grep -c "backup power ok changed"' | tail -n 1 | awk '{ print ($1 >= 2) }')" "1"

m=$(mark)
cam 'echo 1 >/sys/class/gpio/gpio53/value' >/dev/null
sleep 3
result "monitor drops an output left high" "$(changes "$m" | awk '{ print $2, $4 }' | tr '\n' ' ')" "53 1 53 0 "

cam "jct /etc/thingino.json set wired_chime.enabled ${was:-false}; /etc/init.d/S15wired-chime restart" >/dev/null
echo "pass=$PASS fail=$FAIL"
[ "$FAIL" -eq 0 ]
