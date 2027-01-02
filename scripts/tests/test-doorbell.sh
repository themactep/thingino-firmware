#!/bin/sh
# Host test of doorbell_event (thingino-doorbell) and the Wyze Video
# Doorbell v1 wireless chime hook (wyze-accessory, 50-wireless-chime): what a
# press does on every doorbell, and that the wireless chime still rings as
# doorbell_event rang it before the hook split, for both event layouts.
# Usage: sh scripts/tests/test-doorbell.sh
set -u
WT=$(cd "$(dirname "$0")/../.." && pwd)
EVENT_SH="$WT/package/thingino-doorbell/files/doorbell_event"
HOOK_SH="$WT/package/wyze-accessory/files/doorbell-wireless-chime"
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
		printf "FAIL %s: got '%s', want '%s'\n" "$1" "$2" "$3"
	fi
}

# Stand-ins. jct reads a flat "key=json value" file in place of thingino.json;
# the others record their calls.
mkdir "$T/bin"
cat >"$T/bin/jct" <<'EOF'
#!/bin/sh
[ "$2" = get ] || exit 1
grep -m1 "^$3=" "$1" | cut -d= -f2-
EOF
for tool in doorbell_ctrl led; do
	cat >"$T/bin/$tool" <<EOF
#!/bin/sh
echo "$tool \$*" >>"$T/calls"
exit \${${tool}_RC:-0}
EOF
done
printf '#!/bin/sh\nexit 0\n' >"$T/bin/sleep"
chmod +x "$T/bin/"*
cat >"$T/ha-common" <<EOF
ha_pub_state() { echo "ha \$*" >>"$T/calls"; }
EOF
PATH="$T/bin:$PATH"

export CONFIG_FILE="$T/config"
export NIGHTMODE_FILE="$T/nightmode"
export HA_COMMON="$T/ha-common"
export PRESSED_FLAG="$T/pressed"
export HOOK_ROOT="$T/hooks"

# A doorbell image with the v1 wireless chime installed
install_v1_hook() {
	mkdir -p "$HOOK_ROOT/event.d" "$HOOK_ROOT/press.d"
	cp "$HOOK_SH" "$HOOK_ROOT/event.d/50-wireless-chime"
	chmod +x "$HOOK_ROOT/event.d/50-wireless-chime"
}

# press [MODE] [ARGS...]: runs doorbell_event, leaves the calls (one line,
# "; " between) in $CALLS and the exit status in $RC.
press() {
	mode=$1
	shift
	rm -f "$T/calls" "$PRESSED_FLAG"
	if [ "$mode" = none ]; then rm -f "$NIGHTMODE_FILE"; else echo "$mode" >"$NIGHTMODE_FILE"; fi
	sh "$EVENT_SH" "$@" >"$T/out" 2>"$T/err"
	RC=$?
	CALLS=$(paste -sd ';' "$T/calls" 2>/dev/null | sed 's/;/; /g')
}

per_period='chime.events.button_press.day.sound="DOORBELL_2"
chime.events.button_press.day.volume="5"
chime.events.button_press.day.repeat="2"
chime.events.button_press.day.group="all"
chime.events.button_press.night.sound="SIMPLE_1"
chime.events.button_press.night.volume="2"
chime.events.button_press.night.repeat="1"
ha.enable_doorbell=true'

# The layout the v1 camera profiles ship: sound, volume and repeat on the
# event, only the group and overrides per period.
profile_layout='chime.events.button_press.sound="DOORBELL_1"
chime.events.button_press.volume="5"
chime.events.button_press.repeat="2"
chime.events.button_press.day.group="all"
chime.events.button_press.night.group="nighttime"
chime.events.button_press.night.volume="2"
ha.enable_doorbell=true'

# ---------------------------------------------------------------- v1 chime
install_v1_hook

