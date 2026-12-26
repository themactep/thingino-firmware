#!/bin/sh
# Host test of json-motor.cgi's query string (thingino-motors v2, its legacy
# copy and timps, which speak the old single-letter CLI):
# what each query turns into, as the arguments the motors and ptz_presets
# stand-ins receive, that a value or key is never run as a command, and that
# preset replies are valid JSON with preset names and store output escaped.
# Usage: SH='<busybox> sh' sh scripts/tests/test-motor-cgi.sh
# The CGI runs under $SH (default sh): it needs printf %b with \x, as BusyBox
# sh on the camera has and dash lacks; give SH='busybox sh' where sh is dash.
# The reply checks need python3 on the host.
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
case "\$1\$2" in
	-j|status--json) printf '{}' ;;
	*) printf 'done "q" \\\\ ok\n' ;;
	esac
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

# fetch CGI QUERY: run it, leave the reply body in $T/out
fetch() {
	: >"$T/calls"
	QUERY_STRING=$2 REQUEST_METHOD=GET ${SH:-sh} "$1" >"$T/raw" 2>/dev/null
	tr -d '\r' <"$T/raw" | sed -n '/^$/,$p' | sed '1d' >"$T/out"
}

# jget PATH: value at a dotted path in $T/out, or INVALID when it does not parse
jget() {
	python3 -c 'import json, sys
try:
    v = json.load(open(sys.argv[1]))
    for k in sys.argv[2].split("."):
        v = v[int(k)] if isinstance(v, list) else v[k]
    sys.stdout.write(str(v))
except Exception:
    sys.exit(1)' "$T/out" "$1" 2>/dev/null || echo INVALID
}

for pkg in thingino-motors/files/www/x thingino-motors/legacy/files/www/x timps/files/www/motors-ui; do
	sed "s#/var/www/x/auth.sh#$T/auth.sh#" "$WT/package/$pkg/json-motor.cgi" >"$T/cgi"
	case "$pkg" in
		thingino-motors/files/*) p=thingino-motors ;;
		thingino-motors/legacy/*) p=thingino-motors/legacy ;;
		*) p=${pkg%%/*} ;;
	esac
	if [ "$pkg" = thingino-motors/files/www/x ]; then
		w_move='[move][10][-20]'
		w_move0='[move][0][0]'
		w_status='[status][--json]'
		# shellcheck disable=SC2016 # the literal $IFS is the injection under test
		w_inj='[move][1;touch$IFS'"$T/ran"'][2]'
		w_stop='[calibrate]'
		w_save='[preset][save][-1][Preset one&;]'
		w_save2='[preset][save][-1][a\nb]'
		w_save3='[preset][save][-1][a\nb c]'
		w_run='[preset][goto][3]'
		w_ord='[preset][order][2,1,3]'
		w_upd='[preset][save][2][Gate][100][50]'
		w_cont='[continuous][-1][1][--lease][400]'
	else
		w_move='[-d][g][-x][10][-y][-20]'
		w_move0='[-d][g][-x][0][-y][0]'
		w_status='[-j]'
		# shellcheck disable=SC2016 # the literal $IFS is the injection under test
		w_inj='[-d][g][-x][1;touch$IFS'"$T/ran"'][-y][2]'
		w_stop='[-r]'
		w_save='[-a][-1][Preset one&;]'
		w_save2='[-a][-1][a\nb]'
		w_save3='[-a][-1][a\nb c]'
		w_run='[3]'
		w_ord='[-o][2,1,3]'
		w_upd='[-a][2][Gate][100][50]'
		w_cont=
	fi
	result "$p: a move" "$(run "$T/cgi" 'd=g&x=10&y=-20')" "$w_move"
	result "$p: no query: a move by 0,0" "$(run "$T/cgi" '')" "$w_move0"
	result "$p: status" "$(run "$T/cgi" 'd=j')" "$w_status"
	rm -f "$T/ran"
	# shellcheck disable=SC2016  # $IFS is for the CGI, not this shell
	result "$p: a command in a value is a value" "$(run "$T/cgi" 'd=g&x=1;touch$IFS'"$T/ran"'&y=2')" "$w_inj"
	result "$p: ... and does not run" "$([ -e "$T/ran" ] && echo ran || echo not-run)" not-run
	result "$p: a key PATH is ignored" "$(run "$T/cgi" 'PATH=/nowhere&d=j')" "$w_status"
	result "$p: an unknown key is ignored" "$(run "$T/cgi" 'zz=1&d=r')" "$w_stop"
	result "$p: a preset saved with a decoded name" "$(run "$T/cgi" 'd=ps&description=Preset+one%26%3B')" "$w_save"
	result "$p: an encoded backslash in a name" "$(run "$T/cgi" 'd=ps&description=a%5Cnb')" "$w_save2"
	result "$p: a raw backslash in a name stays one" "$(run "$T/cgi" 'd=ps&description=a\nb+c')" "$w_save3"
	result "$p: a preset run" "$(run "$T/cgi" 'd=pr&n=3')" "$w_run"
	result "$p: presets reordered" "$(run "$T/cgi" 'd=po&order=2%2C1%2C3')" "$w_ord"
	result "$p: a preset updated" "$(run "$T/cgi" 'd=pu&n=2&description=Gate&x=100&y=50')" "$w_upd"
	[ -n "$w_cont" ] && result "$p: a held move with a lease" "$(run "$T/cgi" 'd=c&x=-1&y=1&l=400')" "$w_cont"

	# Preset replies stay valid JSON when a value needs escaping.
	fetch "$T/cgi" 'd=pd&n=3%22x%5Cy'
	result "$p: pd escapes a quote and backslash in n" "$(jget message.status)" 'preset 3"x\y deleted'
	fetch "$T/cgi" 'd=ps&description=a%22b%5Cc'
	result "$p: ps escapes the store output" "$(jget message.status)" 'done "q" \ ok'
	fetch "$T/cgi" 'd=po&order=2%2C1%2C3'
	[ "$(jget message)" = INVALID ] && po=invalid || po=valid
	result "$p: po reply parses" "$po" valid
	# Leading zeros are not JSON numbers; pu refuses them before the store.
	fetch "$T/cgi" 'd=pu&n=2&description=Gate&x=0900&y=50'
	result "$p: leading-zero x is not sent to the store" "$(cat "$T/calls")" ''
	result "$p: ... and is refused as preset-x-invalid" "$(jget error.message)" 'preset-x-invalid'
	fetch "$T/cgi" 'd=pu&n=2&description=Gate&x=100&y=050'
	result "$p: leading-zero y is not sent to the store" "$(cat "$T/calls")" ''
	result "$p: ... and is refused as preset-y-invalid" "$(jget error.message)" 'preset-y-invalid'
	fetch "$T/cgi" 'd=pu&n=02&description=Gate&x=100&y=50'
	result "$p: leading-zero n is not sent to the store" "$(cat "$T/calls")" ''
	result "$p: ... and is refused as preset-number-invalid" "$(jget error.message)" 'preset-number-invalid'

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
