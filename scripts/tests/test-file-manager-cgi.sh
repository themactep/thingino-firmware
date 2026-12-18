#!/bin/sh
# Host test of tool-file-manager.cgi Content-Disposition headers. The response
# filename is basename() of a query parameter, so a space, a quote or CR/LF in
# the name must not produce a malformed header or inject one.
# Usage: sh scripts/tests/test-file-manager-cgi.sh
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

printf 'require_auth() { :; }\n' >"$T/auth.sh"
sed "s#/var/www/x/auth.sh#$T/auth.sh#" "$WT/package/thingino-webui/files/www/x/tool-file-manager.cgi" >"$T/cgi"
mkdir "$T/files"

# header_valid OUTFILE: exactly one Content-Disposition header, emitted in the
# header block, with a well-formed filename parameter (quoted-string or token).
header_valid() {
	awk '
	BEGIN { cd = 0; bad = 0; inhead = 1 }
	{
		line = $0
		sub(/\r$/, "", line)
	}
	line == "" { inhead = 0; next }
	!inhead { next }
	/^Content-Disposition:/ {
		cd++
		val = substr(line, index(line, "filename=") + 9)
		if (substr(val, 1, 1) == "\"") {
			if (length(val) < 2 || substr(val, length(val), 1) != "\"") bad = 1
			inner = substr(val, 2, length(val) - 2)
			gsub(/\\"/, "", inner)
			gsub(/\\\\/, "", inner)
			if (index(inner, "\"") > 0) bad = 1
		} else if (val ~ /[ "\\]/ || val == "") {
			bad = 1
		}
	}
	END { if (cd != 1 || bad) exit 1 }
	' "$1"
}

check() {
	# check LABEL MODE PATH EXPECT, where MODE is play, play206 or dl and
	# EXPECT is the exact filename parameter for a plain name, or empty to
	# require only a syntactically valid header.
	out="$T/out"
	case "$2" in
		play) QUERY_STRING="play=$3" ${SH:-sh} "$T/cgi" </dev/null >"$out" 2>/dev/null ;;
		play206) QUERY_STRING="play=$3" HTTP_RANGE=bytes=0-3 ${SH:-sh} "$T/cgi" </dev/null >"$out" 2>/dev/null ;;
		dl) QUERY_STRING="dl=$3" ${SH:-sh} "$T/cgi" </dev/null >"$out" 2>/dev/null ;;
	esac
	result "$1: well-formed header" "$(header_valid "$out" && echo yes || echo no)" yes
	result "$1: no injected header" "$(grep -c '^Injected:' "$out")" 0
	[ -z "$4" ] || result "$1: filename parameter" "$(grep -a '^Content-Disposition:' "$out" | tr -d '\r')" "$4"
}

name=$(printf 'x\r\nInjected: yes')
for path in "$T/files/plain.mp4" "$T/files/my clip.mp4" "$T/files/a\"b.mp4" "$T/files/$name"; do
	[ -e "$path" ] || : >"$path"
done

check "play plain" play "$T/files/plain.mp4" 'Content-Disposition: inline; filename="plain.mp4"'
check "play spaces" play "$T/files/my clip.mp4" 'Content-Disposition: inline; filename="my clip.mp4"'
check "play quote" play "$T/files/a\"b.mp4" ''
check "play CRLF" play "$T/files/$name" ''
check "range plain" play206 "$T/files/plain.mp4" 'Content-Disposition: inline; filename="plain.mp4"'
check "range spaces" play206 "$T/files/my clip.mp4" 'Content-Disposition: inline; filename="my clip.mp4"'
check "range quote" play206 "$T/files/a\"b.mp4" ''
check "range CRLF" play206 "$T/files/$name" ''
check "dl plain" dl "$T/files/plain.mp4" 'Content-Disposition: attachment; filename="plain.mp4"'
check "dl spaces" dl "$T/files/my clip.mp4" 'Content-Disposition: attachment; filename="my clip.mp4"'
check "dl quote" dl "$T/files/a\"b.mp4" ''
check "dl CRLF" dl "$T/files/$name" ''

echo "pass=$PASS fail=$FAIL"
[ "$FAIL" -eq 0 ]
