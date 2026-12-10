#!/bin/bash
# shellcheck disable=SC2034
# SC2034: the globals set below are read by the extracted fw_ota.sh functions.

# Regression test for the firmware staging logic in scripts/fw_ota.sh
# (SD card probe, /tmp fallback, one retry via /tmp). No device needed:
# the functions are extracted from fw_ota.sh and run with stubbed
# remote_run/remote_copy.

set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FW_OTA="$SCRIPT_DIR/fw_ota.sh"

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

# Extract the named top-level functions of fw_ota.sh into one file.
extract_functions() {
	local name
	for name in "$@"; do
		awk -v n="$name" '$0 == n "() {" { p = 1 } p { print } p && $0 == "}" { p = 0 }' "$FW_OTA"
	done
}

extract_functions is_integer select_remote_fw_path prepare_upload_memory \
	check_and_free_space upload_firmware >"$WORK/funcs.sh"
[ -s "$WORK/funcs.sh" ] || { echo "FAIL: could not extract functions from $FW_OTA"; exit 1; }
grep -q '^upload_firmware() {' "$WORK/funcs.sh" || { echo "FAIL: upload_firmware() missing in fw_ota.sh"; exit 1; }

head -c 1048576 /dev/zero >"$WORK/fw.bin"

# Stubs. SD_PROBE_OK / SD_COPY_OK / TMP_COPY_OK steer the fake device;
# COPIES records every upload destination directory.
die() {
	echo "DIE: $1"
	exit 1
}

remote_run() {
	case "$1" in
		*mountpoint*) [ "$SD_PROBE_OK" = 1 ] ;;
		*"df -k"*) echo 100000 ;;
		*) return 0 ;;
	esac
}

remote_mem_available_kb() {
	echo 100000
}

remote_copy() {
	local dir="${2#*:}"
	dir="${dir%/*}"
	echo "$dir" >>"$WORK/copies"
	case "$dir" in
		/mnt/mmcblk0p1) [ "$SD_COPY_OK" = 1 ] ;;
		*) [ "$TMP_COPY_OK" = 1 ] ;;
	esac
}

# shellcheck source=/dev/null
. "$WORK/funcs.sh"

pass=0
fail=0

# run_case NAME PROBE_OK SD_COPY_OK TMP_COPY_OK SKIP_SPACE_CHECK EXPECT_RC EXPECT_COPIES EXPECT_FINAL_DIR
run_case() {
	local name="$1" rc copies final
	SD_PROBE_OK="$2" SD_COPY_OK="$3" TMP_COPY_OK="$4" SKIP_SPACE_CHECK="$5"
	: >"$WORK/copies"
	(
		REMOTE_HOST=host
		REMOTE_FW_FILE=/tmp/fw.bin
		REMOTE_FW_DIR=/tmp
		FORCE_TMP_STAGING=0
		UPLOAD_FW_FILE="$WORK/fw.bin"
		if [ "$SKIP_SPACE_CHECK" = 1 ]; then
			select_remote_fw_path
			prepare_upload_memory
		else
			check_and_free_space
		fi
		upload_firmware
		echo "FINAL_DIR=$REMOTE_FW_DIR"
	) >"$WORK/out" 2>&1
	rc=$?
	copies=$(tr '\n' ' ' <"$WORK/copies" | sed 's/ $//')
	final=$(sed -n 's/^FINAL_DIR=//p' "$WORK/out")
	if [ "$rc" = "$6" ] && [ "$copies" = "$7" ] && { [ -z "$8" ] || [ "$final" = "$8" ]; }; then
		echo "PASS: $name"
		pass=$((pass + 1))
	else
		echo "FAIL: $name (rc=$rc want $6, copies='$copies' want '$7', dir='$final' want '$8')"
		fail=$((fail + 1))
	fi
}

SD=/mnt/mmcblk0p1

run_case "probe fails -> /tmp only"                  0 1 1 0 0 "/tmp"          /tmp
run_case "normal SD path -> single copy"             1 1 1 0 0 "$SD"           "$SD"
run_case "SD upload fails -> one retry via /tmp"     1 0 1 0 0 "$SD /tmp"      /tmp
run_case "SD upload fails, /tmp copy fails -> die"   1 0 0 0 1 "$SD /tmp"      ""
run_case "/tmp upload fails -> die, no retry"        0 1 0 0 1 "/tmp"          ""
run_case "-n: probe fails -> /tmp only"              0 1 1 1 0 "/tmp"          /tmp
run_case "-n: normal SD path -> single copy"         1 1 1 1 0 "$SD"           "$SD"
run_case "-n: SD upload fails -> one retry via /tmp" 1 0 1 1 0 "$SD /tmp"      /tmp
run_case "-n: SD and /tmp copy fail -> die"          1 0 0 1 1 "$SD /tmp"      ""

echo "$pass passed, $fail failed"
[ "$fail" -eq 0 ]
