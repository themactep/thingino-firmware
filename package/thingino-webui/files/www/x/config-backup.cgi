#!/bin/sh
# Export / import the cfg-backup.list file set as a gzip tarball.
# GET = download; POST = upload (raw gzip body, 1 MiB cap).
# BusyBox tar on this image has no -z: pipe through gzip.
# shellcheck disable=SC1091

. /var/www/x/auth.sh
require_auth

MAX_BYTES=1048576
LIST_FILE=/etc/cfg-backup.list

json_escape() {
	printf '%s' "$1" | sed \
		-e 's/\\/\\\\/g' \
		-e 's/"/\\"/g' \
		-e "s/\r/\\r/g" \
		-e "s/\n/\\n/g"
}

send_json() {
	status="${2:-200 OK}"
	printf 'Status: %s\r\n' "$status"
	printf 'Content-Type: application/json\r\n'
	printf 'Cache-Control: no-store\r\n'
	printf 'Pragma: no-cache\r\n'
	printf 'Connection: close\r\n\r\n'
	printf '%s\n' "$1"
	exit 0
}

json_error() {
	code="${1:-400}"
	message="$2"
	send_json "{\"error\":{\"code\":$code,\"message\":\"$(json_escape "$message")\"}}" "${3:-400 Bad Request}"
}

