#!/bin/sh
#
# Compile-check the recently bumped Wi-Fi drivers one at a time.
#
# Exactly one Thingino Wi-Fi driver may be enabled per image
# (package/wifi/wifi.mk stops on anything else), so the driver under test is
# switched through a scratch THINGINO_USER_DIR fragment. The config assembler
# appends user fragments after the camera defconfig, so the last assignment
# wins and the profile's own driver is replaced.
#
# The kernel is reconfigured only when the driver changes its
# LINUX_CONFIG_FIXUPS group: drivers in one group share a kernel .config, and
# a module built against a kernel configured for another group fails for
# reasons that have nothing to do with the package. Reconfigure, not rebuild:
# the fixups run in the kernel's configure step.
#
# Usage: scripts/qa-wifi-sweep.sh [driver...]
#   QA_DRIVERS  override the default driver list
#   QA_OUT      scratch dir for the user fragment and logs (default /tmp/qa-wifi)
#   QA_DRY=1    print the commands instead of running them
#
# Exit: 0 when every step ran (the summary reports pass/fail), 1 on any FAIL.

set -eu

TOP=$(cd "$(dirname "$0")/.." && pwd)
cd "$TOP"

OUT=${QA_OUT:-/tmp/qa-wifi}
USERDIR=$OUT/user
LOGDIR=$OUT/logs
SUMMARY=$OUT/summary.txt
DRY=${QA_DRY:-0}

# Group A and A2 are exercised on the T31X/3.10 profile (its defconfig names
# atbm6031). Group C's driver needs the kernel's cfg80211 and mac80211 off,
# which is only exercised on the T32LQ/4.4 profile that ships it.
T31_PROFILE=qa_prudynt_t31x_gc2053_atbm6031
T32_PROFILE=qa_wifi6162u_t32lq_sc4336p_atbm6162u
T31_DRIVER=atbm6031
T32_DRIVER=atbm6162u

