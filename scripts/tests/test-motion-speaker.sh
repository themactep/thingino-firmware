#!/bin/sh
# Host test of "Play audio on speaker when motion detected" without
# prudynt.json: json-send2.cgi saves and returns the switch through the raptor
# agent adapter, and raptor-motion plays the sound. The files under test run
# with their paths moved into a temporary folder.
# Needs flock, and jct (package/thingino-jct) in PATH or JCT=<path>.
# Usage: sh scripts/tests/test-motion-speaker.sh
set -u
WT=$(cd "$(dirname "$0")/../.." && pwd)
JCT=${JCT:-$(command -v jct)}
[ -x "$JCT" ] || {
	echo "SKIP: jct not found (set JCT=<path>)"
	exit 0
}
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

mkdir "$T/bin" "$T/tmp"
ln -s "$JCT" "$T/bin/jct"
printf 'require_auth() { :; }\n' >"$T/auth.sh"
sed -e "s#/tmp/#$T/tmp/#g" -e "s#/etc/#$T/#g" -e "s#/var/www/x/auth.sh#$T/auth.sh#" \
	"$WT/package/thingino-webui/files/www/x/json-send2.cgi" >"$T/send2.cgi"
sed -e "s#/usr/libexec/agent/#$T/#" "$WT/package/thingino-agent/files/agentctl" >"$T/bin/agentctl"
cp "$WT/package/thingino-agent/files/agent-lib" "$T/lib.sh"
sed -e "s#/run/raptor-motion.lock#$T/lock#" -e "s#/usr/share/#$T/#" "$WT/package/thingino-raptor/files/raptor-motion" >"$T/raptor-motion"
chmod +x "$T/bin/agentctl" "$T/raptor-motion"
: >"$T/prudynt-helpers"
: >"$T/send2common"

# Stand-ins that log when they run. The sound lasts while $T/long exists, the
# email while $T/slow does. pidof knows this test's sound only.
cat >"$T/bin/playonspeaker" <<EOF
#!/bin/sh
echo \$\$ >"$T/playing"
echo speaker >>"$T/log"
while [ -f "$T/long" ]; do sleep 0.1; done
rm -f "$T/playing"
EOF
cat >"$T/bin/pidof" <<EOF
#!/bin/sh
[ "\$1" = playonspeaker ] && [ -f "$T/playing" ]
EOF
cat >"$T/bin/send2email" <<EOF
#!/bin/sh
echo email >>"$T/log"
while [ -f "$T/slow" ]; do sleep 0.1; done
EOF
cat >"$T/bin/raptorctl" <<EOF
#!/bin/sh
# rvd save jpeg <file> <channel>
[ "\$2" = save ] || exit 1
sleep 0.5
echo photo >>"$T/log"
echo jpeg >"\$4"
EOF
chmod +x "$T/bin/pidof" "$T/bin/playonspeaker" "$T/bin/raptorctl" "$T/bin/send2email"
PATH=$T/bin:$PATH
export PATH
export THINGINO_CONFIG_FILE="$T/thingino.json" THINGINO_JSON="$T/thingino.json"
export PRUDYNT_JSON="$T/prudynt.json" SEND2_JSON="$T/send2.json"
export MOTION_ALARM="$T/alarm" MOTOR_ACTIVE_FLAG="$T/motors"

