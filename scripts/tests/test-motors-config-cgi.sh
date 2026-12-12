#!/bin/sh
# Host test of the motors settings form (json-motors-config.cgi of
# thingino-motors and of timps): which values it stores and which it refuses,
# and that reading the form leaves the shell's globbing as it found it.
# jct is a stand-in that keeps "key value" lines; auth.sh is stubbed.
# Usage: SH='<busybox> sh' sh scripts/tests/test-motors-config-cgi.sh
# The CGIs run under $SH (default sh); give SH='busybox sh' where sh is dash:
# dash's printf has no \x, so the form's %XX decoding is not exercised there.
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

mkdir "$T/bin"
cat >"$T/bin/jct" <<'EOF'
#!/bin/sh
# jct FILE get|set KEY [VALUE], kept as "KEY<TAB>VALUE" lines in $JCT_STORE
case "$2" in
	get) awk -F '\t' -v k="$3" '$1 == k { v = $2; f = 1 } END { if (f) print v }' "$JCT_STORE" ;;
	set) printf '%s\t%s\n' "$3" "$4" >>"$JCT_STORE" ;;
esac
EOF
printf '#!/bin/sh\nexit 0\n' >"$T/bin/motors"
chmod +x "$T/bin/jct" "$T/bin/motors"
printf 'require_auth() { :; }\n' >"$T/auth.sh"
PATH="$T/bin:$PATH"
export JCT_STORE="$T/store"

base='form=motors&steps_pan=4000&steps_tilt=2000&speed_pan=900&speed_tilt=900'
base="$base&accel_pan=0&accel_tilt=0&gpio_pan_1=1&gpio_pan_2=2&gpio_pan_3=3"
base="$base&gpio_pan_4=4&gpio_tilt_1=5&gpio_tilt_2=6&gpio_tilt_3=7&gpio_tilt_4=8"

# post CGI BODY: prints "stored" or "refused", and the stored line of $3 if given
post() {
	: >"$JCT_STORE"
	printf '%s' "$2" | CONTENT_LENGTH=${#2} REQUEST_METHOD=POST ${SH:-sh} "$1" >"$T/out" 2>/dev/null
	if grep -q '^Status: 200' "$T/out"; then
		printf 'stored'
		[ -n "${3:-}" ] && printf ' %s' "$(awk -F '\t' -v k="motors.$3" '$1 == k { print $2 }' "$JCT_STORE")"
	else
		printf 'refused'
	fi
}

for pkg in thingino-motors/files/www/x timps/files/www/motors-ui; do
	cgi=$WT/package/$pkg/json-motors-config.cgi
	sed "s#/var/www/x/auth.sh#$T/auth.sh#; s#^motors_config_file=.*#motors_config_file=$T/thingino.json#" "$cgi" >"$T/cgi"
	p=${pkg%%/*}
	result "$p: a valid form" "$(post "$T/cgi" "$base" speed_pan)" "stored 900"
	result "$p: speeds left empty" "$(post "$T/cgi" "$base&speed_pan=&speed_tilt=" speed_pan)" "stored "
	result "$p: a speed with an argument after it" "$(post "$T/cgi" "$base&speed_pan=900+-x+1")" refused
	result "$p: steps not a number" "$(post "$T/cgi" "$base&steps_pan=abc")" refused
	result "$p: steps with a module option after them" "$(post "$T/cgi" "$base&steps_pan=4000+vst1%3D9")" refused
	result "$p: steps zero" "$(post "$T/cgi" "$base&steps_tilt=0")" refused
	result "$p: steps with a leading zero" "$(post "$T/cgi" "$base&steps_pan=04000")" refused
	result "$p: steps of ten digits" "$(post "$T/cgi" "$base&steps_pan=1234567890")" refused
	result "$p: acceleration negative" "$(post "$T/cgi" "$base&accel_pan=-1")" refused
	result "$p: acceleration left out" "$(post "$T/cgi" "form=motors&steps_pan=4000&steps_tilt=2000&gpio_pan_1=1&gpio_pan_2=2&gpio_pan_3=3&gpio_pan_4=4&gpio_tilt_1=5&gpio_tilt_2=6&gpio_tilt_3=7&gpio_tilt_4=8" accel_pan)" "stored 0"
	result "$p: an initial position" "$(post "$T/cgi" "$base&pos_0_x=1200&pos_0_y=600" presets.0.x)" "stored 1200"
	result "$p: an initial position not a number" "$(post "$T/cgi" "$base&pos_0_x=1%3Breboot&pos_0_y=600")" refused
	result "$p: a negative initial position" "$(post "$T/cgi" "$base&pos_0_x=-12&pos_0_y=600" presets.0.x)" "stored -12"
	result "$p: an initial position of a lone minus" "$(post "$T/cgi" "$base&pos_0_x=-&pos_0_y=600")" refused
	result "$p: an initial position of -0" "$(post "$T/cgi" "$base&pos_0_x=-0&pos_0_y=600")" refused
	result "$p: one position field left empty" "$(post "$T/cgi" "$base&pos_0_x=&pos_0_y=600" presets.0.x)" "stored "
	result "$p: a speed of zero" "$(post "$T/cgi" "$base&speed_pan=0" speed_pan)" "stored 0"
	result "$p: a decimal speed" "$(post "$T/cgi" "$base&speed_pan=1.5")" refused
	result "$p: a GPIO pin with a leading zero" "$(post "$T/cgi" "$base&gpio_pan_1=054")" refused
	result "$p: a GPIO pin of ten digits" "$(post "$T/cgi" "$base&gpio_pan_1=1234567890")" refused
	result "$p: a GPIO pin of 0 and one of -1" "$(post "$T/cgi" "$base&gpio_pan_1=0&gpio_tilt_4=-1" gpio_tilt)" "stored 5 6 7 -1"

	# the PTZ settings modal's speed: digits, no leading zero, else ignored
	sed "s#/var/www/x/auth.sh#$T/auth.sh#" "$WT/package/$pkg/json-motor-params.cgi" >"$T/pcgi"
	result "$p params: a speed" "$(post "$T/pcgi" 'speed_pan=950' speed_pan)" "stored 950"
	result "$p params: a speed with a leading zero is ignored" "$(post "$T/pcgi" 'speed_pan=0950' speed_pan)" "stored "
	result "$p params: a speed not a number is ignored" "$(post "$T/pcgi" 'speed_tilt=9x' speed_tilt)" "stored "

	# read_post_data, in both CGIs, restores the caller's globbing either way
	for c in json-motors-config.cgi json-motor-params.cgi; do
		sed -n '/^read_post_data() {/,/^}/p;/^urldecode() {/,/^}/p' "$WT/package/$pkg/$c" >"$T/fn.sh"
		for start in +f -f; do
			got=$(printf 'a=1' | CONTENT_LENGTH=3 ${SH:-sh} -c ". '$T/fn.sh'; set $start; read_post_data; case \$- in *f*) echo off ;; *) echo on ;; esac")
			[ "$start" = -f ] && want=off || want=on
			result "$p $c: globbing $want before the form, $want after" "$got" "$want"
		done
	done
done

echo "pass=$PASS fail=$FAIL"
[ "$FAIL" -eq 0 ]