# Print whitelist entries as / -rooted paths, one per line.
whitelist_paths() {
	printf '%s\n' /etc/cfg-backup.list /etc/thingino.json /etc/raptor.conf
	[ -f "$LIST_FILE" ] || return 0
	while IFS= read -r line || [ -n "$line" ]; do
		case "$line" in
			"" | \#*) continue ;;
		esac
		case "$line" in
			/*) printf '%s\n' "$line" ;;
			*) printf '/%s\n' "$line" ;;
		esac
	done <"$LIST_FILE"
}

# Normalize an archive member to a / -rooted path, or empty if unsafe.
normalize_member() {
	p=$1
	# drop trailing slashes (directories)
	while [ "$p" != "/" ] && [ -z "${p##*/}" ]; do
		p=${p%/}
	done
	case "$p" in
		"" | *..* | *\\* | *[[:space:]]*)
			printf ''
			return 1
			;;
	esac
	# strip leading ./
	while [ "${p#./}" != "$p" ]; do
		p=${p#./}
	done
	case "$p" in
		/*) ;;
		*) p="/$p" ;;
	esac
	# collapse //
	old=
	while [ "$old" != "$p" ]; do
		old=$p
		p=$(printf '%s' "$p" | sed 's,//,/,g')
	done
	[ -n "$p" ] && [ "$p" != "/" ] || {
		printf ''
		return 1
	}
	printf '%s' "$p"
}

# 0 if $1 (/path) is an exact whitelist entry or under a listed directory.
path_allowed() {
	want=$1
	whitelist_paths | awk -v want="$want" '
		{
			gsub(/\/$/, "", $0)
			if ($0 == want) { found=1; exit }
			# directory prefix, with a path separator so /etc/wpa
			# does not match /etc/wpa_supplicant.conf as a parent.
			if (index(want, $0 "/") == 1) { found=1; exit }
		}
		END { exit found ? 0 : 1 }
	'
}

build_export_list() {
	# stdout: relative paths (etc/hostname) for existing whitelist files/dirs
	whitelist_paths | awk '
		NF {
			gsub(/\/$/, "", $0)
			if (!seen[$0]++) print $0
		}
	' | while IFS= read -r abs; do
		[ -e "$abs" ] || continue
		printf '%s\n' "${abs#/}"
	done
}

do_export() {
	list=$(mktemp /tmp/cfg-exp-list.XXXXXX) || json_error 500 "Unable to allocate temp file" "500 Internal Server Error"
	tgz=$(mktemp /tmp/cfg-exp.XXXXXX) || {
		rm -f "$list"
		json_error 500 "Unable to allocate temp file" "500 Internal Server Error"
	}
	trap 'rm -f "$list" "$tgz"' EXIT INT TERM
	umask 077
	if ! build_export_list >"$list"; then
		json_error 500 "Failed to build file list" "500 Internal Server Error"
	fi
	[ -s "$list" ] || json_error 404 "No cfg-backup files found" "404 Not Found"
	# BusyBox tar: no -z
	if ! tar -c -C / -T "$list" | gzip -c >"$tgz"; then
		json_error 500 "Failed to build archive" "500 Internal Server Error"
	fi
	size=$(wc -c <"$tgz" | tr -d ' ')
	host=$(cat /etc/hostname 2>/dev/null | tr -d '\n\r ')
	[ -n "$host" ] || host=thingino
	stamp=$(date +%Y%m%d-%H%M%S)
	name="thingino-config-${host}-${stamp}.tgz"
	printf 'Status: 200 OK\r\n'
	printf 'Content-Type: application/gzip\r\n'
	printf 'Content-Disposition: attachment; filename="%s"\r\n' "$name"
	printf 'Content-Length: %s\r\n' "$size"
	printf 'Cache-Control: no-store\r\n'
	printf 'Pragma: no-cache\r\n'
	printf 'Connection: close\r\n\r\n'
	cat "$tgz"
	exit 0
}

do_import() {
	case "${CONTENT_LENGTH:-}" in
		"" | *[!0-9]*) json_error 411 "Content-Length required" "411 Length Required" ;;
	esac
	[ "$CONTENT_LENGTH" -gt 0 ] 2>/dev/null || json_error 411 "Empty upload" "411 Length Required"
	[ "$CONTENT_LENGTH" -le "$MAX_BYTES" ] 2>/dev/null || json_error 413 "Archive exceeds 1 MiB limit" "413 Payload Too Large"

	tgz=$(mktemp /tmp/cfg-imp.XXXXXX) || json_error 500 "Unable to allocate temp file" "500 Internal Server Error"
	stage=$(mktemp -d /tmp/cfg-imp-stage.XXXXXX) || {
		rm -f "$tgz"
		json_error 500 "Unable to allocate staging dir" "500 Internal Server Error"
	}
	members=$(mktemp /tmp/cfg-imp-members.XXXXXX) || {
		rm -rf "$stage"
		rm -f "$tgz"
		json_error 500 "Unable to allocate temp file" "500 Internal Server Error"
	}
	trap 'rm -rf "$stage"; rm -f "$tgz" "$members"' EXIT INT TERM
	umask 077

	# Read exactly CONTENT_LENGTH bytes (reject a short body).
	dd if=/dev/stdin of="$tgz" bs=1 count="$CONTENT_LENGTH" 2>/dev/null ||
		json_error 400 "Failed to read upload" "400 Bad Request"
	got=$(wc -c <"$tgz" | tr -d ' ')
	[ "$got" -eq "$CONTENT_LENGTH" ] || json_error 400 "Short upload" "400 Bad Request"

	magic=$(dd if="$tgz" bs=2 count=1 2>/dev/null | hexdump -e '1/1 "%02x"')
	[ "$magic" = "1f8b" ] || json_error 415 "Not a gzip archive" "415 Unsupported Media Type"

	if ! gzip -dc "$tgz" | tar -tv >"$members"; then
		json_error 400 "Invalid or corrupt tar" "400 Bad Request"
	fi

	safe_rel=""
	safe_abs=""
	nfiles=0
	while IFS= read -r line || [ -n "$line" ]; do
		[ -n "$line" ] || continue
		# busybox tar -tv: "drwxr-xr-x 0/0 0 date path" or "-rw-... 0/0 size date path"
		# and sometimes "lrwxrwxrwx ... path -> target"
		typec=$(printf '%s' "$line" | cut -c1)
		# Path is the last field, but link lines have " -> ".
		path=$(printf '%s' "$line" | awk '{
			for (i=1;i<=NF;i++) if ($i=="->") { print $(i-1); exit }
			print $NF
		}')
		case "$typec" in
			d) continue ;;
			-) ;;
			*) json_error 400 "Archive contains a non-regular member: $path" "400 Bad Request" ;;
		esac
		abs=$(normalize_member "$path") || json_error 400 "Unsafe path in archive: $path" "400 Bad Request"
		[ -n "$abs" ] || json_error 400 "Unsafe path in archive: $path" "400 Bad Request"
		path_allowed "$abs" || json_error 400 "Path not in cfg-backup.list: $abs" "400 Bad Request"
		rel=${abs#/}
		# reject if already listed? allow, last wins
		safe_rel="$safe_rel $rel"
		safe_abs="$safe_abs $abs"
		nfiles=$((nfiles + 1))
	done <"$members"

	[ "$nfiles" -gt 0 ] || json_error 400 "Archive has no files" "400 Bad Request"

	# Backup current files first (same set that is being replaced, plus
	# whatever currently exists from the whitelist).
	stamp=$(date +%Y%m%d-%H%M%S)
	bak="/root/cfg-import-bak-${stamp}.tgz"
	curlist=$(mktemp /tmp/cfg-imp-cur.XXXXXX) || json_error 500 "Unable to allocate temp file" "500 Internal Server Error"
	build_export_list >"$curlist"
	if [ -s "$curlist" ]; then
		tar -c -C / -T "$curlist" | gzip -c >"$bak" || {
			rm -f "$curlist" "$bak"
			json_error 500 "Failed to write pre-import backup" "500 Internal Server Error"
		}
		chmod 0600 "$bak"
	fi
	rm -f "$curlist"

	# Extract only the validated members into the staging directory.
	# shellcheck disable=SC2086
	if ! gzip -dc "$tgz" | tar -x -C "$stage" $safe_rel; then
		json_error 500 "Failed to extract archive" "500 Internal Server Error"
	fi

	applied=""
	comma=""
	for abs in $safe_abs; do
		rel=${abs#/}
		src="$stage/$rel"
		if [ -L "$src" ]; then
			json_error 400 "Refusing symlink in archive: $abs" "400 Bad Request"
		fi
		[ -f "$src" ] || json_error 500 "Missing extracted file: $abs" "500 Internal Server Error"
		# If destination is a symlink, only write if the real path is allowed.
		if [ -L "$abs" ]; then
			real=$(readlink -f "$abs" 2>/dev/null || true)
			if [ -z "$real" ] || ! path_allowed "$real"; then
				json_error 400 "Refusing to overwrite symlink outside the whitelist: $abs" "400 Bad Request"
			fi
		fi
		mkdir -p "$(dirname "$abs")" || json_error 500 "Failed to create $(dirname "$abs")" "500 Internal Server Error"
		cp -p "$src" "$abs" || json_error 500 "Failed to install $abs" "500 Internal Server Error"
		applied="${applied}${comma}\"$(json_escape "$abs")\""
		comma=","
	done

	send_json "{\"ok\":true,\"applied\":[$applied],\"backup\":\"$(json_escape "$bak")\",\"reboot\":\"/x/reboot.cgi\"}"
}

case "${REQUEST_METHOD:-GET}" in
	GET | "")
		do_export
		;;
	POST)
		do_import
		;;
	*)
		json_error 405 "Method not allowed" "405 Method Not Allowed"
		;;
esac
