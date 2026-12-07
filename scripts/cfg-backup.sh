#!/bin/sh
# shellcheck shell=bash
# cfg-backup - read/write config tarball to the raw 64KB backup MTD partition
#
# Usage:
#   cfg-backup write [paths...]    (defaults to /etc/cfg-backup.list)
#   cfg-backup restore
#
# Header (64 bytes, text):
#   THNG_BCKUP\n
#   size=<decimal>\n
#   md5=<32 hex>\n
#   (padded with \n)
#
# Payload: tar, gzipped when gzip is available. Restore accepts both forms:
# busybox tar cannot auto-detect compression, so the gzip magic decides.

set -e

MTD=${CFG_BACKUP_MTD:-}
HEADER_SIZE=64
MAX_PAYLOAD=$((65536 - HEADER_SIZE))
LIST_FILE=/etc/cfg-backup.list

die() {
	echo "cfg-backup: $*" >&2
	exit 1
}

# Resolve the backup MTD partition by name - partition numbers are not
# stable across flash layouts (NOR vs NAND). $CFG_BACKUP_MTD overrides.
if [ -z "$MTD" ]; then
	_name=$(awk -F: '/"backup"$/{print $1}' /proc/mtd)
	[ -n "$_name" ] || die "no backup MTD partition on this board"
	MTD="/dev/$_name"
fi
[ -e "$MTD" ] || die "backup MTD partition not found ($MTD)"

# Try to erase the MTD partition. Uses flash_eraseall (whole partition)
# or flash_erase (count blocks to cover the partition size).
do_erase() {
	if command -v flash_eraseall >/dev/null 2>&1; then
		flash_eraseall "$MTD" 2>/dev/null || true
	elif command -v flash_erase >/dev/null 2>&1; then
		# Erase enough blocks to cover the full partition
		local eb_sz count
		eb_sz=$(awk "/^$(basename "$MTD"):/{print \$3}" /proc/mtd)
		eb_sz=$((0x$eb_sz))
		count=$((65536 / eb_sz))
		flash_erase "$MTD" 0 "$count" 2>/dev/null || true
	fi
}

