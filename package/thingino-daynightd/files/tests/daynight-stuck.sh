#!/bin/sh
# Test of the daynight script with stub helpers. Needs busybox ash and pidof
# (a camera or an image in QEMU); it touches no light, filter or ISP.
# Stop the day / night automation while it runs.
# Usage: daynight-stuck.sh [path to daynight]

src="${1:-$(dirname "$0")/../daynight}"
work=$(mktemp -d)
mkdir "$work/bin"
trap 'rm -rf "$work"' EXIT
fail=0

sed "s#/run/thingino#$work/run#g" "$src" >"$work/bin/daynight"

cat >"$work/bin/jct" <<EOF
#!/bin/sh
case "\$3" in *white) echo false ;; *) echo true ;; esac
EOF
# "light ir850 gpio" hangs as long as the file "hang" exists
cat >"$work/bin/light" <<EOF
#!/bin/sh
trap '' TERM
[ "\$2" != gpio ] || [ ! -e $work/hang ] || {
	touch $work/hanging
	sleep 20 &
	echo \$! >$work/sleeper
	wait
	echo late >>$work/calls
}
[ "\$2" = gpio ] && echo 38 || echo "light \$*" >>$work/calls
EOF
for c in ircut color logger prudyntctl; do
	printf '#!/bin/sh\necho "%s $*" >>%s/calls\n' "$c" "$work" >"$work/bin/$c"
done
chmod +x "$work"/bin/*
echo '{}' >"$work/c.json"

PATH="$work/bin:$PATH"
export PATH THINGINO_CONFIG="$work/c.json" DAYNIGHT_TIMEOUT=5

check() {
	if [ "$2" = "$3" ]; then
		echo "ok   $1"
	else
		echo "FAIL $1: want '$3', got '$2'"
		fail=1
	fi
}
mode() { cat "$work/run/daynight_mode"; }
others() { pidof -o $$ daynight light | wc -w; }

daynight night 2>/dev/null
check "plain switch" "$? $(mode)" "0 night"
sleep 1

: >"$work/calls"
touch "$work/hang"
daynight day 2>/dev/null &
while [ ! -e "$work/hanging" ]; do sleep 1; done
rm "$work/hang"
check "read works beside a running switch" "$(daynight read 2>/dev/null)" night
daynight night 2>/dev/null
check "a young switch still blocks" "$?" 1
DAYNIGHT_TIMEOUT=abc daynight night 2>/dev/null
check "a limit that is no number means 60 s" "$?" 1
DAYNIGHT_TIMEOUT=00 daynight night 2>/dev/null
check "a limit of 00 means 60 s" "$?" 1
sleep 6
daynight night 2>/dev/null
check "an old one does not block" "$? $(mode)" "0 night"
sleep 1
check "the old one and its helper are gone" "$(others)" 0
check "its helper's child is gone too" "$(kill -0 "$(cat "$work/sleeper")" 2>/dev/null && echo alive || echo gone)" gone
check "the old one was logged" "$(grep -q 'logger.*ending stuck' "$work/calls" && echo yes)" yes
: >"$work/calls"
sleep 18
check "it switches nothing later" "$(cat "$work/calls") $(mode)" " night"

mkdir "$work/outer"
printf '#!/bin/sh\nsleep 7\n%s/bin/daynight day 2>/dev/null\necho "rc $?"\n' "$work" >"$work/outer/daynight"
chmod +x "$work/outer/daynight"
check "an older caller of the same name lives on" "$("$work/outer/daynight") $(mode)" "rc 0 day"
exit $fail
