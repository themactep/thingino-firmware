#!/bin/bash
# shellcheck disable=SC2086
# All variables are BR2_* or TARGET_DIR from Buildroot make environment;
# dep_check.sh guarantees paths are free of spaces and special characters.
#
# RootFS helper
#

set -euo pipefail

BOOTLOADER=$(echo ${BR2_TARGET_UBOOT_BOARD_DEFCONFIG:-$BR2_TARGET_UBOOT_BOARDNAME} | tr -d '"')

# Preset the hostname
IMAGE_ID=${CAMERA}
IMAGE_NAME=$(sed -n 's/^# NAME: //p' "$BR2_EXTERNAL/${CAMERA_SUBDIR}/${CAMERA}/${CAMERA}_defconfig" 2>/dev/null | head -1)
HOSTNAME=ing-$(echo $IMAGE_ID | awk -F '_' '{print $1 "-" $2}')
echo "$HOSTNAME" >${TARGET_DIR}/etc/hostname
sed -i "/^127.0.1.1/c127.0.1.1\t$HOSTNAME" ${TARGET_DIR}/etc/hosts

# NAND keeps the U-Boot env in the UBI "uboot-env" volume, so fw_printenv/setenv
# must target that volume instead of a raw MTD offset (the NOR default).
if grep -q "^BR2_THINGINO_FLASH_NAND=y" "$BR2_CONFIG"; then
	printf '/dev/ubi0:uboot-env 0x0 0x10000 0x10000\n' >"${TARGET_DIR}/etc/fw_env.config"
elif grep -q "^BR2_THINGINO_FLASH_NOR=y" "$BR2_CONFIG" &&
	grep -q "^BR2_THINGINO_UBOOT_VERSION_2026_10=y" "$BR2_CONFIG" &&
	! grep -q "^BR2_PACKAGE_THINGINO_KOPT_MMC0_BOOT=y" "$BR2_CONFIG"; then
	printf '/dev/mtd1 0x0 0x10000\n' >"${TARGET_DIR}/etc/fw_env.config"
fi

# Mainline's NOR erases in 64 KiB blocks; a 32 KiB erase there fails.
if grep -q "^KERNEL_VERSION_7=y" "$BR2_CONFIG"; then
	sed -i 's/ 0x8000$/ 0x10000/' "${TARGET_DIR}/etc/fw_env.config"
fi

# Both locations above are Ingenic layouts. On Novatek mtd1 holds the device
# tree: use the location its bootloader package ships, or leave fw_setenv
# nothing to write through.
if grep -q "^BR2_SOC_VENDOR_NOVATEK=y" "$BR2_CONFIG"; then
	if [ -f "${TARGET_DIR}/usr/share/u-boot/fw_env.config" ]; then
		mv "${TARGET_DIR}/usr/share/u-boot/fw_env.config" "${TARGET_DIR}/etc/fw_env.config"
	else
		rm -f "${TARGET_DIR}/etc/fw_env.config"
	fi
fi

cd $BR2_EXTERNAL
GIT_BRANCH=$(git branch | grep '^\*' | awk '{print $2}')
GIT_HASH=$(git show -s --format=%H)
GIT_TIME=$(TZ=UTC0 git show --quiet --date='format-local:%Y-%m-%d %H:%M:%S UTC' --format="%cd")
BUILD_TIME="$(env -u SOURCE_DATE_EPOCH TZ=UTC date '+%Y-%m-%d %H:%M:%S UTC')"
BUILD_ID="${GIT_BRANCH}+${GIT_HASH:0:7}, ${BUILD_TIME}"
COMMIT_ID="${GIT_BRANCH}+${GIT_HASH:0:7}, ${GIT_TIME}"
# Release channel: CI workflows export BUILD_CHANNEL ("master" nightly
# prerelease series, "firmware" stable series) so sysupgrade can tell
# the release series apart even when both are built from the same
# branch (firmware-stable offers master). Local builds default to the
# stable series.
BUILD_CHANNEL="${BUILD_CHANNEL:-firmware}"
cd -

