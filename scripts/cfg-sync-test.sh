#!/bin/sh
# Test S00cfg-sync against fixtures. Runs on a camera (busybox sh and awk) and
# on a host. Writes only under its work dir.
#   scripts/cfg-sync-test.sh [path to S00cfg-sync] [work dir]

S=${1:-$(dirname "$0")/../package/thingino-raptor/files/S00cfg-sync}
W=${2:-/tmp/cfg-sync-test}
[ -r "$S" ] || {
	echo "usage: $0 [S00cfg-sync] [work dir]"
	exit 2
}
rm -rf "$W"
mkdir -p "$W/rom/etc" "$W/root/etc"
export CFG_SYNC_ROM="$W/rom" CFG_SYNC_ROOT="$W/root" CFG_SYNC_LOG="$W/log"
R="$W/rom/etc"
E="$W/root/etc"
pass=0
fail=0

ok() {
	if [ "$2" = 0 ]; then
		pass=$((pass + 1))
	else
		fail=$((fail + 1))
		echo "FAIL: $1"
	fi
}
is() { # name, got, want
	if [ "$2" = "$3" ]; then
		ok "$1" 0
	else
		ok "$1" 1
		echo "   got:  $2"
		echo "   want: $3"
	fi
}
sum() { md5sum <"$1" | cut -d' ' -f1; }
# check <name> <command...>: passes when the command succeeds
check() {
	name=$1
	shift
	if "$@"; then
		ok "$name" 0
	else
		ok "$name" 1
	fi
}
not() { ! "$@"; }
run() { sh "$S" "$1" >"$W/out" 2>&1; }

# ---------------------------------------------------------------- INI
cat >"$R/raptor.conf" <<'I'
# raptor.conf
top = 1
newtop = 2

[stream0]
# width of the stream
width = 1920
height = 1080
# a key the image now sets
bitrate = 4096

# leading comment of ircut
[ircut]
enabled = true
# the bank
pwm_irled = 1
;pwm_irled2 = 3

[onlycomments]
# nothing = here

[empty_in_saved]
gain = 5

[brandnew]
# explains alpha
alpha = 1

beta = two words
# trailing comment that belongs to what follows

[last]
z=26
I
cat >"$E/raptor.conf" <<'I'
# raptor.conf, saved
top = 9

[stream0]
# width of the stream
width=1280
height = 720
mine = yes

# leading comment of ircut
[ircut]
enabled = false
# pwm_irled = 7
irled_cmd = light ir850

[empty_in_saved]
# gain = 1

[private]
secret = keep me

[last]
z = 1
I
cp "$E/raptor.conf" "$W/saved.orig"
before=$(sum "$E/raptor.conf")

run check
is "ini check: file untouched" "$(sum "$E/raptor.conf")" "$before"
check "ini check: says what it would add" grep -q 'raptor.conf: would add' "$W/out"

: >"$W/log"
check "ini start: exit 0" run start
want='newtop, [stream0] bitrate, [ircut] pwm_irled, [empty_in_saved] gain, [brandnew] alpha, [brandnew] beta'
is "ini: the list of what was added" "$(sed -n 's/^.*raptor.conf: added //p' "$W/log")" "$want"

cat >"$W/want.conf" <<'I'
# raptor.conf, saved
top = 9
newtop = 2

[stream0]
# width of the stream
width=1280
height = 720
mine = yes
bitrate = 4096

# leading comment of ircut
[ircut]
enabled = false
# pwm_irled = 7
irled_cmd = light ir850
pwm_irled = 1

[empty_in_saved]
gain = 5
# gain = 1

[private]
secret = keep me

[last]
z = 1

[brandnew]
# explains alpha
alpha = 1

beta = two words
I
if diff "$W/want.conf" "$E/raptor.conf" >"$W/diff" 2>&1; then
	ok "ini: the merged file, line for line" 0
else
	ok "ini: the merged file, line for line" 1
	cat "$W/diff"
fi
# every saved line is still there, in order: taking the added lines out gives the original
grep -v -x -e 'newtop = 2' -e 'bitrate = 4096' -e 'pwm_irled = 1' -e 'gain = 5' "$E/raptor.conf" |
	sed -n '1,/^z = 1$/p' >"$W/stripped"
is "ini: saved lines untouched and in order" "$(sum "$W/stripped")" "$(sum "$W/saved.orig")"
check "ini: a section with no active key is not added" not grep -q 'onlycomments' "$E/raptor.conf"
check "ini: a new section's trailing comments are not taken" not grep -q 'trailing comment' "$E/raptor.conf"

after=$(sum "$E/raptor.conf")
: >"$W/log"
run start
is "ini: second run changes nothing" "$(sum "$E/raptor.conf")" "$after"
check "ini: second run logs nothing" [ ! -s "$W/log" ]

cp "$R/raptor.conf" "$E/raptor.conf"
run start
is "ini: saved equal to the image's is left alone" "$(sum "$E/raptor.conf")" "$(sum "$R/raptor.conf")"

# CRLF and no final newline in the saved file
printf '[stream0]\r\nwidth = 1\r\nheight = 2\r\nbitrate = 3' >"$E/raptor.conf"
printf '[stream0]\nwidth = 1920\nfps = 25\n' >"$R/raptor.conf"
run start
is "ini: CRLF keys are recognised, one key added" "$(grep -c . "$E/raptor.conf")" 5
check "ini: the added key" grep -q '^fps = 25$' "$E/raptor.conf"

rm -f "$E/raptor.conf"
run start
check "ini: no saved file, none made" [ ! -e "$E/raptor.conf" ]

# ---------------------------------------------------------------- other
check "stop: exit 0" sh "$S" stop
sh "$S" bogus >/dev/null 2>&1
is "unknown word: exit 1" "$?" 1
check "no work dir left in /tmp" [ -z "$(ls -d /tmp/cfg-sync.?????? 2>/dev/null)" ]

echo "cfg-sync: $pass pass, $fail fail"
[ "$fail" = 0 ]
