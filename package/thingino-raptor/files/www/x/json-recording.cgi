#!/bin/sh
# shellcheck disable=SC1091,SC2016,SC2086,SC3043

. /var/www/x/auth.sh
require_auth

CONF=/etc/raptor.conf
RMR=/usr/bin/rmr
DEFAULT_PATH=/mnt/mmcblk0p1/raptor
AUTO_MIN_KIB=524288
ALLOWED_ROOTS="/mnt/"

send_json() {
	printf 'Status: %s\r\n' "${2:-200 OK}"
	printf 'Content-Type: application/json\r\n'
	printf 'Cache-Control: no-store\r\n'
	printf 'Connection: close\r\n'
	printf '\r\n'
	[ "${REQUEST_METHOD:-GET}" = HEAD ] || printf '%s\n' "$1"
	exit 0
}

json_error() {
	send_json "{\"error\":{\"code\":$1,\"message\":\"$2\"}}" "${3:-400 Bad Request}"
}

# As rmr reads a boolean: anything else is the key's default ($2).
to_bool() {
	case "$1" in
		[Tt][Rr][Uu][Ee] | [Yy][Ee][Ss] | [Oo][Nn] | 1) _r=true ;;
		[Ff][Aa][Ll][Ss][Ee] | [Nn][Oo] | [Oo][Ff][Ff] | 0) _r=false ;;
		*) _r=$2 ;;
	esac
}

# Digits only, without leading zeros, which rmr would read as octal; else $2.
to_int() {
	case "$1" in
		'' | *[!0-9]*)
			_r=$2
			return
			;;
	esac
	_r=$1
	while :; do
		case "$_r" in
			0?*) _r=${_r#0} ;;
			*) return ;;
		esac
	done
}

# A number as rmr reads it (strtol, base 0): a leading 0 is octal, 0x hex,
# digits up to the first other character; else $2.
conf_int() {
	local v=$1 neg='' base=10 c d n='' i=0
	case "$v" in
		-*) neg=- v=${v#-} ;;
		+*) v=${v#+} ;;
	esac
	case "$v" in
		0[xX][0-9a-fA-F]*) base=16 v=${v#??} ;;
		0*) base=8 ;;
	esac
	while [ -n "$v" ] && [ $i -lt 9 ]; do
		c=${v%"${v#?}"}
		case "$c" in
			[0-7]) d=$c ;;
			[89]) d=$c ;;
			[aA]) d=10 ;;
			[bB]) d=11 ;;
			[cC]) d=12 ;;
			[dD]) d=13 ;;
			[eE]) d=14 ;;
			[fF]) d=15 ;;
			*) break ;;
		esac
		[ "$d" -lt "$base" ] || break
		n=$((${n:-0} * base + d))
		v=${v#?}
		i=$((i + 1))
	done
	if [ -n "$n" ]; then _r=$neg$n; else _r=$2; fi
	[ "$_r" != -0 ] || _r=0
}

json_str() {
	case "$1" in
		*[\"\\]* | *"
"*) _r= ;;
		*) _r=$1 ;;
	esac
}

int_in_range() {
	case "$1" in
		'' | *[!0-9]*) return 1 ;;
	esac
	[ "${#1}" -le 9 ] && [ "$1" -ge "$2" ] && [ "$1" -le "$3" ]
}

valid_path() {
	local root
	case "$1" in
		*[!A-Za-z0-9._/-]* | *..* | *//* | */) return 1 ;;
	esac
	[ "${#1}" -le 200 ] || return 1
	for root in $ALLOWED_ROOTS; do
		case "$1" in
			"$root"?*) return 0 ;;
		esac
	done
	return 1
}

# Parsed as raptor's own config reader does; a value of other characters is left out.
read_conf() {
	local sec key val
	while read -r sec key val; do
		case "$sec.$key" in
			recording.enabled) c_recording_enabled=$val ;;
			recording.mode) c_recording_mode=$val ;;
			recording.stream) c_recording_stream=$val ;;
			recording.streams) c_recording_streams=$val ;;
			recording.segment_seconds) c_recording_segment_seconds=$val ;;
			recording.audio) c_recording_audio=$val ;;
			recording.segment_minutes) c_recording_segment_minutes=$val ;;
			recording.storage_path) c_recording_storage_path=$val ;;
			recording.max_storage_mb) c_recording_max_storage_mb=$val ;;
			recording.min_free_mb) c_recording_min_free_mb=$val ;;
			recording.clip_max_mb) c_recording_clip_max_mb=$val ;;
			recording.clip_max_pct) c_recording_clip_max_pct=$val ;;
			recording.prebuffer_sec) c_recording_prebuffer_sec=$val ;;
			recording.clip_length_sec) c_recording_clip_length_sec=$val ;;
			timelapse.enabled) c_timelapse_enabled=$val ;;
			timelapse.max_mb) c_timelapse_max_mb=$val ;;
			motion.enabled) c_motion_enabled=$val ;;
		esac
	done <<EOF
