#!/bin/bash
# Host test of the raptor Playback page's json-scrub.cgi: pieces of recordings
# in one answer, and what it must refuse, with a stand-in for raptorctl.
# Usage: bash scripts/tests/test-scrub-cgi.sh ["shell command"]
#   the shell the script runs under, default dash; "busybox sh" is the camera's
# shellcheck disable=SC2015,SC2016,SC2086  # text that is not to be expanded; $SH is a command and its argument
set -uo pipefail
TREE=$(cd "$(dirname "$0")/../.." && pwd)
SH=${1:-dash}
CGI=$TREE/package/thingino-raptor/files/www/x/json-scrub.cgi
[ -f "$CGI" ] || { echo "no $CGI"; exit 2; }
command -v "${SH%% *}" >/dev/null || { echo "${SH%% *} is not installed"; exit 2; }

W=$(mktemp -d)
MEDIA=$(mktemp -d /dev/shm/scrub-test.XXXXXX)
trap 'rm -rf "$W" "$MEDIA"' EXIT
R=$MEDIA/raptor
mkdir -p "$W/bin" "$R/2026-12-13/00" "$R/locked/2026-12-13" "$R/index"
export PATH="$W/bin:$PATH" R
printf 'require_auth() { [ -z "${DENY:-}" ] || { echo denied; exit 0; }; }\n' >"$W/auth.sh"
sed 's#^ALLOWED_ROOTS="/mnt/"$#ALLOWED_ROOTS="/dev/shm/"#' "${CGI%/*}/playback-lib.sh" >"$W/playback-lib.sh"
sed -e "s#/var/www/x/#$W/#" \
	-e "s#/proc/meminfo#$W/meminfo#; s#/tmp/.json-scrub#$W/lock#g" "$CGI" >"$W/cgi"
echo 'MemAvailable:      11000 kB' >"$W/meminfo"
grep -q '^ALLOWED_ROOTS="/dev/shm/"$' "$W/playback-lib.sh" && grep -q "$W/playback-lib.sh" "$W/cgi" || { echo "the test's sed needs a look"; exit 2; }
cat >"$W/bin/raptorctl" <<'STUB'
#!/bin/sh
[ "$*" = "rmr status" ] && [ -z "${DOWN:-}" ] && echo "{\"mode\":\"continuous\",\"storage_path\":\"$R\",\"file\":\"\"}"
[ "$*" = "config get recording storage_path" ] && echo "$R"
STUB
chmod +x "$W/bin/raptorctl"

A=2026-12-13/00/00-05-00.mp4
S=2026-12-13/00/00-05-00_sub.mp4
head -c 300000 /dev/urandom >"$R/$A"
head -c 1000 /dev/urandom >"$R/$S"
cp "$R/$S" "$R/locked/2026-12-13/00-10-00.mp4"
echo secret >"$MEDIA/secret.mp4"
echo secret >"$R/index/x.mp4"
ln -s "$MEDIA/secret.mp4" "$R/2026-12-13/00/00-15-00.mp4"
mkdir -p "$MEDIA/away" && echo secret >"$MEDIA/away/00-20-00.mp4"
ln -s "$MEDIA/away" "$R/2026-12-14"

pass=0 fail=0
ok() {
	if [ "$2" = 0 ]; then pass=$((pass + 1)); else
		fail=$((fail + 1))
		echo "FAIL: $1"
		head -c 300 "$W/out" | cat -v
	fi
}
get() {
	QUERY_STRING=$1 REQUEST_METHOD=${2:-GET} $SH "$W/cgi" >"$W/raw" 2>"$W/err"
	# the body, after the empty line
	python3 -I -c 'import sys; d = open(sys.argv[1], "rb").read(); i = d.index(b"\r\n\r\n"); open(sys.argv[2], "wb").write(d[i + 4:]); open(sys.argv[3], "wb").write(d[:i])' "$W/raw" "$W/out" "$W/head"
	[ ! -s "$W/err" ]
	ok "no error output for ${1:0:60}" $?
}
same() { [ "$1" = "$2" ]; }
want() { cmp -s "$W/want" "$W/out"; ok "$1" $?; }
piece() { # path offset length
	echo "$3"
	tail -c +$(($2 + 1)) "$R/$1" | head -c "$3"
}