do_write() {
	if [ $# -eq 0 ]; then
		[ -f "$LIST_FILE" ] || die "no paths given and $LIST_FILE not found"
		# Read paths from list file, skipping comments and blank lines.
		# Always include the list file itself first.
		set -- "$LIST_FILE"
		while IFS= read -r line; do
			line=$(echo "$line" | sed 's/#.*//; s/^[[:space:]]*//; s/[[:space:]]*$//')
			[ -n "$line" ] && set -- "$@" "$line"
		done <"$LIST_FILE"
	else
		# CLI paths given - still prepend the list file so backups are
		# self-describing.
		set -- "$LIST_FILE" "$@"
	fi

	# Drop paths that do not exist so tar does not abort midway
	# (the default list may name files a given camera does not have).
	_count=$#
	_i=0
	while [ "$_i" -lt "$_count" ]; do
		_p=$1
		shift
		if [ -e "$_p" ]; then
			set -- "$@" "$_p"
		else
			echo "cfg-backup: skipping missing path: $_p" >&2
		fi
		_i=$((_i + 1))
	done
	[ $# -gt 0 ] || die "nothing to back up"

	tmpd=$(mktemp -d)
	trap 'rm -rf "$tmpd"' EXIT

	tar cf "$tmpd/payload" "$@" 2>/dev/null || die "tar failed"

	if command -v gzip >/dev/null 2>&1; then
		gzip -c "$tmpd/payload" >"$tmpd/payload.gz" || die "gzip failed"
		mv "$tmpd/payload.gz" "$tmpd/payload"
	fi

	sz=$(stat -c%s "$tmpd/payload" 2>/dev/null) || sz=$(wc -c <"$tmpd/payload")
	[ "$sz" -le "$MAX_PAYLOAD" ] ||
		die "backup too large: $sz bytes (max $MAX_PAYLOAD)"

	md5=$(md5sum "$tmpd/payload" | awk '{print $1}')

	# Build 64-byte text header
	# Build header, then pad to exactly HEADER_SIZE bytes
	printf 'THNG_BCKUP\nsize=%d\nmd5=%s\n' "$sz" "$md5" >"$tmpd/header"
	local actual pad
	actual=$(stat -c%s "$tmpd/header" 2>/dev/null) || actual=$(wc -c <"$tmpd/header")
	pad=$((HEADER_SIZE - actual))
	[ "$pad" -gt 0 ] && dd if=/dev/zero bs=1 count=$pad 2>/dev/null | tr '\0' '\n' >>"$tmpd/header"

	# Build combined header+payload file for flashcp
	cat "$tmpd/header" "$tmpd/payload" >"$tmpd/combined"

	do_erase
	flashcp -v "$tmpd/combined" "$MTD" 2>/dev/null

	echo "cfg-backup: $sz bytes written to $MTD"
}

do_restore() {
	tmpd=$(mktemp -d)
	trap 'rm -rf "$tmpd"' EXIT

	dd if="$MTD" of="$tmpd/full" bs=65536 count=1 2>/dev/null

	# Check magic
	magic=$(dd if="$tmpd/full" bs=10 count=1 2>/dev/null | tr -d '\n\0')
	[ "$magic" = "THNG_BCKUP" ] || die "no valid backup found on $MTD"

	header=$(dd if="$tmpd/full" bs="$HEADER_SIZE" count=1 2>/dev/null)
	sz=$(echo "$header" | grep '^size=' | sed 's/^size=//')
	stored_md5=$(echo "$header" | grep '^md5=' | sed 's/^md5=//')

	[ -n "$sz" ] && [ -n "$stored_md5" ] || die "corrupt backup header"
	[ "$sz" -le "$MAX_PAYLOAD" ] || die "stored size $sz exceeds max $MAX_PAYLOAD"

	dd if="$tmpd/full" of="$tmpd/payload" bs=1 skip="$HEADER_SIZE" count="$sz" 2>/dev/null
	computed_md5=$(md5sum "$tmpd/payload" | awk '{print $1}')

	[ "$stored_md5" = "$computed_md5" ] || die "MD5 mismatch - backup is corrupt"

	payload="$tmpd/payload"
	# Detect gzip by attempting decompression. busybox od has no -A
	# option (CONFIG_DESKTOP off), so magic sniffing with od is not
	# portable here. A plain-tar payload makes gzip -dc fail, and we
	# fall through to tar as-is.
	if gzip -dc "$payload" >"$tmpd/payload.tar" 2>/dev/null; then
		payload="$tmpd/payload.tar"
	fi

	# List the payload first so a legacy full thingino.json can be pulled
	# out without extracting it over the tmpfs working config.
	members="$tmpd/members"
	tar tf "$payload" >"$members" 2>/dev/null || die "tar list failed"
	legacy_member=$(grep -E '^(\./|/)?etc/thingino\.json$' "$members" | head -n1)
	user_member=$(grep -E '^(\./|/)?etc/thingino\.user\.json$' "$members" | head -n1)

	# Extract every other member as before. The runtime thingino.json is
	# never restored over /etc, and both user-delta forms are merged below.
	set --
	while IFS= read -r member; do
		[ -n "$member" ] || continue
		case "$member" in
			etc/thingino.json | ./etc/thingino.json | /etc/thingino.json | \
				etc/thingino.user.json | ./etc/thingino.user.json | /etc/thingino.user.json)
				continue
				;;
		esac
		set -- "$@" "$member"
	done <"$members"
	[ $# -eq 0 ] || tar xf "$payload" -C / "$@" || die "tar extract failed"

	# The image can ship a user delta of its own. Merge the backup delta
	# over it so a build-time user layer is not shadowed by the device's.
	merge_user_delta() {
		local src="$1" base tmp
		[ -s "$src" ] || return 0
		command -v jct >/dev/null 2>&1 || return 0
		base=/etc/thingino.user.json
		tmp="$tmpd/thingino.user.merge"
		if [ -s "$base" ]; then
			cp "$base" "$tmp" || return 1
		else
			printf '{}\n' >"$tmp" || return 1
		fi
		jct "$tmp" import "$src" >/dev/null 2>&1 || {
			rm -f "$tmp"
			return 1
		}
		cp "$tmp" "$base" || {
			rm -f "$tmp"
			return 1
		}
		rm -f "$tmp"
	}

	# Backups made before the thingino.json split carry the full config.
	# Turn it into a delta against the image before merging it.
	if [ -n "$legacy_member" ] && [ -f /rom/etc/thingino.json ] &&
		command -v jct >/dev/null 2>&1; then
		tar xOf "$payload" "$legacy_member" >"$tmpd/thingino.legacy.json" ||
			die "cannot extract legacy thingino.json"
		jct "$tmpd/thingino.legacy.json" export /rom/etc/thingino.json \
			>"$tmpd/thingino.user.json" 2>/dev/null ||
			die "cannot split the legacy thingino.json"
		merge_user_delta "$tmpd/thingino.user.json" ||
			die "cannot merge the legacy thingino.json"
	fi

	if [ -n "$user_member" ]; then
		tar xOf "$payload" "$user_member" >"$tmpd/thingino.user.backup.json" ||
			die "cannot extract thingino.user.json"
		merge_user_delta "$tmpd/thingino.user.backup.json" ||
			die "cannot merge thingino.user.json"
	fi

	# The restored delta must win over the working view generated earlier in
	# this boot.
	if [ -f /etc/thingino.user.json ]; then
		touch /etc/thingino.user.json
	fi
	if [ -x /usr/sbin/thingino-config ]; then
		/usr/sbin/thingino-config merge || true
	fi
	echo "cfg-backup: $sz bytes restored from $MTD"
}

case "${1:-}" in
	write)
		shift
		do_write "$@"
		;;
	restore) do_restore ;;
	*)
		echo "Usage: $0 write <paths...>" >&2
		echo "       $0 restore" >&2
		exit 1
		;;
esac