$(awk '
	# most of raptor.conf is comments and blank lines: left at once
	/^[ \t]*([#;]|\r?$)/ { next }
	{
		sub(/\r$/, "")
		l = $0
		gsub(/^[ \t]+|[ \t]+$/, "", l)
	}
	l == "" || l ~ /^[#;]/ { next }
	l ~ /^\[/ {
		if (!index(l, "]")) next
		s = substr(l, 2)
		sub(/\].*$/, "", s)
		gsub(/^[ \t]+|[ \t]+$/, "", s)
		s = tolower(s)
		next
	}
	s != "recording" && s != "motion" && s != "timelapse" { next }
	{
		i = index(l, "=")
		if (!i) next
		k = substr(l, 1, i - 1)
		v = substr(l, i + 1)
		gsub(/^[ \t]+|[ \t]+$/, "", k)
		sub(/[ \t]#.*$/, "", v)
		gsub(/^[ \t]+|[ \t]+$/, "", v)
		k = tolower(k)
		if (k == "storage_path") {
			# Shown as it is set, spaces included; a save still holds a new one to valid_path.
			if (v ~ /["\\[:cntrl:]]/) next
		} else if (v !~ /^[A-Za-z0-9._\/:,+ -]*$/) next
		print s, k, v
	}' "$CONF" 2>/dev/null)
EOF
}

load_settings() {
	read_conf
	to_bool "${c_recording_enabled:-}" false
	s_enabled=$_r
	case "${c_recording_mode:-}" in
		motion | both) s_mode=$c_recording_mode ;;
		*) s_mode=continuous ;;
	esac
	conf_int "${c_recording_stream:-}" 0
	s_stream=$_r
	json_str "${c_recording_streams:-}"
	s_streams=$_r
	to_bool "${c_recording_audio:-}" true
	s_audio=$_r
	conf_int "${c_recording_segment_minutes:-}" 5
	s_segment_minutes=$_r
	[ "$s_segment_minutes" -gt 0 ] || s_segment_minutes=5
	conf_int "${c_recording_segment_seconds:-}" 0
	s_segment_seconds=$_r
	s_storage_path=${c_recording_storage_path:-}
	conf_int "${c_recording_max_storage_mb:-}" 0
	s_max_storage_mb=$_r
	conf_int "${c_recording_min_free_mb:-}" 0
	s_min_free_mb=$_r
	# rmr's default cap for clips is 100 MB, none when a share of the card is set.
	conf_int "${c_recording_clip_max_pct:-}" 0
	[ "$_r" -gt 0 ] && _r=0 || _r=100
	conf_int "${c_recording_clip_max_mb:-}" "$_r"
	s_clip_max_mb=$_r
	conf_int "${c_recording_prebuffer_sec:-}" 5
	s_prebuffer_sec=$_r
	[ "$s_prebuffer_sec" -ge 0 ] || s_prebuffer_sec=0
	[ "$s_prebuffer_sec" -le 5 ] || s_prebuffer_sec=5
	conf_int "${c_recording_clip_length_sec:-}" 60
	s_clip_length_sec=$_r
	to_bool "${c_timelapse_enabled:-}" false
	tl_enabled=$_r
	conf_int "${c_timelapse_max_mb:-}" 2048
	tl_max_mb=$_r
	to_bool "${c_motion_enabled:-}" false
	motion_enabled=$_r
}

probe_rmr() {
	local out rest
	rmr_probed=1
	rmr_running=false
	rmr_status=null
	rmr_path=
	pidof rmr >/dev/null 2>&1 || return 0
	rmr_running=true
	out=$(raptorctl rmr status 2>/dev/null)
	case "$out" in
		'{'*'}') ;;
		*) return 0 ;;
	esac
	case "$out" in
		*"
"*) return 0 ;;
	esac
	rmr_status=$out
	case "$out" in
		*'"storage_path":'*)
			rest=${out#*\"storage_path\":}
			rest=${rest# }
			rest=${rest#\"}
			rmr_path=${rest%%\"*}
			;;
	esac
}

probe_open() {
	local pids p
	open_files=
	pids=$(pidof rmr 2>/dev/null) || return 0
	for p in $pids; do
		# shellcheck disable=SC2012
		open_files="$open_files
$(ls -l "/proc/$p/fd" 2>/dev/null | sed -n 's/.* -> \(\/.*\.mp4\)$/\1/p')"
	done
}

is_open() {
	local f
	for f in "$@"; do
		case "
$open_files
" in
			*"
$f
"*) return 0 ;;
		esac
	done
	return 1
}

start_daemon() {
	local p
	[ -x "/usr/bin/$1" ] || return 1
	env -i PATH="$PATH" sh -c '
		if [ -r /etc/default/raptor ]; then
			set -a
			. /etc/default/raptor
			set +a
		fi
		exec start-stop-daemon -S -b -x "/usr/bin/$1" -- -c "$2"
	' sh "$1" "$CONF" >/dev/null 2>&1 9>&-
	sleep 1
	for p in $(pidof "$1" 2>/dev/null); do
		echo -500 >"/proc/$p/oom_score_adj" 2>/dev/null
	done
	pidof "$1" >/dev/null 2>&1
}

stop_daemon() {
	local pid i=0
	pid=$(pidof "$1") || return 0
	kill $pid 2>/dev/null
	while [ $i -lt 30 ] && pidof "$1" >/dev/null 2>&1; do
		sleep 0.1 2>/dev/null || sleep 1
		i=$((i + 1))
	done
	pidof "$1" >/dev/null 2>&1 || return 0
	kill -9 $pid 2>/dev/null
	i=0
	while [ $i -lt 20 ] && pidof "$1" >/dev/null 2>&1; do
		sleep 0.1 2>/dev/null || sleep 1
		i=$((i + 1))
	done
	! pidof "$1" >/dev/null 2>&1
}

# rmr re-reads its config by re-executing itself; done when a new pid answers.
restart_rmr() {
	local old p i=0
	old=$(pidof rmr) || return 1
	raptorctl rmr restart >/dev/null 2>&1 || return 1
	while [ $i -lt 50 ]; do
		sleep 0.2 2>/dev/null || sleep 1
		i=$((i + 1))
		p=$(pidof rmr) || continue
		case " $p " in
			*" $old "*) continue ;;
		esac
		raptorctl rmr status >/dev/null 2>&1 && return 0
	done
	return 1
}

pick_root() {
	_r=$(df -kP 2>/dev/null | awk '
		$1 ~ /^\/dev\/mmcblk/ && $6 ~ /^\/mnt\// && $2 >= 524288 && $2 > best {
			best = $2
			m = $6
		}
		END { if (m != "") print m "/raptor" }')
	[ -n "$_r" ] || _r=$DEFAULT_PATH
}

set_base() {
	BASE=$s_storage_path
	if [ -z "$BASE" ]; then
		[ -n "${rmr_probed:-}" ] || probe_rmr
		BASE=$rmr_path
	fi
	if [ -z "$BASE" ]; then
		pick_root
		BASE=$_r
	fi
	BASE=${BASE%/}
}

base_ok() {
	local real
	valid_path "$BASE" || return 1
	[ -e "$BASE" ] || return 0
	real=$(readlink -f "$BASE" 2>/dev/null) || return 1
	valid_path "$real"
}

valid_day() {
	case "$1" in
		[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]) return 0 ;;
	esac
	return 1
}

valid_rel() {
	local r=$1 h t
	case "$r" in
		clips/* | timelapse/*) r=${r#*/} ;;
	esac
	valid_day "${r%%/*}" || return 1
	r=${r#*/}
	case "$r" in
		[0-2][0-9]/*)
			h=${r%%/*}
			r=${r#*/}
			case "$r" in
				"$h"-*) ;;
				*) return 1 ;;
			esac
			;;
	esac
	case "$r" in
		*/*) return 1 ;;
		[0-9][0-9]-[0-9][0-9]-[0-9][0-9]*.mp4) ;;
		*) return 1 ;;
	esac
	t=${r#????????}
	t=${t%.mp4}
	case "$t" in
		*.[1-9]) t=${t%.?} ;;
	esac
	case "$t" in
		'') return 0 ;;
		_*) t=${t#_} ;;
		*) return 1 ;;
	esac
	case "$t" in
		'' | *[!A-Za-z0-9_-]*) return 1 ;;
	esac
	[ "${#t}" -le 15 ]
}

resolve_file() {
	local real_base
	valid_rel "$1" || return 1
	base_ok || return 1
	F=$BASE/$1
	[ -f "$F" ] && [ ! -L "$F" ] || return 1
	real_base=$(readlink -f "$BASE" 2>/dev/null) || return 1
	REAL=$(readlink -f "$F" 2>/dev/null) || return 1
	[ -n "$real_base" ] && [ "$REAL" = "$real_base/$1" ]
}

kind_dir() {
	case "$1" in
		continuous) _r=$BASE ;;
		clips) _r=$BASE/clips ;;
		timelapse) _r=$BASE/timelapse ;;
		*) return 1 ;;
	esac
}

day_list() {
	local d list=
	for d in "$1"/[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]; do
		[ -d "$d" ] && [ ! -L "$d" ] || continue
		list="\"${d##*/}\"${list:+,}$list"
	done
	_r="[$list]"
}

