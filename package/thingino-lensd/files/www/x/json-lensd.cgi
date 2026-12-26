#!/bin/sh
# shellcheck disable=SC1091,SC3043

. /var/www/x/auth.sh
require_auth

CONFIG=/etc/thingino.json
LENSCTL=/usr/sbin/lensctl
FIFO=/run/lensd.cmd
STATUS=/run/lensd.status
PIDFILE=/run/lensd.pid
SLOTS=

json_header() {
	printf 'Content-Type: application/json\r\n'
	printf 'Cache-Control: no-store\r\n'
	printf 'Connection: close\r\n'
	printf '\r\n'
}

json_error() {
	printf 'Status: 412 Precondition Failed\r\n'
	json_header
	printf '{"error":{"code":412,"message":"%s"}}\n' "$1"
	exit 0
}

json_ok() {
	printf 'Status: 200 OK\r\n'
	json_header
	case "$1" in
		"{"* | "["*) printf '{"code":200,"result":"success","message":%s}\n' "$1" ;;
		*) printf '{"code":200,"result":"success","message":"%s"}\n' "$1" ;;
	esac
	exit 0
}

json_escape() {
	printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g'
}

url_decode() {
	case "$1" in
		*[%+]*) printf '%b' "$(printf '%s' "$1" | sed 's/+/ /g; s/%\([0-9A-Fa-f][0-9A-Fa-f]\)/\\x\1/g')" ;;
		*) printf '%s' "$1" ;;
	esac
}

a='' d='' s='' ms='' n='' name='' new_mode='' new_speed='' new_rp='' new_rt=''
set -f
IFS='&'
for kv in $QUERY_STRING; do
	v=${kv#*=}
	case "$kv" in
		a=*) : "${a:=$v}" ;;
		d=*) : "${d:=$v}" ;;
		s=*) : "${s:=$v}" ;;
		ms=*) : "${ms:=$v}" ;;
		n=*) : "${n:=$v}" ;;
		name=*) : "${name:=$v}" ;;
		mode=*) : "${new_mode:=$v}" ;;
		speed=*) : "${new_speed:=$v}" ;;
		reverse_pan=*) : "${new_rp:=$v}" ;;
		reverse_tilt=*) : "${new_rt:=$v}" ;;
	esac
done
unset IFS
set +f

lensd_send() {
	local pid
	{ read -r pid <"$PIDFILE" && kill -0 "$pid"; } 2>/dev/null || pidof lensd >/dev/null || json_error "lensd-not-running"
	echo "$*" 1<>"$FIFO"
}

number() {
	case "$1" in
		'' | *[!0-9]*) return 1 ;;
	esac
}

clean_name() {
	printf '%s' "$1" | tr -d '\r\n,' | cut -c1-64
}

setting() {
	local v
	v=$(jct "$CONFIG" get "lensd.$1" 2>/dev/null)
	echo "${v:-$2}"
}

speed=
mode=
load_settings() {
	speed=$(setting speed 10)
	mode=$(setting preview_control_mode continuous)
}

bool() {
	[ "$1" = 1 ] && echo true || echo false
}

# R = lensd's reverse_pan and reverse_tilt, "P T"
reverse_now() {
	local k v p=0 t=0
	if [ -r "$STATUS" ]; then
		while IFS='=' read -r k v; do
			case "$k" in
				reverse_pan) p=$v ;;
				reverse_tilt) t=$v ;;
			esac
		done <"$STATUS"
	fi
	R="$p $t"
}

emit_status() {
	local k v moving='' motion='' zoom='' zoom_step='' rp=0 rt=0
	if [ -r "$STATUS" ]; then
		while IFS='=' read -r k v; do
			case "$k" in
				moving) moving=$v ;;
				motion) motion=$v ;;
				zoom) zoom=$v ;;
				zoom_step) zoom_step=$v ;;
				reverse_pan) rp=$v ;;
				reverse_tilt) rt=$v ;;
			esac
		done <"$STATUS"
	fi
	if [ -n "$speed" ]; then
		json_ok "{\"moving\":${moving:-0},\"motion\":\"${motion:-none}\",\"zoom\":${zoom:--1},\"zoom_step\":${zoom_step:--1},\"reverse_pan\":$(bool "$rp"),\"reverse_tilt\":$(bool "$rt"),\"speed\":$speed,\"preview_control_mode\":\"$mode\"}"
	fi
	json_ok "{\"moving\":${moving:-0},\"motion\":\"${motion:-none}\",\"zoom\":${zoom:--1},\"zoom_step\":${zoom_step:--1},\"reverse_pan\":$(bool "$rp"),\"reverse_tilt\":$(bool "$rt")}"
}

