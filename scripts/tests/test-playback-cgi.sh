#!/bin/bash
# Host test of the raptor Playback page's json-playback.cgi: a day's files and
# events from rmr's catalog, checked against the folders, with a stand-in for
# raptorctl.
# Usage: bash scripts/tests/test-playback-cgi.sh ["shell command"]
#   the shell the script runs under, default dash; "busybox sh" is the camera's
# shellcheck disable=SC2086,SC2015,SC2016  # $SH is a command and its argument
set -uo pipefail
TREE=$(cd "$(dirname "$0")/../.." && pwd)
SH=${1:-dash}
CGI=$TREE/package/thingino-raptor/files/www/x/json-playback.cgi
[ -f "$CGI" ] || { echo "no $CGI"; exit 2; }
command -v "${SH%% *}" >/dev/null || { echo "${SH%% *} is not installed"; exit 2; }

W=$(mktemp -d)
MEDIA=$(mktemp -d /dev/shm/playback-test.XXXXXX)
trap 'rm -rf "$W" "$MEDIA"' EXIT
R=$MEDIA/raptor
mkdir -p "$W/bin" "$R/index"
export PATH="$W/bin:$PATH" TZ=EST5EDT,M3.2.0,M11.1.0 STATUS="$W/status" ROOT="$R"

