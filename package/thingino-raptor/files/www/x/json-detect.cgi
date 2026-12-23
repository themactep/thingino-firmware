#!/bin/sh
# shellcheck disable=SC1091  # auth.sh is installed on the camera, not in the build tree
. /var/www/x/auth.sh
require_auth

printf 'Status: 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-store\r\n\r\nretry: 15000\n\n'

# with algorithm = ring rai runs the model and answers as rvd does
detector=rvd
[ "$(raptorctl config get motion algorithm 2>/dev/null | tr -d '\r\n"')" = ring ] && detector=rai

# rai answers before its first run, and without frames there is none: asked at
# every turn for 3 s, then at every tenth
waiting=
[ $detector = rai ] && waiting=true

last=
n=0
while :; do
	r=$(raptorctl "$detector" ivs-detections 2>/dev/null) || break
	case "$r" in
		*'"detections":['*) ;;
		*) break ;;
	esac
	w=${r#*\"width\":}
	w=${w%%[!0-9]*}
	h=${r#*\"height\":}
	h=${h%%[!0-9]*}
	d=${r#*\"detections\":}
	d=${d%\}*}
	if [ "$waiting" = true ] && { [ "$n" -lt 10 ] || [ $((n % 10)) = 0 ]; }; then
		case "$(raptorctl rai status 2>/dev/null)" in
			*'"runs":0,'* | *'"runs":0}'*) ;;
			*) waiting=false ;;
		esac
	fi
	if [ "$waiting$d" != "$last" ] || [ $((n % 10)) = 0 ]; then
		printf 'data: {"running":true,"waiting":%s,"width":%s,"height":%s,"detections":%s}\n\n' \
			"${waiting:-false}" "${w:-0}" "${h:-0}" "$d" || exit 0
		last=$waiting$d
	fi
	n=$((n + 1))
	usleep 300000 2>/dev/null || sleep 1
done
printf 'data: {"running":false}\n\n'
exit 0