# On media as rmr counts it: the deepest existing folder is not on "/".
probe_storage() {
	local anc=$1
	st_on_media=false
	st_writable=false
	st_device=
	st_mount=
	st_total=null
	st_avail=null
	case "$anc" in
		/*) ;;
		*) return 0 ;;
	esac
	while [ ! -e "$anc" ]; do
		anc=${anc%/*}
		[ -n "$anc" ] || anc=/
	done
	# shellcheck disable=SC2046
	set -- $(stat -L -c %d "$anc" / 2>/dev/null)
	[ $# -eq 2 ] && [ "$1" != "$2" ] && st_on_media=true
	[ "$st_on_media" = true ] || return 0
	# shellcheck disable=SC2046
	set -- $(df -kP "$anc" 2>/dev/null | awk 'NR == 2 { print $1, $2, $4, $6 }')
	[ $# -eq 4 ] || return 0
	# root passes -w on a read-only mount; rmr's own check does not
	case ",$(awk -v m="$4" '$2 == m { o = $4 } END { print o }' /proc/mounts 2>/dev/null)," in
		*,ro,*) ;;
		*) [ -w "$anc" ] && st_writable=true ;;
	esac
	json_str "$1"
	st_device=$_r
	to_int "$2" null
	st_total=$_r
	to_int "$3" null
	st_avail=$_r
	json_str "$4"
	st_mount=$_r
}

state_json() {
	local built=false motion_built=false allowed=false too_small=false path spath cont='[]' clips='[]' tl='[]'
	[ -x "$RMR" ] && built=true
	[ -x /usr/bin/rmd ] && motion_built=true
	probe_rmr
	set_base
	probe_storage "$BASE"
	# rmr stands by on a card partition it picked itself that is under 512 MB
	if [ -z "$s_storage_path" ] && [ -n "$rmr_path" ] && [ "$st_total" != null ]; then
		case "$st_device" in
			/dev/mmcblk*) [ "$st_total" -lt "$AUTO_MIN_KIB" ] && too_small=true ;;
		esac
	fi
	if base_ok; then
		allowed=true
		day_list "$BASE"
		cont=$_r
		day_list "$BASE/clips"
		clips=$_r
		day_list "$BASE/timelapse"
		tl=$_r
	fi
	json_str "$BASE"
	path=$_r
	json_str "$s_storage_path"
	spath=$_r
	_r="{\"built\":$built,\
\"settings\":{\"enabled\":$s_enabled,\"mode\":\"$s_mode\",\"stream\":$s_stream,\"streams\":\"$s_streams\",\
\"audio\":$s_audio,\"segment_minutes\":$s_segment_minutes,\"segment_seconds\":$s_segment_seconds,\"storage_path\":\"$spath\",\
\"max_storage_mb\":$s_max_storage_mb,\"min_free_mb\":$s_min_free_mb,\
\"clip_max_mb\":$s_clip_max_mb,\"prebuffer_sec\":$s_prebuffer_sec,\"clip_length_sec\":$s_clip_length_sec},\
\"timelapse_enabled\":$tl_enabled,\"timelapse_max_mb\":$tl_max_mb,\"motion_enabled\":$motion_enabled,\"motion_built\":$motion_built,\
\"rmr\":{\"running\":$rmr_running,\"status\":$rmr_status},\
\"storage\":{\"path\":\"$path\",\"allowed\":$allowed,\"on_media\":$st_on_media,\"writable\":$st_writable,\"too_small\":$too_small,\
\"device\":\"$st_device\",\"mount\":\"$st_mount\",\"total_kib\":$st_total,\"avail_kib\":$st_avail},\
\"days\":{\"continuous\":$cont,\"clips\":$clips,\"timelapse\":$tl}}"
}

send_state() {
	load_settings
	state_json
	if [ -n "$1" ]; then
		send_json "{\"ok\":true,\"message\":\"$1\",\"data\":$_r}"
	fi
	send_json "{\"ok\":true,\"data\":$_r}"
}

not_found() {
	printf 'Status: 404 Not Found\r\nContent-Type: text/plain\r\n\r\n'
	[ "${REQUEST_METHOD:-}" = HEAD ] || printf 'Not found\n'
	exit 0
}

# The listing and Used read an index in RAM: one file per group of folders (a
# day's segments with its hours, a day of clips, a day of timelapse), holding
# each folder's mtime and bytes and, for the day listed, its rows. A group is
# read again when a folder's mtime changed, when a folder is less than 3 s old
# (FAT32 keeps 2 s), when rmr has a file open in it, or when its rows are
# wanted and not kept. An index is written only when no file in the group is
# open, so a size never goes stale. A request costs a fixed number of forks:
# one find and one stat over the folders, one awk over the index.
# A closed day is saved in the storage's index/ folder too, for a cold start.
#
# g.<group>: "G group", "U folder mtime bytes" per folder, "E group".
# f.<group>: the same U lines, "F rows", "E group": rows count only for the folders'
# mtimes they were read at. A file without its E (cut short by a power loss) is
# not used. The page's requests run side by side, so each answers from its own
# copy in $T, and puts a file in place by a rename.
IDX_DIR=/tmp/raptor-recording-index

# decide: the groups to read again, from the folders' mtimes (FNR == NR) and
# the index files. Prints plan lines: STALE key, UNIT key rel mt, DIRTY key,
# SUM kind bytes (groups that are current), ROWS (the kept rows are current),
# DROP key (a group with no folder), and last END n, the UNIT lines above it.
index_decide() {
	cat <<'AWK'
function keyof(rel,   a) {
	split(rel, a, "/")
	if (a[1] == "clips") return "k_" a[2]
	if (a[1] == "timelapse") return "t_" a[2]
	return "c_" a[1]
}
BEGIN {
	n = split(opens, t, " ")
	for (i = 1; i <= n; i++) {
		r = t[i]
		sub(/\/[^\/]*$/, "", r)
		dirtyk[keyof(r)] = 1
	}
}
FNR == NR {
	if ($1 == "END") listed = 1
	p = $0
	sub(/^[^ ]* /, "", p)
	if (index(p, base "/") != 1) next
	rel = substr(p, length(base) + 2)
	if (rel !~ /^[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9](\/[0-2][0-9])?$/ && rel !~ /^(clips|timelapse)\/[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]$/) next
	k = keyof(rel)
	nunit[k]++
	urel[k, nunit[k]] = rel
	umt[rel] = $1
	next
}
FILENAME == have {
	if ($1 == "U") {
		hmt[$2] = $3
		hn++
	}
	if ($0 == "E " want) haswf = 1
	next
}
$1 == "G" { k = $2 }
$1 == "U" {
	gmt[k, $2] = $3
	gsum[k, $2] = $4
}
# a cut file runs into the next one: its own group has to end it
# (a name goes into rm below: only one of ours)
$1 == "E" && $2 ~ /^[ckt]_[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]$/ { whole[$2] = 1 }
END {
	if (!listed) exit
	for (k in whole) if (!(k in nunit)) printf "DROP %s\n", k
	if (hn != nunit[want]) haswf = 0
	for (i = 1; i <= nunit[want]; i++) if (hmt[urel[want, i]] != umt[urel[want, i]]) haswf = 0
	if (!nunit[want]) delete nunit[want]
	for (k in nunit) {
		st = 0
		if (alldirty || (k in dirtyk)) {
			st = 1
			printf "DIRTY %s\n", k
		}
		if (!(k in whole)) st = 1
		for (i = 1; i <= nunit[k] && !st; i++) {
			rel = urel[k, i]
			if (!((k, rel) in gmt) || gmt[k, rel] != umt[rel] || (umt[rel] <= now && now <= umt[rel] + 3)) st = 1
		}
		if (k == want && rows == 1 && !haswf) st = 1
		if (st) {
			printf "STALE %s\n", k
			for (i = 1; i <= nunit[k]; i++) printf "UNIT %s %s %s\n", k, urel[k, i], umt[urel[k, i]]
			units += nunit[k]
		} else {
			for (i = 1; i <= nunit[k]; i++) sum[substr(k, 1, 1)] += gsum[k, urel[k, i]]
			if (k == want && haswf) print "ROWS"
		}
	}
	for (c in sum) printf "SUM %s %.0f\n", c, sum[c]
	print "END", units + 0
}
AWK
}

# rebuild: a group's rows and its folders' bytes, from the stat of its files
# (FILENAME order: the units, then the stat lines). Prints U lines per folder
# and, when rows is 1, R lines "base {json}".
index_rebuild() {
	cat <<'AWK'
FNR == NR {
	nu++
	urel[nu] = $1
	umt[$1] = $2
	next
}
{
	bar = index($0, "|")
	name = substr($0, bar + 1)
	sub(/^\.\//, "", name)
	split(substr($0, 1, bar - 1), f, " ")
	if (f[3] != "regular") next
	rel = root "/" name
	ur = rel
	sub(/\/[^\/]*$/, "", ur)
	b = rel
	sub(/.*\//, "", b)
	if (b !~ /^[0-9][0-9]-[0-9][0-9]-[0-9][0-9](_[A-Za-z0-9_-]+)?(\.[1-9])?\.mp4$/) next
	pre = ""
	if (ur ~ /\/[0-2][0-9]$/) pre = substr(ur, length(ur) - 1) "/"
	if (pre != "" && substr(pre, 1, 2) != substr(b, 1, 2)) next
	tag = b
	sub(/\.mp4$/, "", tag)
	sub(/\.[1-9]$/, "", tag)
	tag = substr(tag, 10)
	if (length(tag) > 15) next
	if (f[2] <= now && f[2] + 3 > now) recent = 1
	usum[ur] += f[1]
	if (rows == 1) {
		listed++
		day = ur
		sub(/^(clips|timelapse)\//, "", day)
		sub(/\/.*/, "", day)
		split(day, d, "-")
		start = mktime(d[1] " " d[2] " " d[3] " " substr(b, 1, 2) " " substr(b, 4, 2) " " substr(b, 7, 2))
		dur = f[2] - start
		if (start < 0 || dur < 0) dur = 0
		printf "R %s {\"name\":\"%s%s\",\"tag\":\"%s\",\"size\":%s,\"dur\":%d,\"open\":%s}\n", b, pre, b, tag, f[1], dur,
			index(opens, " " rel " ") ? "true" : "false"
	}
}
END {
	# a young folder can change again without its mtime moving: not kept
	for (i = 1; i <= nu; i++) if (umt[urel[i]] <= now && now <= umt[urel[i]] + 3) recent = 1
	for (i = 1; i <= nu; i++) printf "U %s %s %.0f\n", urel[i], umt[urel[i]], usum[urel[i]] + 0
	if (recent) print "W"
	if (rows == 1) print "N", listed + 0
}
AWK
}

