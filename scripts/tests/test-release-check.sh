#!/bin/sh
# Host test of the two lookups of the newest release on GitHub: the check of
# ha-state (thingino-ha) and latest_release_tag of sysupgrade. Both must get
# past the redirect of a renamed repository, and an answer without a release
# must not become a version.
# Usage: sh scripts/tests/test-release-check.sh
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

# curl prints the first answer, and with -L the second one: after it for the
# headers (-I), in place of it for a body.
mkdir "$T/bin"
cat >"$T/bin/curl" <<EOF
#!/bin/sh
case "\$1" in
	*I*L*) cat "$T/first" "$T/second" ;;
	*I*) cat "$T/first" ;;
	*L*) cat "$T/second" ;;
	*) cat "$T/first" ;;
esac
EOF
chmod +x "$T/bin/curl"
PATH="$T/bin:$PATH"

cat >"$T/ha-common" <<EOF
HA_CAMERA_ID=cam
HA_MQTT_HOST=localhost
ha_entity_enabled() { [ "\$1" = ota ]; }
ha_cfg() { :; }
ha_avail_online() { :; }
ha_pub_begin() { :; }
ha_pub_flush() { :; }
ha_pub_state() { [ "\$1" = firmware_latest ] && echo "\$2" >"$T/latest"; }
EOF
sed -e "s#/usr/share/ha-common#$T/ha-common#" -e "s#/tmp/ha_ota_cache_#$T/cache_#" \
	"$WT/package/thingino-ha/files/ha-state" >"$T/ha-state"

# One run with no cached release and a check that is due
ha_latest() {
	rm -rf "$T/latest" "$T/cache_cam"
	mkdir "$T/cache_cam"
	echo 1 >"$T/cache_cam/next_check_epoch"
	sh "$T/ha-state" force >/dev/null 2>&1
	cat "$T/latest" 2>/dev/null
}

moved() {
	printf 'HTTP/1.1 301 Moved Permanently\r\n'
	printf 'Location: https://github.com/new/name/releases/latest\r\n\r\n'
}
found() {
	printf 'HTTP/2 302\r\n'
	printf 'location: https://github.com/new/name/releases/tag/firmware-2026-12-13\r\n\r\n'
}
page() { printf 'HTTP/2 200\r\ncontent-type: text/html\r\n\r\n'; }

found >"$T/first"
page >"$T/second"
result "ha-state: the tag of the newest release" "$(ha_latest)" firmware-2026-12-13

moved >"$T/first"
{
	found
	page
} >"$T/second"
result "ha-state: the repository was renamed" "$(ha_latest)" firmware-2026-12-13

printf 'HTTP/2 302\r\nlocation: https://github.com/login\r\n\r\n' >"$T/first"
page >"$T/second"
result "ha-state: a redirect to no release" "$(ha_latest)" unknown

: >"$T/first"
: >"$T/second"
result "ha-state: no answer" "$(ha_latest)" unknown

# shellcheck disable=SC2034 # read by the latest_release_tag() below
GITHUB_API_URL=https://api.github.com
eval "$(sed -n '/^latest_release_tag() {/,/^}/p' \
	"$WT/package/thingino-sysupgrade/files/sysupgrade")"

bin=https://github.com/new/name/releases/download/ciao-2026-12-13/thingino-cam.bin
printf '{\n  "message": "Moved Permanently"\n}\n' >"$T/first"
printf '"browser_download_url": "%s"\n' "$bin" "$bin.sha256sum" >"$T/second"
result "sysupgrade: the repository was renamed" \
	"$(latest_release_tag ciao cam)" ciao-2026-12-13
result "sysupgrade: no release of the channel" "$(latest_release_tag other cam)" ""

echo "$PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