echo "$per_period" >"$CONFIG_FILE"
press day button_press
result "v1 day: blink, HA, then the day group's chime" "$CALLS" \
	"led b; led off; ha doorbell ON 1; led b; doorbell_ctrl play-group all DOORBELL_2 5 2"
result "v1 day: exit 0" "$RC" 0
[ -f "$PRESSED_FLAG" ] && f=yes || f=no
result "v1: flag for ha-state" "$f" yes

press night button_press
result "v1 night: yellow, no group plays all" "$CALLS" \
	"led y; led off; ha doorbell ON 1; led y; doorbell_ctrl play-all SIMPLE_1 2 1"

press none button_press
result "no nightmode file counts as day" "$CALLS" \
	"led b; led off; ha doorbell ON 1; led b; doorbell_ctrl play-group all DOORBELL_2 5 2"

echo "$profile_layout" >"$CONFIG_FILE"
press day button_press
result "profile layout, day: event fields fill in" "$CALLS" \
	"led b; led off; ha doorbell ON 1; led b; doorbell_ctrl play-group all DOORBELL_1 5 2"
press night button_press
result "profile layout, night: period overrides" "$CALLS" \
	"led y; led off; ha doorbell ON 1; led y; doorbell_ctrl play-group nighttime DOORBELL_1 2 2"

{
	echo "$per_period"
	echo 'chime.bypass=true'
} >"$CONFIG_FILE"
press day button_press
result "bypass: blink and HA, no chime" "$CALLS" "led b; led off; ha doorbell ON 1"
result "bypass: exit 0" "$RC" 0

echo 'ha.enable_doorbell=true' >"$CONFIG_FILE"
press day button_press
result "no sound: HA still told, hook fails" "$CALLS" "led b; led off; ha doorbell ON 1"
result "no sound: exit 2 as before" "$RC" 2
grep -q "no sound for event 'button_press' in day mode" "$T/err" && e=yes || e=no
result "no sound: says so" "$e" yes

echo "$per_period" | sed 's/^ha.enable_doorbell=true$/ha.enable_doorbell=false/' >"$CONFIG_FILE"
press day button_press
result "HA off: no publish" "$CALLS" \
	"led b; led off; led b; doorbell_ctrl play-group all DOORBELL_2 5 2"
[ -f "$PRESSED_FLAG" ] && f=yes || f=no
result "HA off: flag still touched" "$f" yes

echo "$per_period" >"$CONFIG_FILE"
mv "$T/ha-common" "$T/ha-common.off"
press day button_press
result "no thingino-ha: no publish" "$CALLS" \
	"led b; led off; led b; doorbell_ctrl play-group all DOORBELL_2 5 2"
mv "$T/ha-common.off" "$T/ha-common"

export doorbell_ctrl_RC=3
press day button_press
result "radio failure: exit status passed on" "$RC" 3
unset doorbell_ctrl_RC

# ---------------------------------------------------------------- core only
rm -rf "$HOOK_ROOT"
echo "$per_period" >"$CONFIG_FILE"
press day button_press
result "no chime (v2): blink and HA only" "$CALLS" "led b; led off; ha doorbell ON 1"
result "no chime: exit 0" "$RC" 0

press day --press button_press
result "press with no hooks: nothing" "$CALLS" ""
result "press with no hooks: exit 0" "$RC" 0

# ---------------------------------------------------------------- hooks
mkdir -p "$HOOK_ROOT/press.d" "$HOOK_ROOT/event.d"
for h in press.d/10-a press.d/20-b event.d/10-c event.d/20-d; do
	cat >"$HOOK_ROOT/$h" <<EOF