emit_presets() {
	local out="" sep="" n name
	while IFS=, read -r n _x _y name; do
		number "$n" || continue
		out="$out$sep{\"id\":$n,\"description\":\"$(json_escape "$name")\"}"
		sep=","
	done <<EOF
$($LENSCTL presets 2>/dev/null)
EOF
	json_ok "{\"presets\":[$out]}"
}

# the head's preset slots, from lensctl (its head file)
slots_load() {
	[ -n "$SLOTS" ] && return
	SLOTS=$($LENSCTL slots 2>/dev/null)
	number "$SLOTS" || SLOTS=31
}

free_slot() {
	local i=0 used
	slots_load
	used=$($LENSCTL presets 2>/dev/null | cut -d, -f1)
	while [ $i -lt "$SLOTS" ]; do
		echo "$used" | grep -qx "$i" || {
			echo $i
			return 0
		}
		i=$((i + 1))
	done
	return 1
}

[ -n "$ms" ] && { number "$ms" || json_error "bad-ms"; }

case "$a" in
	move)
		case "$d" in
			up | down | left | right | up_left | up_right | down_left | down_right) ;;
			*) json_error "bad-direction" ;;
		esac
		[ -n "$s" ] || {
			load_settings
			s=$speed
		}
		number "$s" && [ "$s" -ge 1 ] && [ "$s" -le 10 ] || json_error "bad-speed"
		lensd_send "$d" "$s" ${ms:+ms=$ms}
		emit_status
		;;
	zoom | focus)
		case "$a$d" in
			zoomin | zoomout | focusnear | focusfar) ;;
			*) json_error "bad-direction" ;;
		esac
		lensd_send "${a}_$d" ${ms:+ms=$ms}
		emit_status
		;;
	stop)
		lensd_send stop
		emit_status
		;;
	status)
		load_settings
		emit_status
		;;
	presets)
		emit_presets
		;;
	goto | clear)
		slots_load
		number "$n" && [ "$n" -lt "$SLOTS" ] || json_error "bad-preset"
		if [ "$a" = goto ]; then
			$LENSCTL preset_goto "$n" >/dev/null || json_error "lensd-not-running"
		else
			$LENSCTL preset_clear "$n" >/dev/null || json_error "lensd-not-running"
		fi
		emit_presets
		;;
	save | rename)
		name=$(clean_name "$(url_decode "$name")")
		[ -n "$name" ] || json_error "preset-name-required"
		if [ -z "$n" ] && [ "$a" = save ]; then
			n=$(free_slot) || json_error "no-free-preset-slot"
		fi
		slots_load
		number "$n" && [ "$n" -lt "$SLOTS" ] || json_error "bad-preset"
		if [ "$a" = save ]; then
			$LENSCTL preset_set "$n" "$name" >/dev/null || json_error "lensd-not-running"
		else
			$LENSCTL preset_rename "$n" "$name" >/dev/null || json_error "preset-not-found"
		fi
		emit_presets
		;;
	home)
		$LENSCTL home >/dev/null 2>&1
		case $? in
			0) ;;
			2) json_error "home-not-set" ;;
			*) json_error "lensd-not-running" ;;
		esac
		emit_status
		;;
	home_set)
		$LENSCTL home_set >/dev/null || json_error "lensd-not-running"
		emit_status
		;;
	settings)
		load_settings
		case "$new_mode" in
			'') ;;
			step | continuous)
				jct "$CONFIG" set lensd.preview_control_mode "$new_mode" >/dev/null 2>&1
				mode=$new_mode
				;;
			*) json_error "bad-mode" ;;
		esac
		if [ -n "$new_speed" ]; then
			number "$new_speed" && [ "$new_speed" -ge 1 ] && [ "$new_speed" -le 10 ] || json_error "bad-speed"
			jct "$CONFIG" set lensd.speed "$new_speed" >/dev/null 2>&1
			speed=$new_speed
		fi
		if [ -n "$new_rp$new_rt" ]; then
			case "$new_rp$new_rt" in *[!01]*) json_error "bad-reverse" ;; esac
			reverse_now
			rp=${new_rp:-${R% *}}
			rt=${new_rt:-${R#* }}
			jct "$CONFIG" set lensd.reverse_pan "$(bool "$rp")" >/dev/null 2>&1
			jct "$CONFIG" set lensd.reverse_tilt "$(bool "$rt")" >/dev/null 2>&1
			lensd_send reverse "$rp" "$rt"
			i=0
			while reverse_now && [ "$R" != "$rp $rt" ] && [ $i -lt 15 ]; do
				usleep 20000
				i=$((i + 1))
			done
		fi
		emit_status
		;;
	*)
		json_error "unknown-action"
		;;
esac