adapter() { # <file>, with motion/enabled answered without a streamer
	cp "$WT/$1" "$T/adapter.sh"
	cat >>"$T/adapter.sh" <<'EOF'
agent_motion_enabled() { value=true; }
agent_motion_set_enabled() { return 0; }
EOF
}
post() {
	printf '%s' "$1" | REQUEST_METHOD=POST CONTENT_LENGTH=${#1} sh "$T/send2.cgi" 2>&1 | tail -n 1
}
stored() { "$JCT" "$T/thingino.json" get "motion.$1" 2>/dev/null; }
page() { # the switch as the page gets it
	REQUEST_METHOD=GET sh "$T/send2.cgi" 2>/dev/null | sed -n 's/^  "motion": .*"playonspeaker":\([a-z]*\).*/\1/p'
}
saved='{"result":"success","message":"Settings saved"}'
form() { # what Save sends
	printf '{"motion":{"enabled":true,"playonspeaker":%s,"sensitivity":4,"cooldown_time":15},"speaker":{"file":"","volume":80,"gain":20,"loop":1}}' "$1"
}

adapter package/thingino-raptor/files/agent-adapter
printf '{}\n' >"$T/thingino.json"
printf '{}\n' >"$T/send2.json"

result "raptor: Save with the switch off, never on before" "$(post "$(form false)")" "$saved"
result "raptor: nothing is written for it" "$(cat "$T/thingino.json")" "{}"
result "raptor: the page shows it off" "$(page)" ""
result "raptor: Save with the switch on" "$(post "$(form true)")" "$saved"
result "raptor: on is stored" "$(stored playonspeaker)" true
result "raptor: the page shows it on" "$(page)" true
result "raptor: the speaker block is stored too" "$("$JCT" "$T/send2.json" get speaker.volume)" 80
result "raptor: a service switch" "$(post '{"motion":{"send2email":true}}')" "$saved"
result "raptor: the service is stored" "$(stored send2email)" true
result "raptor: the speaker switch is kept" "$(stored playonspeaker)" true
result "raptor: a value that is not a boolean" "$(post '{"motion":{"playonspeaker":"x y"}}')" \
	'{"error":{"message":"Could not save the motion setting for speaker"}}'
result "raptor: the stored value is kept" "$(stored playonspeaker)" true
printf '{"enabled":"yes"}' >"$T/body"
agentctl set-setting motion/outputs/speaker "$T/body" >/dev/null 2>&1
result "raptor: the agent refuses a value that is not a boolean" "$?" 1
result "raptor: and keeps the stored one" "$(stored playonspeaker)" true
result "raptor: Save with the switch off" "$(post "$(form false)")" "$saved"
result "raptor: off is stored" "$(stored playonspeaker)" false
result "raptor: the page shows it off" "$(page)" false

adapter package/timps/files/agent-adapter
printf '{}\n' >"$T/thingino.json"
printf '{}\n' >"$T/send2.json"
result "timps, no such setting: Save with the switch off" "$(post "$(form false)")" "$saved"
printf '{}\n' >"$T/send2.json"
result "timps, no such setting: Save with the switch on" "$(post "$(form true)")" \
	'{"error":{"message":"Could not save the motion setting for speaker"}}'
result "timps: the speaker block is stored all the same" "$("$JCT" "$T/send2.json" get speaker.volume 2>/dev/null)" 80

motion() { # <motion object>; prints what ran in the next 2 s, in order
	printf '{"motion":%s}\n' "$1" >"$T/thingino.json"
	: >"$T/log"
	"$T/raptor-motion" start >/dev/null 2>&1
	sleep 2
	tr '\n' ' ' <"$T/log"
}
sorted() { tr ' ' '\n' | sort | tr '\n' ' ' | sed 's/^ //'; }
done_all() { # end the sound and the service, and wait for the script's lock
	rm -f "$T/long" "$T/slow"
	flock "$T/lock" true
	while [ -f "$T/playing" ]; do sleep 0.1; done
}
both='{"playonspeaker":true,"send2email":true}'

result "motion, the switch off" "$(motion '{"playonspeaker":false}')" ""
result "motion, no setting" "$(motion '{}')" ""
result "motion, the switch on" "$(motion '{"playonspeaker":true}')" "speaker "
result "motion, the speaker and a service" "$(motion "$both" | sorted)" "email speaker "
printf '{"email":{"send_photo":true}}\n' >"$T/send2.json"
result "a service with a photo: the sound comes first" "$(motion "$both")" "speaker photo email "
printf '{}\n' >"$T/send2.json"

touch "$T/long"
result "a long sound" "$(motion "$both" | sorted)" "email speaker "
result "a second motion while it plays: only the service" "$(motion "$both")" "email "
done_all
touch "$T/slow"
result "a slow service" "$(motion "$both" | sorted)" "email speaker "
result "a second motion while it works: only the sound" "$(motion "$both")" "speaker "
done_all

touch "$T/motors"
result "motion while the motors run" "$(motion "$both")" ""
rm -f "$T/motors" "$T/bin/playonspeaker"
result "no playonspeaker in the image" "$(motion "$both")" "email "

echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