if grep -q "^BR2_TOOLCHAIN_USES_GLIBC=y" "$BR2_CONFIG"; then
	LIBC="glibc"
elif grep -q "^BR2_TOOLCHAIN_USES_UCLIBC=y" "$BR2_CONFIG"; then
	LIBC="uclibc"
elif grep -q "^BR2_TOOLCHAIN_USES_MUSL=y" "$BR2_CONFIG"; then
	LIBC="musl"
else
	LIBC="unknown"
fi

if grep -q "^BR2_TOOLCHAIN_EXTERNAL=y" "$BR2_CONFIG"; then
	TOOLCHAIN_TYPE="external"
elif grep -q "^BR2_TOOLCHAIN_BUILDROOT=y" "$BR2_CONFIG"; then
	TOOLCHAIN_TYPE="buildroot"
else
	TOOLCHAIN_TYPE="unknown"
fi

# Derived from the Buildroot config rather than assumed. /etc/os-release is read
# at runtime -- `soc -a` reports from it and the web UI displays it -- so this
# value is user-visible and should describe what was actually built.
if grep -q "^BR2_arm=y\|^BR2_armeb=y" "$BR2_CONFIG"; then
	ARCHITECTURE="arm"
elif grep -q "^BR2_aarch64=y\|^BR2_aarch64_be=y" "$BR2_CONFIG"; then
	ARCHITECTURE="aarch64"
elif grep -q "^BR2_mips=y\|^BR2_mipsel=y\|^BR2_mips64=y\|^BR2_mips64el=y" "$BR2_CONFIG"; then
	ARCHITECTURE="mips"
else
	ARCHITECTURE="unknown"
fi

TOOLCHAIN_GCC=$(sed -rn 's/^BR2_GCC_VERSION="([^"]+)"/\1/p' "$BR2_CONFIG" | tail -n1)
if [ -z "$TOOLCHAIN_GCC" ]; then
	TOOLCHAIN_GCC=$(sed -rn 's/^BR2_TOOLCHAIN_(EXTERNAL|BUILDROOT)_GCC_([0-9]+)=y$/\2/p' "$BR2_CONFIG" | tail -n1)
fi
if [ -z "$TOOLCHAIN_GCC" ]; then
	TOOLCHAIN_GCC="unknown"
fi

#
# Create the /etc/os-release file
#

# Take care of dropbear
rm -f ${TARGET_DIR}/etc/dropbear
mkdir -p ${TARGET_DIR}/etc/dropbear

FILE=${TARGET_DIR}/usr/lib/os-release

# Create a temporary file
tmpfile=$(mktemp)

# Prefix exiting buildroot entries
sed 's/^/BUILDROOT_/' $FILE >$tmpfile

# Add Thingino entries
echo "NAME=Thingino
ID=thingino
VERSION=\"2 (Figata)\"
VERSION_ID=1
VERSION_CODENAME=figata
PRETTY_NAME=\"Thingino 2 (Figata)\"
ID_LIKE=buildroot
CPE_NAME=\"cpe:/o:thinginoproject:thingino:1\"
LOGO=thingino-logo-icon
ANSI_COLOR=\"1;34\"
HOME_URL=\"https://thingino.com/\"
ARCHITECTURE=${ARCHITECTURE}
LIBC=${LIBC}
TOOLCHAIN=${LIBC}
TOOLCHAIN_TYPE=${TOOLCHAIN_TYPE}
TOOLCHAIN_GCC=${TOOLCHAIN_GCC}
SOC=${SOC_FAMILY}
SOC_MODEL=${SOC_MODEL}
SOC_ARCH=${SOC_ARCH}
IMAGE_ID=${IMAGE_ID}
IMAGE_NAME=\"${IMAGE_NAME}\"
BUILD_ID=\"${BUILD_ID}\"
BUILD_TIME=\"${BUILD_TIME}\"
COMMIT_ID=\"${COMMIT_ID}\"
BUILD_CHANNEL=${BUILD_CHANNEL}
BOOTLOADER=${BOOTLOADER}
HOSTNAME=${HOSTNAME}
BUILD_TIMESTAMP=$(date +%s)" | tee $FILE