# index_refresh <group to list, or ""> <1 when its rows are wanted>
# Leaves the plan in $T/plan, the rebuilt groups' lines in $T/out and the rows
# of the group to list, a whole f. file, in $T/have (nothing when not read).
index_refresh() {
	local want=$1 rows=$2 t a b c d x h dk=" " now key kept="" root recent day old
	IDX=$IDX_DIR/$(printf '%s' "$BASE" | tr '/' '_')
	T=$IDX/t.$$
	mkdir -p "$T" || return 1
	# a page closed during a read ends the request: its folder goes with it
	trap 'rm -rf "$T"' EXIT
	trap 'exit 1' HUP INT PIPE TERM
	today=$(date +%Y-%m-%d)
	PIDX=$BASE/index
	set --
	for x in "$PIDX"/g.*; do
		[ -f "$x" ] && [ ! -f "$IDX/${x##*/}" ] && set -- "$@" "$x"
	done
	if [ $# -gt 0 ]; then
		mkdir "$T/saved" && cp "$@" "$T/saved/" && mv "$T"/saved/g.* "$IDX/"
	fi 2>/dev/null
	cat "$IDX"/g.* >"$T/g" 2>/dev/null
	: >"$T/have"
	if [ "$rows" = 1 ]; then
		cp "$IDX/f.$want" "$T/have" 2>/dev/null || cp "$PIDX/f.$want" "$T/have" 2>/dev/null
	fi
	{
		find -H "$BASE" -maxdepth 2 -type d
		echo END
	} >"$T/dirs" 2>/dev/null
	set --
	while read -r d; do set -- "$@" "$d"; done <"$T/dirs"
	# each of the two lists ends in END, or it was cut short (/tmp is full)
	for d in "$@"; do :; done
	if [ "$d" != END ]; then
		: >"$T/have"
		return 1
	fi
	{
		[ $# -gt 1 ] && stat -c '%Y %n' "$@"
		echo END
	} >"$T/mts" 2>/dev/null
	# after the folder times: a folder changed since the request began is young too
	now=$(date +%s)
	awk -v base="$BASE" -v now="$now" -v want="$want" -v rows="$rows" -v opens="$opens" \
		-v alldirty="$alldirty" -v have="$T/have" "$(index_decide)" "$T/mts" "$T/have" "$T/g" >"$T/plan" 2>/dev/null
	: >"$T/out"
	: >"$T/stale"
	while read -r t a b c; do
		case "$t" in
			DROP)
				# the folder is gone: its totals and its saved rows both
				rm -f "$IDX/g.$a" "$IDX/f.$a" "$PIDX/g.$a" "$PIDX/f.$a"
				;;
			DIRTY) dk="$dk$a " ;;
			ROWS) kept=1 ;;
			UNIT) printf '%s %s\n' "$b" "$c" >>"$T/u.$a" ;;
			STALE) printf '%s\n' "$a" >>"$T/stale" ;;
		esac
	done <"$T/plan"
	[ -n "$kept" ] || : >"$T/have"
	while read -r key; do
		[ -n "$key" ] || continue
		case "$key" in
			c_*) root=${key#c_} ;;
			k_*) root=clips/${key#k_} ;;
			t_*) root=timelapse/${key#t_} ;;
		esac
		(
			cd "$BASE/$root" 2>/dev/null || exit 0
			set -- ./*.mp4
			for h in [0-2][0-9]; do
				[ -d "$h" ] && [ ! -L "$h" ] && set -- "$@" "./$h"/*.mp4
			done
			stat -c '%s %Y %F|%n' "$@" 2>/dev/null
		) | awk -v root="$root" -v now="$now" -v rows="$([ "$key" = "$want" ] && echo "$rows" || echo 0)" -v opens="$opens" \
			"$(index_rebuild)" "$T/u.$key" - >"$T/o.$key" 2>/dev/null
		grep -q '^U ' "$T/o.$key" || continue # /tmp is full
		if [ "$key" = "$want" ] && [ "$rows" = 1 ]; then
			{
				grep '^U ' "$T/o.$key"
				grep '^R ' "$T/o.$key" | sed 's/^R //' | sort -r |
					awk 'BEGIN { printf "F " } { sub(/^[^ ]* /, ""); printf "%s%s", (NR > 1 ? "," : ""), $0 } END { printf "\n" }'
				echo "E $key"
			} >"$T/have"
			# every row read is in it, or /tmp was full for a moment
			awk '$1 == "N" { n = $2 } /^F / { m = gsub(/"name"/, "") } END { exit n != m }' "$T/o.$key" "$T/have" || {
				: >"$T/have"
				continue
			}
		fi
		recent=0
		grep -q '^W' "$T/o.$key" && recent=1
		grep '^U ' "$T/o.$key" >>"$T/out"
		case "$dk" in
			*" $key "*) recent=1 ;;
		esac
		[ "$recent" = 0 ] || continue
		{
			echo "G $key"
			grep '^U ' "$T/o.$key"
			echo "E $key"
		} >"$T/g.$key"
		set -- "g.$key"
		if [ "$key" = "$want" ] && [ "$rows" = 1 ]; then
			cp "$T/have" "$T/f.$key"
			set -- "$@" "f.$key"
		fi
		# a closed day is saved in the storage's index folder, so a cold start reads
		# it back instead of rebuilding it (written again only when that day changes)
		day=${key#?_}
		old=$(printf '%s\n%s\n' "$day" "$today" | sort | head -n 1)
		if [ "$old" = "$day" ] && [ "$day" != "$today" ]; then
			mkdir -p "$PIDX" 2>/dev/null
			for x in "$@"; do cp "$T/$x" "$PIDX/n.$x" && mv "$PIDX/n.$x" "$PIDX/$x"; done
		fi
		for x in "$@"; do mv "$T/$x" "$IDX/$x"; done
		# shellcheck disable=SC2012  # the names are our own f.<key>
		for x in $(ls -t "$IDX"/f.* 2>/dev/null | tail -n +3); do rm -f "$x"; done
	done 2>/dev/null <"$T/stale"
	find "$IDX" \( -name 'g.*' -o -name 'f.*' \) -mmin +1440 -exec rm -f {} \; 2>/dev/null
	find "$IDX" -maxdepth 1 -name 't.*' -mmin +10 -exec rm -rf {} \; 2>/dev/null
}

# index_setup: the open files (relative to the storage path), as one string,
# and whether the storage path is not the one rmr's own path resolves to
index_setup() {
	local p rel
	probe_open
	rbase=$(readlink -f "$BASE" 2>/dev/null) || rbase=$BASE
	opens=" "
	alldirty=0
	set -f
	for p in $open_files; do
		case "$p" in
			"$rbase"/*) rel=${p#"$rbase"/} ;;
			"$BASE"/*) rel=${p#"$BASE"/} ;;
			*) continue ;;
		esac
		opens="$opens$rel "
	done
	set +f
	[ "$BASE" = "$rbase" ] || alldirty=1
	mkdir -p "$IDX_DIR"
}

# index_all_build: the whole index, in the background (see index_warm)
index_all_build() {
	local newest
	index_setup
	newest=$(find -H "$BASE" -maxdepth 1 -type d -name '[0-9][0-9][0-9][0-9]-*' 2>/dev/null | sort -r | head -n 1)
	index_refresh "c_${newest##*/}" 1
	rm -rf "$T"
	: >"$IDX/ready"
}

