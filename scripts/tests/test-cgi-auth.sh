#!/bin/sh
# Host test for CGI authentication and webrtc-whip input validation.
# Usage: sh scripts/tests/test-cgi-auth.sh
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

# Every script fixed for GHSA-jxrf-f686-m86p must require auth at the top.
for f in \
	package/thingino-webui/files/www/x/image.raw \
	package/telegrambot/files/www/x/ctl-telegrambot.cgi \
	package/thingino-webui/files/www/x/json-osd-sei.cgi \
	package/thingino-raptor/files/www/x/webrtc-whip.cgi; do
	got=no
	if grep -q '^\. /var/www/x/auth\.sh$' "$WT/$f" && grep -q '^require_auth$' "$WT/$f"; then
		got=yes
	fi
	result "$f requires auth" "$got" yes
done

# webrtc-whip.cgi: stream and DELETE session IDs are restricted.
mkdir "$T/bin"
printf 'require_auth() { :; }\n' >"$T/auth.sh"
cat >"$T/bin/raptorctl" <<'EOS'
#!/bin/sh
exit 0
EOS
cat >"$T/bin/curl" <<'EOS'
#!/bin/sh
printf '%s\n' "$*" >>"$CURL_LOG"
hdr= out= fmt=
while [ $# -gt 0 ]; do
	case "$1" in
		-D) hdr="$2"; shift 2 ;;
		-o) out="$2"; shift 2 ;;
		-w) fmt="$2"; shift 2 ;;
		-H | -u | -X | --data-binary) shift 2 ;;
		*) shift ;;
	esac
done
[ -z "$hdr" ] || printf 'HTTP/1.1 400 Bad Request\r\n\r\n' >"$hdr"
[ -z "$out" ] || [ "$out" = /dev/null ] || : >"$out"
[ -z "$fmt" ] || printf '204'
exit 0
EOS
chmod +x "$T/bin/raptorctl" "$T/bin/curl"
PATH="$T/bin:$PATH"
export CURL_LOG="$T/curl.log"

sed "s#/var/www/x/auth.sh#$T/auth.sh#" "$WT/package/thingino-raptor/files/www/x/webrtc-whip.cgi" >"$T/webrtc-whip.cgi"

whip() {
	: >"$CURL_LOG"
	REQUEST_METHOD="$1" QUERY_STRING="$2" ${SH:-sh} "$T/webrtc-whip.cgi" </dev/null >"$T/out" 2>/dev/null
}

whip POST 'stream=../etc'
result "POST rejects a non-numeric stream" "$(grep -c 'invalid_stream' "$T/out")" 1
result "POST does not call the backend for an invalid stream" "$(wc -l <"$CURL_LOG" | tr -d ' ')" 0

whip POST 'stream=0'
result "POST accepts a numeric stream" "$(grep -c 'whip?stream=0' "$CURL_LOG")" 1

whip DELETE 'session=/whip/abc'
result "DELETE accepts a plain session id" "$(grep -c '/whip/abc' "$CURL_LOG")" 1

for bad in 'session=/whip/..' 'session=/whip/.' 'session=/whip/a%2Fb' 'session=/whip/../x' 'session=/whip/a%5Cb' 'session=/whip/'; do
	whip DELETE "$bad"
	result "DELETE rejects $bad" "$(grep -c 'invalid_session' "$T/out")" 1
	result "DELETE does not call the backend for $bad" "$(wc -l <"$CURL_LOG" | tr -d ' ')" 0
done

echo "pass=$PASS fail=$FAIL"
[ "$FAIL" -eq 0 ]