# Append the rest of the file
cat $tmpfile | tee -a $FILE

# Remove the temporary file
rm $tmpfile

# Adjust dropbear init script order
if [ -f "${TARGET_DIR}/etc/init.d/S50dropbear" ]; then
	mv ${TARGET_DIR}/etc/init.d/S50dropbear ${TARGET_DIR}/etc/init.d/S30dropbear
fi

# Toolchain specific fixes
rm -f ${TARGET_DIR}/usr/bin/ldd
echo '#!/bin/sh
LD_TRACE_LOADED_OBJECTS=1 exec "$@"' >${TARGET_DIR}/usr/bin/ldd && chmod +x ${TARGET_DIR}/usr/bin/ldd

# Resolve the real on-disk lib directory: with merged-usr rootfs, /lib is a
# symlink to /usr/lib. Operate on /usr/lib directly so we never accidentally
# convert the symlink to a real directory or create broken literal-glob
# symlinks when the pattern fails to expand.
if [ -L "${TARGET_DIR}/lib" ] || [ ! -d "${TARGET_DIR}/lib" ]; then
	LIB_DIR="${TARGET_DIR}/usr/lib"
else
	LIB_DIR="${TARGET_DIR}/lib"
fi

if grep -q "^BR2_TOOLCHAIN_USES_MUSL=y" $BR2_CONFIG >/dev/null; then
	if [ -e "${LIB_DIR}/libc.so" ]; then
		ln -srf "${LIB_DIR}/libc.so" "${LIB_DIR}/ld-uClibc.so.0"
	fi
fi

if grep -q "^BR2_TOOLCHAIN_USES_UCLIBC=y" $BR2_CONFIG >/dev/null; then
	for libuclibc in "${LIB_DIR}"/libuClibc-*.so; do
		[ -e "$libuclibc" ] || continue
		ln -srf "$libuclibc" "${LIB_DIR}/libpthread.so.0"
		ln -srf "$libuclibc" "${LIB_DIR}/libdl.so.0"
		ln -srf "$libuclibc" "${LIB_DIR}/libm.so.0"
		break
	done
fi

if grep -q "^BR2_TOOLCHAIN_USES_GLIBC=y" $BR2_CONFIG >/dev/null; then
	if [ -e "${LIB_DIR}/libc.so.6" ]; then
		ln -srf "${LIB_DIR}/libc.so.6" "${LIB_DIR}/libpthread.so.0"
	fi
fi

#
# Remove unnecessary files
#

if [ -f "${TARGET_DIR}/lib/libconfig.so" ]; then
	rm -vf ${TARGET_DIR}/lib/libconfig.so*
fi

rm -vf ${TARGET_DIR}/lib/libstdc++.so.6.0.*-gdb.py 2>/dev/null

if ! grep -q ^BR2_THINGINO_LIBSTDCPP=y $BR2_CONFIG 2>/dev/null; then
	rm -vf ${TARGET_DIR}/lib/libstdc++.so*
	rm -vf ${TARGET_DIR}/usr/lib/libstdc++.so*
fi

if grep -q ^BR2_PACKAGE_EXFAT_UTILS $BR2_CONFIG >/dev/null; then
	rm -vf ${TARGET_DIR}/usr/sbin/exfatattrib
	rm -vf ${TARGET_DIR}/usr/sbin/dumpexfat
	rm -vf ${TARGET_DIR}/usr/sbin/exfatlabel
	rm -vf ${TARGET_DIR}/etc/network/nfs_check
fi

# ---------------------------------------------------------------------------
# Check for busybox long-option usage in init scripts (fatal on violations).
# Thingino disables CONFIG_LONG_OPTS; --long-options silently fail at runtime.
# ---------------------------------------------------------------------------
$BR2_EXTERNAL/scripts/check-busybox-lopts.sh "${TARGET_DIR}" 1
