#!/bin/sh
# Host test of the send2 services that name the clip on curl's command line:
# without a clip the rest of the alert must still go out (curl sends nothing
# when a file it is given is missing), and send2pushover must see the size of
# a clip that is a symlink, and leave out one over its limit.
# Usage: sh scripts/tests/test-send2-without-video.sh [directory of the services]
set -u
DIR=${1:-$(cd "$(dirname "$0")/../.." && pwd)/package/thingino-send2/files}
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
export T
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

mkdir "$T/bin"
cat >"$T/send2common" <<'X'
get_value() { jct "$config_file" get "$domain.$1"; }
add_to_garbage() { :; }
copy_photo() { echo "$T/photo"; }
copy_video() {
	echo "$T/video"
	[ -s "$T/video" ]
}
X
cat >"$T/bin/jct" <<'X'
#!/bin/sh
case "$3" in
	*.message) echo hello ;;
	*_address) echo a@example.com ;;
	*.send_photo) echo "$PHOTO" ;;
	*.send_video) echo "$VIDEO" ;;
	*) echo x ;;
esac
X
# which files a request names; like curl, none is sent if one is missing
cat >"$T/bin/curl" <<'X'
#!/bin/sh
sent=
for a; do
	case "$a" in
		attachment=@* | photo=@* | video=@* | snapshot=@*)
			f=${a#*@}
			f=${f%%;*}
			[ -r "$f" ] || exit 26
			sent="$sent ${f##*/}"
			;;
		caption=*) echo "${a#*=}" >"$T/caption" ;;
		*/send[A-Z]*) sent="$sent ${a##*/}" ;;
	esac
done
echo "sent$sent" >>"$T/requests"
X
chmod +x "$T/bin/"*

# <service> <send_photo> <send_video>: exit status and what was sent
send() {
	rm -f "$T/requests" "$T/caption"
	# without the interpreter line: the shell under test runs it
	sed -e "s|/usr/share/send2common|$T/send2common|" -e "s|/usr/share/prudynt-helpers|$DIR/prudynt-helpers|" \
		-e "s|/etc/send2.json|$T/photo|" \
		"$DIR/send2$1" >"$T/service"
	(
		set +u
		export PATH="$T/bin:$PATH" PHOTO="$2" VIDEO="$3"
		set --
		# shellcheck source=/dev/null
		. "$T/service"
	) >/dev/null 2>&1
	echo "$? $(cat "$T/requests" 2>/dev/null)"
}
echo photo >"$T/photo"
clip() { # <bytes>, or none
	rm -f "$T/video" "$T/card"
	[ "$1" = none ] && return
	head -c "$1" /dev/zero >"$T/card"
	ln -s "$T/card" "$T/video"
}

clip none
caption() { sed 's/.* hello/hello/' "$T/caption"; }
result "telegram, video only, no clip" "$(send telegram false true)" "0 sent photo sendPhoto"
result "telegram, video only, no clip: the caption" "$(caption)" "hello (no video)"
result "telegram, photo and video, no clip" "$(send telegram true true)" "0 sent photo sendPhoto"
result "telegram, photo and video, no clip: the caption" "$(caption)" "hello (no video)"
result "email, video only, no clip" "$(send email false true)" "0 sent"
result "email, photo and video, no clip" "$(send email true true)" "0 sent photo"
result "pushover, no clip" "$(send pushover false true)" "0 sent"
clip 1000
result "telegram, video only" "$(send telegram false true)" "0 sent video sendVideo"
result "telegram, photo and video" "$(send telegram true true)" "0 sent photo video sendMediaGroup"
result "telegram, photo only" "$(send telegram true false)" "0 sent photo sendPhoto"
result "email, photo and video" "$(send email true true)" "0 sent photo video"
result "pushover" "$(send pushover false true)" "0 sent video"
clip 4000000
result "pushover, a clip over its limit" "$(send pushover false true)" "0 sent"

echo "$PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