# index_warm: with no index for this storage (after a reboot /tmp is empty), start
# its build in the background, so the next list or Used is quick. One build at a
# time: a lock folder, which a build older than two minutes does not hold.
index_warm() {
	IDX=$IDX_DIR/$(printf '%s' "$BASE" | tr '/' '_')
	[ -f "$IDX/ready" ] && return 0
	mkdir -p "$IDX" 2>/dev/null || return 0
	if [ -d "$IDX/building" ]; then
		[ -n "$(find "$IDX/building" -maxdepth 0 -mmin -2 2>/dev/null)" ] && return 0
		rmdir "$IDX/building" 2>/dev/null
	fi
	mkdir "$IDX/building" 2>/dev/null || return 0
	(
		index_all_build
		rmdir "$IDX/building"
	) </dev/null >/dev/null 2>&1 &
}

send_list() {
	local kind=$1 day=$2 want files dir
	load_settings
	valid_day "$day" || json_error 400 "Not a day"
	set_base
	kind_dir "$kind" || json_error 400 "Unknown kind of recording"
	dir=$_r/$day
	base_ok || json_error 403 "The storage path is not under /mnt/, so this page does not list it" "403 Forbidden"
	index_setup
	case "$kind" in
		clips) want=k_$day ;;
		timelapse) want=t_$day ;;
		*) want=c_$day ;;
	esac
	index_refresh "$want" 1
	files=$(sed -n 's/^F //p' "$T/have" 2>/dev/null)
	# no whole rows were read, and the day is there: an error, never an empty day
	if ! grep -q "^E $want\$" "$T/have" 2>/dev/null && [ -d "$dir" ] && [ ! -L "$dir" ]; then
		rm -rf "$T"
		json_error 500 "Could not read the day's folder" "500 Internal Server Error"
	fi
	rm -rf "$T"
	send_json "{\"ok\":true,\"data\":{\"kind\":\"$kind\",\"day\":\"$day\",\"files\":[$files]}}"
}