printf 'require_auth() { :; }\n' >"$W/auth.sh"
LIB=${CGI%/*}/playback-lib.sh
sed -e "s#/var/www/x/#$W/#" -e "s#/etc/timezone#$W/timezone#g" "$CGI" >"$W/cgi"
sed 's#^ALLOWED_ROOTS=.*#ALLOWED_ROOTS="/mnt/ /dev/shm/"#' "$LIB" >"$W/playback-lib.sh"
grep -q '^ALLOWED_ROOTS="/mnt/"$' "$LIB" || { echo "the CGI serves another root than /mnt/: is that meant?"; exit 2; }
grep -q '/dev/shm/' "$W/playback-lib.sh" && grep -q "$W/playback-lib.sh" "$W/cgi" && grep -q "$W/timezone" "$W/cgi" || { echo "the test's sed needs a look"; exit 2; }
cat >"$W/bin/raptorctl" <<'STUB'
#!/bin/sh
case "$*" in
	"rmr status") cat "$STATUS" 2>/dev/null ;;
	"rmd status") cat "$STATUS.rmd" 2>/dev/null ;;
	"config get recording storage_path") echo "$ROOT" ;;
esac
STUB
chmod +x "$W/bin/raptorctl"
echo America/New_York >"$W/timezone"

pass=0 fail=0
ok() {
	if [ "$2" = 0 ]; then pass=$((pass + 1)); else
		fail=$((fail + 1))
		echo "FAIL: $1"
		sed 's/^/    /' "$W/out" | head -30
	fi
}
get() { # query
	QUERY_STRING=$1 REQUEST_METHOD=${2:-GET} $SH "$W/cgi" >"$W/out" 2>"$W/err"
	[ ! -s "$W/err" ] || cat "$W/err" >>"$W/out"
}
has() { grep -qxF -- "$1" "$W/out"; ok "$2" $?; }
hasnt() { ! grep -qF -- "$1" "$W/out"; ok "$2" $?; }
file() { # path bytes
	mkdir -p "$(dirname "$R/$1")"
	head -c "$2" /dev/zero >"$R/$1"
}

D=2026-12-13
T=1797138000 # its midnight in New York
us() { echo "$((T + $1))000000"; }

get ""
has "storage ok" "an empty root answers"
has days "an empty root has no days"
has "day $(date +%F) $(date -d "$(date +%F) 00:00:00" +%s) $(date -d "$(date -d tomorrow +%F) 00:00:00" +%s)" "no recording: today"
has end "an empty root's answer is whole"

file $D/00/00-05-00.mp4 100
file $D/00/00-10-00_S.mp4 200
file clips/$D/00/00-06-00.mp4 300
file locked/$D/00/00-00-00.mp4 400
file $D/00/00-15-00.mp4 500
touch -d "@$((T + 1100))" "$R/$D/00/00-15-00.mp4"
file $D/00/00-20-00.mp4 600
touch -d "@$((T + 1216))" "$R/$D/00/00-20-00.mp4"
file $D/00/notes.mp4 700
file 2026-12-12/23/23-58-00.mp4 800
file 2026-12-12/23/23-50-00.mp4 900
file "$D/00/00-30-00_a b.mp4" 10
ln -s /etc/passwd "$R/$D/00/00-40-00.mp4"
ln -s /etc "$R/2026-12-01"
{
	echo "$(us 300) 300000000 100 segment sub - $D/00/00-05-00.mp4"
	echo "$(us 300) 300000000 100 segment main - $D/00/00-05-00.mp4"
	echo "$(us 600) 300000000 200 segment sub S $D/00/00-10-00_S.mp4"
	echo "$(us 360) 20000000 300 clip main - clips/$D/00/00-06-00.mp4"
	echo "$(us 0) 300000000 400 segment main - $D/00/00-00-00.mp4"
	echo "$(us 0) 300000000 400 segment main - locked/$D/00/00-00-00.mp4"
	echo "$(us 900) 300000000 500 segment main - ../$D/00/00-15-00.mp4"
	echo "$(us 900) 300000000 500 segment main - /etc/passwd"
	echo "$(us 2400) 300000000 500 segment main - $D/00/00-40-00.mp4"
	echo "$(us 305) 12000000 motion sub 62 step=2000 s=0,12,62"
	echo "$(us 310) 9500000 alert sub 91 class=person zone=front%20door n=2"
	echo "$(us 320) 3000000 sound main -18"
	echo "$(us 320) x sound main -19"
	echo "$(us 330) 3000000 Loud main 1"
	echo "$(us 340) 3000000 later main 7 key=1"
	printf '%s' "$(us 350) 3000000 sound main -1"
} >"$R/index/$D.idx"
{
	echo "$(us -600) 300000000 900 segment main - 2026-12-12/23/23-50-00.mp4"
	echo "$(us -120) 300000000 800 segment main - 2026-12-12/23/23-58-00.mp4"
	echo "$(us -100) 300000000 800 segment main - 2026-12-12/23/23-59-00.mp4"
	echo "$(us -5) 10000000 sound main -30"
} >"$R/index/2026-12-12.idx"
printf '{"recording":true,"storage_path":"%s","file":"%s/%s/00/00-20-00.mp4","tracks":[{"ring":"main","file":"%s/%s/00/00-20-00.mp4","clip":""}]}\n' \
	"$R" "$R" "$D" "$R" "$D" >"$W/status"

get ""
has "day $D $T $((T + 86400))" "without a day: the latest one"
get day=$D
has "days 2026-12-12 $D" "the days with a folder, a linked one left out"
has "zone America/New_York" "the zone's name"
has "$(us 300) 300000000 100 segment main - $D/00/00-05-00.mp4" "a file's line"
hasnt "segment sub - $D/00/00-05-00" "of two lines with one path the later holds"
has "$(us 600) 300000000 200 segment sub S $D/00/00-10-00_S.mp4" "a tagged track's file"
has "$(us 360) 20000000 300 clip main - clips/$D/00/00-06-00.mp4" "a clip"
has "$(us 0) 300000000 400 segment main - locked/$D/00/00-00-00.mp4" "a locked file at its new path"
hasnt " $D/00/00-00-00.mp4" "a line whose file is gone"
hasnt .. "a path out of the root"
hasnt passwd "an absolute path"
hasnt 00-40-00 "a link is not a recording"
hasnt notes.mp4 "a file rmr does not name so"
hasnt "a b" "a name with a space"
has "plain 500 $D/00/00-15-00.mp4 $((T + 1100))" "a file with no line, and its last write"
has "open 600 $D/00/00-20-00.mp4 $((T + 1216))" "the file rmr writes, and when it last did"
hasnt stalled "a recorder that says nothing of its storage"
cp "$W/status" "$W/status.was"
sed 's/"recording":true,/&"stalled":true,/' "$W/status.was" >"$W/status"
get day=$D
has stalled "storage that takes nothing"
has "open 600 $D/00/00-20-00.mp4 $((T + 1216))" "the file it cut short"
sed -e 's/"recording":true,/&"stalled":false,/' -e 's/"clip":""/&,"stalled":true/' "$W/status.was" >"$W/status"
get day=$D
hasnt stalled "one track of a recorder that writes"
cp "$W/status.was" "$W/status"
get day=$D
hasnt "plain 600" "the open file is not a plain one too"
has "$(us -120) 300000000 800 segment main - 2026-12-12/23/23-58-00.mp4" "a file that reaches over midnight"
hasnt 23-50-00 "one that ended before it"
hasnt 23-59-00 "a gone one of the day before"
has "$(us 305) 12000000 motion sub 62 step=2000 s=0,12,62" "motion with its extras"
has "$(us 310) 9500000 alert sub 91 class=person zone=front%20door n=2" "an alert"
has "$(us 320) 3000000 sound main -18" "sound"
has "$(us -5) 10000000 sound main -30" "an event over midnight"
has "$(us 340) 3000000 later main 7 key=1" "an event not known here is passed on"
hasnt "sound main -19" "an event with a bad length"
hasnt Loud "a word that is no event"
hasnt "$(us 350)" "a torn last line"
grep -c '^end$' "$W/out" | grep -qx 1 && tail -n 1 "$W/out" | grep -qx end
ok "the answer ends with end" $?

get day=2026-12-12
hasnt "$D/00/" "the day before lists its own files only"
has "$(us -120) 300000000 800 segment main - 2026-12-12/23/23-58-00.mp4" "the file over midnight is in both days"
get day=2026-03-08
has "day 2026-03-08 1772946000 1773028800" "a day of 23 hours"
get day=2026-11-01
has "day 2026-11-01 1793505600 1793595600" "a day of 25 hours"
for q in day=2026-13-01 day=2026-02-30 day=../../etc 'day=$(id)' day=; do
	get "$q"
	grep -q '^Status: 400' "$W/out"
	ok "refused: $q" $?
done
get day=$D HEAD
hasnt storage "HEAD has no body"
get day=$D POST
grep -q '^Status: 405' "$W/out"
ok "POST is refused" $?

# The stream of what is new: run for some seconds beside what changes
I=$R/index/$D.idx
follow() { # bytes seconds
	QUERY_STRING="day=$D&watch=$1" REQUEST_METHOD=GET timeout "$2" $SH "$W/cgi" >"$W/out" 2>&1 &
}
[ -z "$(tail -c 1 "$I")" ] || echo >>"$I"
get day=$D
at=$(stat -c %s "$I")
has "at $at" "the list says how long the catalog file is"
echo '{"status":"ok","state":"idle"}' >"$W/status.rmd"
follow "$at" 9
sleep 2.5
{
	echo "$(us 1200) 300000000 600 segment main - $D/00/00-20-00.mp4"
	echo "$(us 1210) 5000000 alert main 80 class=person"
	echo "$(us 1210) 5000000 600 segment main - ../../etc/passwd"
	printf '%s 1 motion main 5\revent: x\n' "$(us 1211)"
} >>"$I"
echo '{"status":"ok","state":"active"}' >"$W/status.rmd"
sleep 2.5
printf '%s' "$(us 1300) 5000000 sound main -9" >>"$I"
wait
has "Content-Type: text/event-stream$(printf '\r')" "a stream"
has "data: storage ok" "the storage"
has "data: at $at" "from where the list ended"
has "data: open 600 $D/00/00-20-00.mp4 $((T + 1216))" "the file rmr writes, in the stream"
has "data: today $(date +%F)" "the camera's day"
has "data: active" "something is in view"
has "data: $(us 1200) 300000000 600 segment main - $D/00/00-20-00.mp4" "a new file's line"
has "data: $(us 1210) 5000000 alert main 80 class=person" "a new event's line"
hasnt passwd "a new line with a path out of the root"
hasnt "event: x" "a line that would end the stream's own"
hasnt "sound main -9" "a line that is not whole yet"
hasnt "$(us 300)" "what the list had is not sent again"
grep -c "alert main 80" "$W/out" | grep -qx 1
ok "a line is sent once" $?
echo >>"$I"
follow 99999 4
wait
has "data: again" "a catalog that got shorter"
for q in "day=$D&watch=x" "day=$D&watch=" "watch=5" "day=$D&watch=99999999999"; do
	QUERY_STRING=$q REQUEST_METHOD=GET timeout 3 $SH "$W/cgi" >"$W/out" 2>&1
	grep -q '^Status: 400' "$W/out"
	ok "$q is refused" $?
done
start=$(date +%s)
(QUERY_STRING="day=$D&watch=0" REQUEST_METHOD=GET timeout 30 $SH "$W/cgi" 2>/dev/null) | head -n 3 >"$W/out"
took=$(($(date +%s) - start))
[ "$took" -lt 12 ] && gone=0 || gone=1
ok "it ends when the browser is gone" $gone

# folders whose names are no days, and clips in a folder that is a link
mkdir "$R/2026-19-39" "$R/2027-02-30"
mkdir -p "$MEDIA/clips-away/$D/00"
echo x >"$MEDIA/clips-away/$D/00/00-07-00.mp4"
mv "$R/clips" "$R/clips.was"
ln -s "$MEDIA/clips-away" "$R/clips"
get ""
has "day $D $T $((T + 86400))" "names that are no days: the latest that is one"
has "today $(date +%F)" "the camera's day, in the list"
hasnt 00-07-00 "a clip in a linked folder"
get day=2027-02-30
grep -q '^Status: 400' "$W/out"
ok "a day that is none" $?
rm "$R/clips"
mv "$R/clips.was" "$R/clips"
rmdir "$R/2026-19-39" "$R/2027-02-30"

# a day with no midnight: musl's mktime goes back to 23:00, as this date does
real=$(command -v date)
cat >"$W/bin/date" <<STUB
#!/bin/sh
[ "\$*" = "-d 2026-09-06 00:00:00 +%s" ] && echo 1788663600 && exit
exec $real "\$@"
STUB
chmod +x "$W/bin/date"
zone="<-04>4<-03>,M9.1.6/24,M4.1.6/24"
TZ=$zone get day=2026-09-06
has "day 2026-09-06 1788667200 1788750000" "a day that begins at 01:00"
TZ=$zone get day=2026-09-05
has "day 2026-09-05 1788580800 1788667200" "the day before it"
rm "$W/bin/date"

rm "$W/status" "$R/index/$D.idx"
get day=$D
has "plain 600 $D/00/00-20-00.mp4 $((T + 1216))" "no rmr, no day file: every file is listed"
rm -rf "$R/index"
ln -s /etc "$R/index"
get day=$D
has end "a linked index is not read"
rm -rf "$R"
get day=$D
has "storage none" "no folder"
mkdir -p "$W/else/raptor"
ln -s "$W/else/raptor" "$R"
get day=$D
grep -q '^Status: 403' "$W/out"
ok "a root that leads elsewhere" $?
ROOT=/etc get day=$D
grep -q '^Status: 403' "$W/out"
ok "a root outside /mnt/" $?

echo "$pass passed, $fail failed ($SH)"
[ "$fail" = 0 ]
