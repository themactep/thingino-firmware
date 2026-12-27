#!/bin/bash
# Host test of the raptor Playback page's json-playback-file.cgi: a recording
# or a range of it sent, one deleted, and what it must refuse, with stand-ins
# for raptorctl and pidof.
# Usage: bash scripts/tests/test-playback-file-cgi.sh ["shell command"]
#   the shell the script runs under, default dash; "busybox sh" is the camera's
# shellcheck disable=SC2015,SC2016,SC2086  # $SH is a command and its argument
set -uo pipefail
TREE=$(cd "$(dirname "$0")/../.." && pwd)
SH=${1:-dash}
CGI=$TREE/package/thingino-raptor/files/www/x/json-playback-file.cgi
LIB=${CGI%/*}/playback-lib.sh
[ -f "$CGI" ] && [ -f "$LIB" ] || { echo "no $CGI or $LIB"; exit 2; }
command -v "${SH%% *}" >/dev/null || { echo "${SH%% *} is not installed"; exit 2; }

W=$(mktemp -d) || exit 2
MEDIA=$(mktemp -d /dev/shm/playback-file-test.XXXXXX) || exit 2
trap 'rm -rf "${W:?}" "${MEDIA:?}"' EXIT
R=$MEDIA/raptor
mkdir -p "$W/bin"
export PATH="$W/bin:$PATH" ROOT="$R" W
printf 'require_auth() { [ -z "${DENY:-}" ] || { printf "Status: 401 Unauthorized\\r\\n\\r\\n"; exit 0; }; }\n' >"$W/auth.sh"
sed "s#/var/www/x/#$W/#" "$CGI" >"$W/cgi"
sed 's#^ALLOWED_ROOTS="/mnt/"$#ALLOWED_ROOTS="/dev/shm/"#' "$LIB" >"$W/playback-lib.sh"
grep -q '^ALLOWED_ROOTS="/dev/shm/"$' "$W/playback-lib.sh" && grep -q "$W/playback-lib.sh" "$W/cgi" || { echo "the test's sed needs a look"; exit 2; }
cat >"$W/bin/raptorctl" <<'STUB'
#!/bin/sh
case "$*" in
	"rmr status") [ -n "${DOWN:-}" ] || echo "{\"storage_path\":\"$ROOT\",\"file\":\"\"}" ;;
	"config get recording storage_path") echo "$ROOT" ;;
esac
STUB
printf '#!/bin/sh\ncat "$W/pid" 2>/dev/null\n' >"$W/bin/pidof"
chmod +x "$W/bin/raptorctl" "$W/bin/pidof"

pass=0 fail=0
ok() { # name got want
	if [ "$2" = "$3" ]; then pass=$((pass + 1)); else
		fail=$((fail + 1))
		printf 'FAIL: %s\n    got:  %s\n    want: %s\n' "$1" "$2" "$3"
	fi
}
run() { # method query body range
	printf %s "$3" >"$W/body"
	REQUEST_METHOD=$1 QUERY_STRING=$2 CONTENT_LENGTH=${#3} HTTP_RANGE=${4:-} $SH "$W/cgi" >"$W/raw" 2>"$W/err" <"$W/body"
	python3 -I -c 'import sys; d = open(sys.argv[1], "rb").read(); i = d.find(b"\r\n\r\n"); open(sys.argv[2], "wb").write(d[i + 4:]); open(sys.argv[3], "wb").write(d[:i].replace(b"\r", b"") + b"\n")' "$W/raw" "$W/out" "$W/head"
	ok "no error output for $1 ${2:0:50} ${3:0:50}" "$(cat "$W/err")" ""
}
status() { ok "$1" "$(sed -n 's/^Status: //p' "$W/head")" "$2"; }
head_has() { ok "$1" "$(grep -cxF -- "$2" "$W/head")" 1; }
get() { run GET "file=$1${3:-}" "" "${2:-}"; }
del() { run POST "" "action=delete&file=$1"; }
there() { if [ -e "$R/$1" ]; then echo there; else echo gone; fi; }
file() {
	mkdir -p "$R/${1%/*}"
	head -c "$2" /dev/urandom >"$R/$1"
}

D=2026-12-13
A=$D/17/17-00-00.mp4
file $A 200000

get ${A//\//%2F}
status "a whole file" "200 OK"
head_has "... its length" "Content-Length: 200000"
head_has "... ranges are taken" "Accept-Ranges: bytes"
head_has "... shown, not saved" 'Content-Disposition: inline; filename="2026-12-13_17_17-00-00.mp4"'
ok "... its bytes" "$(cmp "$R/$A" "$W/out" && echo same)" same
get $A "" "&dl=1"
head_has "a download" 'Content-Disposition: attachment; filename="2026-12-13_17_17-00-00.mp4"'
run HEAD "file=$A" ""
head_has "HEAD: the length" "Content-Length: 200000"
ok "... and no bytes" "$(stat -c %s "$W/out")" 0

range() { # name header from to
	get $A "$2"
	status "$1" "206 Partial Content"
	head_has "... the range" "Content-Range: bytes $3-$4/200000"
	head_has "... the length" "Content-Length: $(($4 - $3 + 1))"
	ok "... the bytes" "$(cmp <(tail -c +$(($3 + 1)) "$R/$A" 2>/dev/null | head -c $(($4 - $3 + 1))) "$W/out" && echo same)" same
}
range "a range" bytes=100-199 100 199
range "one byte" bytes=0-0 0 0
range "a range longer than a block, from inside one" bytes=65535-165535 65535 165535
range "an open range" bytes=199990- 199990 199999
range "the last bytes" bytes=-25 199975 199999
range "more last bytes than there are" bytes=-999999 0 199999
range "an end past the file" bytes=199000-999999 199000 199999
range "leading zeros are decimal" bytes=010-019 10 19
for r in bytes=200000- bytes=50-40 bytes=-0; do
	get $A "$r"
	status "nothing in $r" "416 Range Not Satisfiable"
	head_has "... the size" "Content-Range: bytes */200000"
done
for r in bytes=0-9,20-29 'bytes=$(id)-' bytes=1234567890123- bytes=- bytes=a-b lines=1-2 bytes=5; do
	get $A "$r"
	status "the whole file for $r" "200 OK"
	ok "... its bytes" "$(stat -c %s "$W/out")" 200000
done
run HEAD "file=$A" "" bytes=1-10
head_has "HEAD with a range" "Content-Length: 10"
ok "... and no bytes" "$(stat -c %s "$W/out")" 0
file $D/18/18-20-00.mp4 0
get $D/18/18-20-00.mp4
head_has "an empty file" "Content-Length: 0"
get $D/18/18-20-00.mp4 bytes=0-
status "a range of an empty file" "416 Range Not Satisfiable"
del $D/18/18-20-00.mp4

# Every name rmr gives, and nothing else
for f in $D/17-05-00.mp4 $D/17/17-05-00_sub.mp4 $D/17/17-05-00.1.mp4 $D/17/17-05-00_S.2.mp4 clips/$D/17-05-00.mp4 clips/$D/17/17-05-00.mp4 locked/$D/17/17-05-00.mp4; do
	file $f 10
	get $f
	status "sent: $f" "200 OK"
	del $f
	status "deleted: $f" "200 OK"
	ok "... it is gone" "$(there $f)" gone
done
# on a day of its own, which stays to the end
B=2026-12-15
file $B/17/17-00-00.mp4 10
echo secret >"$MEDIA/secret.mp4"
mkdir -p "$MEDIA/away" "$R/index" "$R/other/$B" "$R/$B/17/deep"
for f in "$MEDIA/away/17-00-00.mp4" "$R/index/$B.idx" "$R/index/17-00-00.mp4" "$R/other/$B/17-00-00.mp4" "$R/$B/17/deep/17-00-00.mp4" "$R/$B/17/17-00-00.txt" "$R/$B/note.mp4" "$R/$B/17/17-00-00-holiday.mp4" "$R/$B/17/17-00-00abc.mp4" "$R/$B/17/17-00-00.99.mp4" "$R/$B/17/17-00-00.0.mp4" "$R/$B/17/17-00-00_.mp4" "$R/$B/17/17-00-00_a.b.mp4" "$R/$B/17/17-00-00_.1.mp4"; do echo secret >"$f"; done
ln -s "$MEDIA/secret.mp4" "$R/$B/17/17-15-00.mp4"
ln -s "$MEDIA/away" "$R/2026-12-14"
for f in "" index/$B.idx index/17-00-00.mp4 other/$B/17-00-00.mp4 $B/17/deep/17-00-00.mp4 $B/17/17-00-00.txt $B/note.mp4 \
	$B/17/17-00-00-holiday.mp4 $B/17/17-00-00abc.mp4 $B/17/17-00-00.99.mp4 $B/17/17-00-00.0.mp4 $B/17/17-00-00_.mp4 $B/17/17-00-00_a.b.mp4 $B/17/17-00-00_.1.mp4 \
	$B/17/17-15-00.mp4 2026-12-14/17-00-00.mp4 ../secret.mp4 $B/../../secret.mp4 $B/17/../17/17-00-00.mp4 "$MEDIA/secret.mp4" \
	/$B/17/17-00-00.mp4 $B//17/17-00-00.mp4 $B/17 $B/17/17-09-00.mp4 "$B/17/17-00-00.mp4;id" "$B/17/*.mp4" "$B/17/17-00-0?.mp4" "$B%2F17%2F17-00-00%2Emp4"; do
	get "$f"
	status "not sent: $f" "404 Not Found"
	ok "... nothing of it" "$(grep -c secret "$W/out")" 0
	n=$(find "$MEDIA" | wc -l)
	del "$f"
	status "not deleted: $f" "404 Not Found"
	ok "... all is there" "$(find "$MEDIA" | wc -l)" "$n"
done

run GET "action=delete&file=$A" ""
ok "GET deletes nothing" "$(there $A)" there
run POST "action=delete&file=$A" "x=1"
status "nor does the address of a POST" "400 Bad Request"
run POST "" "action=save&file=$A"
status "an action it has not" "400 Bad Request"
run POST "" ""
status "an empty POST" "400 Bad Request"
run PUT "file=$A" ""
status "another method" "405 Method Not Allowed"
DENY=1 run GET "file=$A" ""
status "nothing without a login" "401 Unauthorized"
DENY=1 run POST "" "action=delete&file=$A"
status "... and nothing deleted" "401 Unauthorized"
ok "... the file is there" "$(there $A)" there

# A file rmr has open stays
exec 7<"$R/$A"
echo "999999 $$" >"$W/pid"
del $A
status "a file rmr has open" "409 Conflict"
ok "... it is there" "$(there $A)" there
get $A
status "... and is sent" "200 OK"
exec 7<&-

# The folders go with their last file
file $D/16/16-59-59.mp4 10
del $D/16/16-59-59.mp4
ok "an hour's folder goes with its last file" "$(there $D/16)" gone
ok "... the day's stays" "$(there $D)" there
file $D/17/17-01-00.mp4 10
del $A
ok "an hour's folder stays with a file in it" "$(there $D/17)" there
del $D/17/17-01-00.mp4
ok "the day's folder goes with its last file" "$(there $D)" gone
ok "... the storage stays" "$(there "")" there

# Where the storage is
file $A 10
ln -s "$R" "$MEDIA/link"
ROOT=$MEDIA/link get $A
status "a storage path that is a link under the roots" "200 OK"
exec 7<"$R/$A"
ROOT=$MEDIA/link del $A
status "... an open file is seen through it" "409 Conflict"
exec 7<&-
DOWN=1 get $A
status "rmr not running: the setting" "200 OK"
mkdir -p "$W/else/$D/17" && echo secret >"$W/else/$A"
ROOT=$W/else get $A
status "a storage path outside the roots" "403 Forbidden"
ln -s "$W/else" "$MEDIA/out"
ROOT=$MEDIA/out get $A
status "... or one that leads there" "403 Forbidden"

echo "$pass passed, $fail failed"
[ "$fail" = 0 ]