send_usage() {
	local kib
	load_settings
	set_base
	base_ok || json_error 403 "The storage path is not under /mnt/, so this page does not list it" "403 Forbidden"
	index_setup
	index_refresh "" 0
	# a folder planned and not read (/tmp is full): an error, never a smaller sum
	kib=$(cat "$T/plan" "$T/out" 2>/dev/null | awk '
		$1 == "END" { units = $2; whole = 1 }
		$1 == "SUM" { s[$2] += $3 }
		$1 == "U" {
			got++
			c = "c"
			if ($2 ~ /^clips\//) c = "k"
			if ($2 ~ /^timelapse\//) c = "t"
			s[c] += $4
		}
		END { if (whole && got == units) printf "%d %d %d", s["c"] / 1024, s["k"] / 1024, s["t"] / 1024 }')
	rm -rf "$T"
	[ -n "$kib" ] || json_error 500 "Could not read the recordings' folders" "500 Internal Server Error"
	# shellcheck disable=SC2086
	set -- $kib
	send_json "{\"ok\":true,\"data\":{\"continuous_kib\":${1:-0},\"clips_kib\":${2:-0},\"timelapse_kib\":${3:-0}}}"
}

file_headers() {
	printf 'Content-Type: video/mp4\r\n'
	printf 'Accept-Ranges: bytes\r\n'
	printf 'Content-Disposition: %s; filename="%s"\r\n' "$disp" "$name"
	printf 'Cache-Control: no-store\r\n'
}

send_file() {
	local rel=$1 disp=inline size name range spec start='' end='' len
	[ "$2" = 1 ] && disp=attachment
	# only the storage path is needed here, not the form's values
	read_conf
	s_storage_path=${c_recording_storage_path:-}
	set_base
	resolve_file "$rel" || not_found
	size=$(stat -c %s "$F" 2>/dev/null) || size=0
	name=$(printf '%s' "$rel" | tr '/' '_')
	range=${HTTP_RANGE:-}
	case "$range" in
		bytes=*-*)
			spec=${range#bytes=}
			start=${spec%%-*}
			end=${spec#*-}
			case "$start$end" in
				'' | *[!0-9]*) range= ;;
			esac
			[ "${#start}" -le 12 ] && [ "${#end}" -le 12 ] || range=
			;;
		*) range= ;;
	esac
	if [ -z "$range" ]; then
		printf 'Status: 200 OK\r\n'
		file_headers
		printf 'Content-Length: %s\r\n\r\n' "$size"
		[ "${REQUEST_METHOD:-}" = HEAD ] && exit 0
		exec head -c "$size" "$F"
	fi
	to_int "$start" ''
	start=$_r
	to_int "$end" ''
	end=$_r
	if [ -z "$start" ]; then
		[ "$end" -lt "$size" ] || end=$size
		start=$((size - end))
		end=$((size - 1))
	else
		[ -n "$end" ] && [ "$end" -lt "$size" ] || end=$((size - 1))
	fi
	if [ "$start" -gt "$end" ] || [ "$start" -ge "$size" ]; then
		printf 'Status: 416 Range Not Satisfiable\r\n'
		printf 'Content-Range: bytes */%s\r\n\r\n' "$size"
		exit 0
	fi
	len=$((end - start + 1))
	printf 'Status: 206 Partial Content\r\n'
	file_headers
	printf 'Content-Range: bytes %s-%s/%s\r\n' "$start" "$end" "$size"
	printf 'Content-Length: %s\r\n\r\n' "$len"
	[ "${REQUEST_METHOD:-}" = HEAD ] && exit 0
	dd if="$F" bs=65536 skip="$start" iflag=skip_bytes 2>/dev/null | head -c "$len"
	exit 0
}

do_delete() {
	local dir
	load_settings
	set_base
	resolve_file "${Q_file:-}" || json_error 400 "Not a recording under the storage path"
	probe_open
	is_open "$F" "$REAL" && json_error 409 "The recorder has this file open" "409 Conflict"
	rm -f "$F" 2>/dev/null
	[ ! -e "$F" ] || json_error 500 "Could not delete the file" "500 Internal Server Error"
	dir=${F%/*}
	case "${dir##*/}" in
		[0-2][0-9]) rmdir "$dir" 2>/dev/null && dir=${dir%/*} ;;
	esac
	rmdir "$dir" 2>/dev/null
	send_json '{"ok":true}'
}

urldecode() {
	printf '%s' "$1" | awk '
		BEGIN {
			for (i = 1; i < 256; i++) hex[sprintf("%02x", i)] = sprintf("%c", i)
		}
		{
			gsub(/[+]/, " ")
			out = ""
			while (match($0, /%[0-9A-Fa-f][0-9A-Fa-f]/)) {
				out = out substr($0, 1, RSTART - 1) hex[tolower(substr($0, RSTART + 1, 2))]
				$0 = substr($0, RSTART + 3)
			}
			printf "%s", out $0
		}'
}

parse_pairs() {
	local pair key value oldifs=$IFS
	set -f
	IFS='&'
	for pair in $1; do
		IFS=$oldifs
		key=${pair%%=*}
		case "$pair" in
			*=*) value=${pair#*=} ;;
			*) value= ;;
		esac
		# a file's name carries only encoded slashes: decoded here without a
		# process, as a player asks for one file many times
		while :; do
			case "$value" in
				*%2[Ff]*) value=${value%%\%2[Ff]*}/${value#*%2[Ff]} ;;
				*) break ;;
			esac
		done
		case "$value" in
			*[%+]*) value=$(urldecode "$value") ;;
		esac
		case "$key" in
			action) Q_action=$value ;;
			enabled) Q_enabled=$value ;;
			mode) Q_mode=$value ;;
			stream) Q_stream=$value ;;
			audio) Q_audio=$value ;;
			segment_minutes) Q_segment_minutes=$value ;;
			storage_path) Q_storage_path=$value ;;
			max_storage_mb) Q_max_storage_mb=$value ;;
			min_free_mb) Q_min_free_mb=$value ;;
			clip_max_mb) Q_clip_max_mb=$value ;;
			prebuffer_sec) Q_prebuffer_sec=$value ;;
			clip_length_sec) Q_clip_length_sec=$value ;;
			file) Q_file=$value ;;
			list) Q_list=$value ;;
			day) Q_day=$value ;;
			usage) Q_usage=$value ;;
			dl) Q_dl=$value ;;
		esac
		IFS='&'
	done
	IFS=$oldifs
	set +f
}

# field_num <posted> <was posted> <current> <min> <max> <message>: the value to
# write in _r. Only a changed value is held to the page's range.
field_num() {
	_r=$3
	[ -n "$2" ] || return 0
	[ "$1" = "$3" ] && return 0
	to_int "$1" x
	[ "$_r" = "$3" ] && return 0
	int_in_range "$_r" "$4" "$5" || json_error 422 "$6" "422 Unprocessable Entity"
}

set_key() {
	[ "$2" = "$3" ] && return 0
	raptorctl config set recording "$1" "$3" >/dev/null 2>&1 || write_failed=1
	changed=1
}

do_save() {
	local n_enabled n_mode n_stream n_audio n_segment n_path n_max n_free n_cmax n_prebuf n_clip
	local msg want=false
	# Not while S31raptor starts or stops the stack (it holds this lock). Taken
	# before the settings are read, so that the save compares against what it
	# changes and saving again still sees the change.
	if command -v flock >/dev/null 2>&1 && [ -d /var/run/rss ]; then
		exec 9>>/var/run/rss/.lock
		flock -n 9 ||
			json_error 409 "The streamer or recorder is busy, so nothing was saved: save again in a moment" "409 Conflict"
	fi

	load_settings
	[ -x "$RMR" ] || json_error 409 "The recorder (rmr) is not part of this image" "409 Conflict"

	to_bool "${Q_enabled-$s_enabled}" false
	n_enabled=$_r
	to_bool "${Q_audio-$s_audio}" "$s_audio"
	n_audio=$_r
	n_mode=${Q_mode-$s_mode}
	case "$n_mode" in
		continuous | motion | both) ;;
		*) json_error 422 "Mode must be continuous, motion or both" "422 Unprocessable Entity" ;;
	esac
	field_num "${Q_stream-}" "${Q_stream+x}" "$s_stream" 0 1 "Stream must be 0 (main) or 1 (sub)"
	n_stream=$_r
	field_num "${Q_segment_minutes-}" "${Q_segment_minutes+x}" "$s_segment_minutes" 1 60 \
		"Segment length must be 1 to 60 minutes"
	n_segment=$_r
	field_num "${Q_max_storage_mb-}" "${Q_max_storage_mb+x}" "$s_max_storage_mb" 0 4000000 \
		"Size cap must be 0 (none) to 4000000 MB"
	n_max=$_r
	field_num "${Q_min_free_mb-}" "${Q_min_free_mb+x}" "$s_min_free_mb" 0 100000 \
		"Free space to keep must be 0 (none) to 100000 MB"
	n_free=$_r
	field_num "${Q_clip_max_mb-}" "${Q_clip_max_mb+x}" "$s_clip_max_mb" 0 4000000 \
		"Clip quota must be 0 (none) to 4000000 MB"
	n_cmax=$_r
	field_num "${Q_prebuffer_sec-}" "${Q_prebuffer_sec+x}" "$s_prebuffer_sec" 0 5 \
		"Pre-buffer must be 0 to 5 seconds"
	n_prebuf=$_r
	field_num "${Q_clip_length_sec-}" "${Q_clip_length_sec+x}" "$s_clip_length_sec" 5 3600 \
		"Clip length must be 5 to 3600 seconds"
	n_clip=$_r
	# Empty: rmr picks the path itself.
	n_path=${Q_storage_path-$s_storage_path}
	n_path=${n_path%/}
	[ "$n_path" = "${s_storage_path%/}" ] && n_path=$s_storage_path
	if [ -n "$n_path" ] && [ "$n_path" != "$s_storage_path" ]; then
		valid_path "$n_path" ||
			json_error 422 "Storage path must be a folder under /mnt/, its names made of letters, digits, dot, dash and underscore" "422 Unprocessable Entity"
	fi

	write_failed=
	changed=
	set_key mode "$s_mode" "$n_mode"
	set_key stream "$s_stream" "$n_stream"
	set_key audio "$s_audio" "$n_audio"
	set_key segment_minutes "$s_segment_minutes" "$n_segment"
	set_key storage_path "$s_storage_path" "$n_path"
	set_key max_storage_mb "$s_max_storage_mb" "$n_max"
	set_key min_free_mb "$s_min_free_mb" "$n_free"
	set_key clip_max_mb "$s_clip_max_mb" "$n_cmax"
	set_key prebuffer_sec "$s_prebuffer_sec" "$n_prebuf"
	set_key clip_length_sec "$s_clip_length_sec" "$n_clip"
	set_key enabled "$s_enabled" "$n_enabled"
	[ -z "$write_failed" ] ||
		json_error 500 "Could not write the configuration; nothing was restarted" "500 Internal Server Error"

	msg="Recording settings saved"
	{ [ "$n_enabled" = true ] || [ "$tl_enabled" = true ]; } && want=true
	if pidof rmr >/dev/null 2>&1; then
		if [ "$want" != true ]; then
			if stop_daemon rmr; then
				msg="$msg; the recorder stopped (recording and timelapse are off)."
			else
				msg="$msg, but the recorder could not be stopped; see the log."
			fi
		elif [ -n "$changed" ]; then
			# An rmr just started by S31raptor's watcher may refuse a restart.
			if restart_rmr || { stop_daemon rmr && start_daemon rmr; }; then
				msg="$msg; the recorder restarted to apply them (a file in progress was closed and a new one started)."
			else
				msg="$msg, but the recorder did not restart; see the log."
			fi
		else
			msg="$msg; nothing changed for the recorder."
		fi
	elif [ "$want" = true ]; then
		if start_daemon rmr; then
			msg="$msg; the recorder started."
		else
			msg="$msg, but the recorder did not start; see the log."
		fi
	else
		msg="$msg."
	fi
	# These writes bypass agentctl; drop its cached reads and the heartbeat
	# copy, which an answer built while rmr was starting would outlive.
	if [ -n "$changed" ] && command -v agentctl >/dev/null 2>&1; then
		agentctl invalidate >/dev/null 2>&1 || true
	fi
	send_state "$msg"
}

case "${REQUEST_METHOD:-GET}" in
	GET | HEAD)
		parse_pairs "${QUERY_STRING:-}"
		if [ -n "${Q_file:-}" ]; then
			send_file "$Q_file" "${Q_dl:-}"
		elif [ -n "${Q_list:-}" ]; then
			send_list "$Q_list" "${Q_day:-}"
		elif [ -n "${Q_usage:-}" ]; then
			send_usage
		fi
		load_settings
		set_base
		base_ok && index_warm
		send_state ""
		;;
	POST)
		length=${CONTENT_LENGTH:-0}
		case "$length" in
			'' | *[!0-9]*) length=0 ;;
		esac
		[ "$length" -le 4096 ] || json_error 413 "Request too large" "413 Payload Too Large"
		body=
		[ "$length" -gt 0 ] && body=$(head -c "$length")
		parse_pairs "$body"
		case "${Q_action:-}" in
			save) do_save ;;
			delete) do_delete ;;
			*) json_error 400 "Unknown action" ;;
		esac
		;;
	*)
		json_error 405 "Method not allowed" "405 Method Not Allowed"
		;;
esac