get "$A:0-100"; piece $A 0 100 >"$W/want"; want "one piece"

# At most two at a time, and none with little memory
refused() { grep -q '^Status: 503' "$W/head" && [ ! -s "$W/out" ]; }
exec 5>"$W/lock.1" 6>"$W/lock.2"
flock -n 5
get "$A:0-100" 5>&- 6>&-; piece $A 0 100 >"$W/want"; want "a second one runs"
flock -n 6
get "$A:0-100" 5>&- 6>&-; refused; ok "a third is refused" $?
exec 5>&- 6>&-
get "$A:0-100"; want "and runs when the others are done"
echo 'MemAvailable:       8191 kB' >"$W/meminfo"
get "$A:0-100"; refused; ok "refused with little memory" $?
echo 'MemAvailable:       8192 kB' >"$W/meminfo"
get "$A:0-100"; want "runs with just enough"
# a 3.10 kernel has no MemAvailable
printf '%s kB\n' 'MemTotal: 95864' 'MemFree: 1800' 'Buffers: 400' 'Cached: 6991' 'SwapCached: 9000' 'Shmem: 1000' 'Slab: 9000' >"$W/meminfo"
get "$A:0-100"; refused; ok "refused with little memory on an old kernel" $?
printf '%s kB\n' 'MemTotal: 95864' 'MemFree: 1800' 'Buffers: 400' 'Cached: 6992' 'SwapCached: 0' 'Shmem: 1000' 'Slab: 0' >"$W/meminfo"
get "$A:0-100"; want "runs with just enough on an old kernel"
echo 'MemAvailable:      11000 kB' >"$W/meminfo"
# The card does not give a piece: nothing after it, so nothing is out of step
printf '#!/bin/sh\ncase "$*" in *skip=7\ *) exit 1 ;; esac\nexec %s "$@"\n' "$(command -v dd)" >"$W/bin/dd"
chmod +x "$W/bin/dd"
get "$A:0-9,7-20,0-5"; { piece $A 0 9; echo 20; } >"$W/want"; want "the answer ends at a piece that cannot be read"
rm "$W/bin/dd"
get "$A:70001-131072,5-1;$S:0-1000;locked/2026-12-13/00-10-00.mp4:10-20"
{ piece $A 70001 131072; piece $A 5 1; piece $S 0 1000; piece $S 10 20; } >"$W/want"; want "pieces of three files, in order"
DOWN=1 get "$A:0-9"; piece $A 0 9 >"$W/want"; want "rmr is not running: the setting's folder"
get "$A:299999-1;$A:299999-2;$A:300000-1"; { piece $A 299999 1; echo 0; echo 0; } >"$W/want"; want "nothing past the end"
get "2026-12-13/00/09-09-09.mp4:0-5;$S:0-5"; { echo 0; piece $S 0 5; } >"$W/want"; want "a file that is gone leaves its place"
get "$S:0-0,-5,5-,x-y,01-5,0-1048577,12345678901-5,0-5"; { for _ in 1 2 3 4 5 6 7; do echo 0; done; piece $S 0 5; } >"$W/want"; want "what is not a place"
for p in 2026-12-13/00/00-15-00.mp4 2026-12-14/00-20-00.mp4 index/x.mp4 secret.mp4 /etc/passwd "$R/$A" 2026-12-13/00; do
	get "$p:0-3"; echo 0 >"$W/want"; want "refused: $p"
done
q=$S:0-1; for _ in $(seq 60); do q=$q,0-1; done
get "$q"; same "$(stat -c %s "$W/out")" 144; ok "48 pieces at the most" $?
for q in "" "../x.mp4:0-3" "2026-12-13//x.mp4:0-3" 'a$(id):0-1' "a b:0-1" "%2e%2e/x:0-1"; do
	get "$q"; grep -q '^Status: 400' "$W/head"; ok "400 for '$q'" $?
done
get "$S:0-1" POST; grep -q '^Status: 405' "$W/head"; ok "GET only" $?
DENY=1 QUERY_STRING="$S:0-5" $SH "$W/cgi" >"$W/out" 2>&1; same "$(cat "$W/out")" denied; ok "signed in only" $?

echo "$pass passed, $fail failed ($SH)"
[ "$fail" = 0 ]
