#!/bin/sh
# Host check of the S02resetcause summary (openimp #1168): a power-on reset (rsr=0x1) must never
# decode the RTC power-on garbage as a record; a WDT restart (rsr=0x3) still decodes; a stuck RTC
# ("record none (rtc not writable ...)", T21 #1083) is a NORECORD line, not "PANIC reason=  up=".
# Run: sh package/thingino-kopt/tests/resetcause-summary.sh
set -e
d=$(dirname "$0")
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
sed '/^case "\$1" in/,$d' "$d/../files/S02resetcause" >"$t/fn.sh"
# shellcheck disable=SC1091
. "$t/fn.sh"
# .21 Wuuk T31X power-on boot of 2026-12-03 13:17 (user power cycle after a hung sysrq-b)
cat >"$t/po" <<'X'
raw rtcsar=0x7bd25e84 rtccr=0x000000c5 rsr=0x00000001 errorepc=0xcb48eb1c c0_epc=0x00000000 c0_entrylo0=0x00000000 c0_entrylo1=0x00000000 c0_entryhi=0x00000000
record reason=oops_in_irq reached_restart=1 uptime=1h-6h cp0_ok=0
epc=0xc1497a10
epc 0xc1497a10
X
cat >"$t/rs" <<'X'
raw rtcsar=0x69736800 rtccr=0x000000c5 rsr=0x00000003 errorepc=0x801a1084 c0_epc=0x00000000 c0_entrylo0=0x00000000 c0_entrylo1=0x00000000 c0_entryhi=0x00000000
record reason=restart reached_restart=1 uptime=1m-10m cp0_ok=0
comm="sh"
X
# PC420 T21 .24 2026-12-05 (#1083): RTC not writable, the sled is the record; must not print "PANIC reason=  up="
cat >"$t/st" <<'X'
raw rtcsar=0xc025aa23 rtccr=0x000000c1 rsr=0x00000003 errorepc=0xa18ba68c c0_epc=0x00000000 c0_entrylo0=0x00000000 c0_entrylo1=0x00000000 c0_entryhi=0x00000000
errorepc 0xa18ba68c
sled class=other reason=panic uptime=? comm2="th"
record none (rtc not writable: rtcsar 0xc025aa23 is stale)
X
# same with the panic caller sled (#1083, patch 0117): POWERON must not fire for a stale RTC word either
cat >"$t/sc" <<'X'
raw rtcsar=0xc025aa23 rtccr=0x000000c1 rsr=0x00000001 errorepc=0xa1a3f008 c0_epc=0x00000000 c0_entrylo0=0x00000000 c0_entrylo1=0x00000000 c0_entryhi=0x00000000
errorepc 0xa1a3f008
sled class=other reason=panic caller=0x8008f000-0x8008f01f text_off=0x07f000 uptime=? comm2=?
sled loc 0x8008f000..0x8008f01f
record none (rtc not writable: rtcsar 0xc025aa23 is stale)
X
fail=0
summary "$t/po" | grep -q '^POWERON rsr=0x00000001 .*rtcsar=0x7bd25e84' || {
	echo "FAIL poweron decoded: $(summary "$t/po")"
	fail=1
}
summary "$t/rs" | grep -q '^RESTART reason=restart comm="sh"' || {
	echo "FAIL restart: $(summary "$t/rs")"
	fail=1
}
summary "$t/st" | grep -q '^NORECORD rsr=0x00000003 (poweron wdt) rtc=not-writable' || {
	echo "FAIL rtc stuck: $(summary "$t/st")"
	fail=1
}
summary "$t/sc" | grep -q '^NORECORD rsr=0x00000001 (poweron) rtc=not-writable' || {
	echo "FAIL rtc stuck poweron: $(summary "$t/sc")"
	fail=1
}
[ $fail -eq 0 ] && echo "resetcause-summary: OK"
exit $fail
