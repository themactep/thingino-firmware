#!/bin/sh
# Host test of json-motor.cgi's query string (thingino-motors and timps):
# what each query turns into, as the arguments the motors and ptz_presets
# stand-ins receive, and that a value or key is never run as a command.
# Usage: SH='<busybox> sh' sh scripts/tests/test-motor-cgi.sh
# The CGI runs under $SH (default sh): it needs printf %b with \x, as BusyBox
# sh on the camera has and dash lacks; give SH='busybox sh' where sh is dash.
set -u
WT=$(cd "$(dirname "$0")/../.." && pwd)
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

mkdir "$T/bin"
for tool in motors ptz_presets; do
	cat >"$T/bin/$tool" <<EOF
#!/bin/sh
for a; do printf '[%s]' "\$a"; done >>"$T/calls"
printf '\n' >>"$T/calls"
[ "\$1" = -j ] && printf '{}'
exit 0
EOF
	chmod +x "$T/bin/$tool"
done
printf '#!/bin/sh\nexit 0\n' >"$T/bin/jct"
chmod +x "$T/bin/jct"
printf 'require_auth() { :; }\n' >"$T/auth.sh"
PATH="$T/bin:$PATH"

# run CGI QUERY: the first motors or ptz_presets call
run() {
	: >"$T/calls"
	QUERY_STRING=$2 REQUEST_METHOD=GET ${SH:-sh} "$1" >/dev/null 2>&1
	head -n 1 "$T/calls"
}

for pkg in thingino-motors/files/www/x timps/files/www/motors-ui; do
	sed "s#/var/www/x/auth.sh#$T/auth.sh#" "$WT/package/$pkg/json-motor.cgi" >"$T/cgi"
	p=${pkg%%/*}
	result "$p: a move" "$(run "$T/cgi" 'd=g&x=10&y=-20')" '[-d][g][-x][10][-y][-20]'
	result "$p: no query: a move by 0,0" "$(run "$T/cgi" '')" '[-d][g][-x][0][-y][0]'
	result "$p: status" "$(run "$T/cgi" 'd=j')" '[-j]'
	rm -f "$T/ran"
	# shellcheck disable=SC2016  # $IFS is for the CGI, not this shell
	result "$p: a command in a value is a value" "$(run "$T/cgi" 'd=g&x=1;touch$IFS'"$T/ran"'&y=2')" '[-d][g][-x][1;touch$IFS'"$T/ran"'][-y][2]'
	result "$p: ... and does not run" "$([ -e "$T/ran" ] && echo ran || echo not-run)" not-run
	result "$p: a key PATH is ignored" "$(run "$T/cgi" 'PATH=/nowhere&d=j')" '[-j]'
	result "$p: an unknown key is ignored" "$(run "$T/cgi" 'zz=1&d=r')" '[-r]'
	result "$p: a preset saved with a decoded name" "$(run "$T/cgi" 'd=ps&description=Preset+one%26%3B')" '[-a][-1][Preset one&;]'
	result "$p: an encoded backslash in a name" "$(run "$T/cgi" 'd=ps&description=a%5Cnb')" '[-a][-1][a\nb]'
	result "$p: a raw backslash in a name stays one" "$(run "$T/cgi" 'd=ps&description=a\nb+c')" '[-a][-1][a\nb c]'
	result "$p: a preset run" "$(run "$T/cgi" 'd=pr&n=3')" '[3]'
	result "$p: presets reordered" "$(run "$T/cgi" 'd=po&order=2%2C1%2C3')" '[-o][2,1,3]'
	result "$p: a preset updated" "$(run "$T/cgi" 'd=pu&n=2&description=Gate&x=100&y=50')" '[-a][2][Gate][100][50]'

	sed -n '/^urldecode() {/,/^}/p;/^read_query() {/,/^}/p' "$T/cgi" >"$T/fn.sh"
	result "$p: read_query is there" "$(grep -c '^read_query() {' "$T/fn.sh")" 1
	for start in +f -f; do
		got=$(QUERY_STRING='d=j' ${SH:-sh} -c ". '$T/fn.sh'; set $start; read_query || exit; case \$- in *f*) echo off ;; *) echo on ;; esac" 2>/dev/null)
		[ "$start" = -f ] && want=off || want=on
		result "$p: globbing $want before the query, $want after" "$got" "$want"
	done
done

echo "pass=$PASS fail=$FAIL"
[ "$FAIL" -eq 0 ]