if [ $# -gt 0 ]; then
	DRIVERS=$*
elif [ -n "${QA_DRIVERS:-}" ]; then
	DRIVERS=$QA_DRIVERS
else
	DRIVERS="atbm6012b atbm6012bx atbm6031 atbm6031x atbm6032 atbm6032x
             atbm6132cu atbm6132s atbm6132u atbm6162s atbm6062s atbm6062u
             atbm6162u ssw101b"
fi

# Kernel fixup group of a driver, read from its .mk rather than kept in a table
# here:
#   A  enables CONFIG_CFG80211=y and CONFIG_MAC80211=y (kernel's stack, built in)
#   A2 enables CONFIG_CFG80211=m and CONFIG_MAC80211=y (kernel's stack, module)
#   B  disables CONFIG_CFG80211, keeps CONFIG_MAC80211
#   C  disables both (driver carries full backports)
# "?" means the .mk does not look the way this expects, and the sweep then
# reconfigures the kernel for that driver instead of assuming it shares one.
kernel_group() {
	_mk=package/wifi-$1/wifi-$1.mk
	if [ ! -f "$_mk" ]; then
		echo "?"
		return
	fi
	_fixups=$(sed -n '/LINUX_CONFIG_FIXUPS/,/^endef/p' "$_mk")
	if printf '%s\n' "$_fixups" | grep -q 'DISABLE_OPT,CONFIG_CFG80211'; then
		if printf '%s\n' "$_fixups" | grep -q 'DISABLE_OPT,CONFIG_MAC80211'; then
			echo C
		else
			echo B
		fi
	elif printf '%s\n' "$_fixups" | grep -q 'CONFIG_CFG80211,m'; then
		echo A2
	elif printf '%s\n' "$_fixups" | grep -q 'CONFIG_CFG80211,y'; then
		echo A
	else
		echo "?"
	fi
}

profile_for() {
	if [ "$(kernel_group "$1")" = C ]; then
		echo "$T32_PROFILE"
	else
		echo "$T31_PROFILE"
	fi
}

profile_driver() {
	if [ "$1" = "$T32_PROFILE" ]; then
		echo "$T32_DRIVER"
	else
		echo "$T31_DRIVER"
	fi
}

qa_make() {
	_profile=$1
	_target=$2
	_log=$3
	_cmd="GROUP=testing CAMERA=$_profile THINGINO_USER_DIR=$USERDIR make $_target"
	if [ "$DRY" = 1 ]; then
		printf 'would: %s > %s\n' "$_cmd" "$_log"
		return 0
	fi
	if env GROUP=testing CAMERA="$_profile" THINGINO_USER_DIR="$USERDIR" \
		make "$_target" >"$_log" 2>&1; then
		return 0
	fi
	return 1
}

step() {
	_label=$1
	_profile=$2
	_target=$3
	_log=$4
	printf '=> %s\n' "$_label"
	if qa_make "$_profile" "$_target" "$_log"; then
		printf '   ok %s\n' "$_log"
		printf 'PASS %s\n' "$_label" >>"$SUMMARY"
		return 0
	fi
	printf '   FAIL %s\n' "$_log"
	tail -n 30 "$_log" 2>/dev/null || true
	printf 'FAIL %s\n' "$_label" >>"$SUMMARY"
	return 0
}

mkdir -p "$USERDIR/common" "$LOGDIR"
: >"$SUMMARY"

current_profile=
current_group=
skip_profiles=" "

for drv in $DRIVERS; do
	if [ ! -d "package/wifi-$drv" ]; then
		printf 'skip %s: package/wifi-%s does not exist\n' "$drv" "$drv" >&2
		continue
	fi

	group=$(kernel_group "$drv")
	profile=$(profile_for "$drv")

	case "$skip_profiles" in
		*" $profile "*) continue ;;
	esac

	# One baseline build per profile: it compiles the shared package set and
	# leaves a kernel tree configured for the driver its defconfig names.
	if [ "$profile" != "$current_profile" ]; then
		printf '\n### profile %s\n' "$profile"
		# The baseline must build with the profile's own driver, so drop the
		# previous driver's override first.
		: >"$USERDIR/common/local.fragment"
		if [ ! -f "$OUT/.built-$profile" ]; then
			step "baseline $profile" "$profile" fast \
				"$LOGDIR/$profile.fast.log"
			if grep -q "^FAIL baseline $profile$" "$SUMMARY"; then
				printf 'baseline %s failed; its drivers are not attributable\n' \
					"$profile" >&2
				skip_profiles="$skip_profiles$profile "
				current_profile=$profile
				current_group=
				continue
			fi
			[ "$DRY" = 1 ] || : >"$OUT/.built-$profile"
		fi
		current_profile=$profile
		current_group=$(kernel_group "$(profile_driver "$profile")")
	fi

	# Switch the driver in the scratch user fragment. The camera defconfig is
	# written first, this fragment last, so the last assignment wins.
	drv_sym=$(printf '%s' "$drv" | tr '[:lower:]' '[:upper:]')
	t31_sym=$(printf '%s' "$T31_DRIVER" | tr '[:lower:]' '[:upper:]')
	t32_sym=$(printf '%s' "$T32_DRIVER" | tr '[:lower:]' '[:upper:]')
	{
		printf '# BR2_PACKAGE_WIFI_%s is not set\n' "$t31_sym"
		printf '# BR2_PACKAGE_WIFI_%s is not set\n' "$t32_sym"
		printf 'BR2_PACKAGE_WIFI_%s=y\n' "$drv_sym"
	} >"$USERDIR/common/local.fragment"

	step "config $drv" "$profile" defconfig "$LOGDIR/$drv.config.log"

	if [ "$group" != "$current_group" ]; then
		step "kernel for group $group ($drv)" "$profile" br-linux-reconfigure \
			"$LOGDIR/$drv.kernel.log"
		current_group=$group
	fi

	step "driver $drv" "$profile" "br-wifi-$drv-rebuild" "$LOGDIR/$drv.log"
done

printf '\n=== summary ===\n'
cat "$SUMMARY"
if grep -q '^FAIL ' "$SUMMARY"; then
	exit 1
fi