#!/bin/sh
echo "${h#*/} \$*" >>"$T/calls"
exit \${HOOK_${h##*-}_RC:-0}
EOF
	chmod +x "$HOOK_ROOT/$h"
done
printf '#!/bin/sh\necho never >>"%s/calls"\n' "$T" >"$HOOK_ROOT/event.d/30-not-executable"

press night --press button_press
CALLS=$(printf '%s\n' "$CALLS" | tr ';' '\n' | sed 's/^ //' | sort | paste -sd ';' - | sed 's/;/; /g')
result "press: press.d hooks only, with event and mode" "$CALLS" \
	"10-a button_press night; 20-b button_press night"

# press.d hooks run at once: 10-slow waits for 20-fast to have run
rm -rf "$HOOK_ROOT/press.d"
mkdir -p "$HOOK_ROOT/press.d"
cat >"$HOOK_ROOT/press.d/10-slow" <<EOF
#!/bin/sh
i=0
while [ ! -f "$T/fast-ran" ] && [ \$i -lt 50 ]; do i=\$((i + 1)); /bin/sleep 0.1; done
[ -f "$T/fast-ran" ] && echo "10-slow saw 20-fast" >>"$T/calls"
exit 6
EOF
cat >"$HOOK_ROOT/press.d/20-fast" <<EOF
#!/bin/sh
touch "$T/fast-ran"
EOF
chmod +x "$HOOK_ROOT/press.d/"*
press day --press button_press
result "press: hooks run at the same time" "$CALLS" "10-slow saw 20-fast"
result "press: a failed hook's status is waited for" "$RC" 6

press day button_press
result "release: event.d hooks after HA, non-executables skipped" "$CALLS" \
	"led b; led off; ha doorbell ON 1; 10-c button_press day; 20-d button_press day"

export HOOK_c_RC=4 HOOK_d_RC=5
press day button_press
result "failing hook: the next still runs" "$CALLS" \
	"led b; led off; ha doorbell ON 1; 10-c button_press day; 20-d button_press day"
result "failing hook: first failure is the status" "$RC" 4
unset HOOK_c_RC HOOK_d_RC

press day other_event
result "event name passed through" "$CALLS" \
	"led b; led off; ha doorbell ON 1; 10-c other_event day; 20-d other_event day"

press day
result "no event: usage" "$RC" 1
press day --press
result "--press without event: usage" "$RC" 1

# ---------------------------------------------------------------- HomeKit hook
RHKD_HOOK="$WT/package/thingino-rhkd/files/doorbell-hook"
printf '#!/bin/sh\necho "rhkd-setup $*" >>"%s/calls"\n' "$T" >"$T/bin/rhkd-setup"
chmod +x "$T/bin/rhkd-setup"
ring() {
	rm -f "$T/calls"
	RHKD_DEFAULT="$T/rhkd" sh "$RHKD_HOOK" "$@"
	cat "$T/calls" 2>/dev/null
}
printf 'RHKD_DOORBELL=true\n' >"$T/rhkd"
result "homekit: rings on button_press" "$(ring button_press day)" "rhkd-setup ring"
result "homekit: other events do not ring" "$(ring motion_alert day)" ""
printf 'RHKD_DOORBELL=false\n' >"$T/rhkd"
result "homekit: not a HomeKit doorbell, no ring" "$(ring button_press day)" ""
rm -f "$T/rhkd"
result "homekit: older rhkd without the setting, no ring" "$(ring button_press day)" ""

# ---------------------------------------------------------------- build rules
# The doorbell button's rules come only from thingino-doorbell.
rules=$(grep -lE 'KEY_1 (PRESS|RELEASE|TIMED)' "$WT"/package/*/*.mk | sed "s#$WT/##" | sort | paste -sd ' ' -)
result "only thingino-doorbell writes KEY_1 rules" "$rules" \
	"package/thingino-button/thingino-button.mk package/thingino-doorbell/thingino-doorbell.mk"
grep -q 'KEY_1 TIMED 0.1 play /usr/share/sounds/chime_1.opus' "$WT/package/thingino-button/thingino-button.mk" &&
	k=yes || k=no
result "thingino-button's KEY_1 is the non-doorbell second button" "$k" yes

echo "pass=$PASS fail=$FAIL"
[ "$FAIL" -eq 0 ]
