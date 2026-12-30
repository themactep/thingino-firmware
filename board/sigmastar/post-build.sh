#!/bin/sh
#
# SigmaStar post-build step, run after scripts/rootfs_script.sh
# (configs/fragments/core-sigmastar.fragment lists both, this one last).
#
# Puts back the vendor overlay's fw_env.config. rootfs_script.sh rewrites it to
# "/dev/mtd1 0x0 0x10000" on every NOR board built with U-Boot 2026.10, the
# default since 7331870b7. That line is right on mainline U-Boot
# (sigmastar-uboot-mainline), where mtd1 is the environment, so those boards get
# it. It is wrong on a board that keeps its OEM U-Boot:
#   - MCA85, MCL12D2, MCF46D (BOOT, kernel, rootfs, data): mtd1 is the kernel,
#     and the first fw_setenv after a flash erases its first 64 KB (an MCL12D2
#     was bricked that way once);
#   - N803: mtd1 is the OEM U-Boot's own environment, never written from Linux.
# The overlay's file explains the scratch-file choice.
#
# Either way the file is written after the overlays are applied, so a camera
# overlay's own fw_env.config does not survive it.
#
set -eu

TARGET_DIR="${TARGET_DIR:-${1:-}}"
if [ -z "$TARGET_DIR" ]; then
	echo "board/sigmastar/post-build.sh: no target directory (TARGET_DIR is unset and no argument was given)" >&2
	exit 1
fi
if grep -q '^BR2_PACKAGE_SIGMASTAR_UBOOT_MAINLINE=y' "${BR2_CONFIG:?}"; then
	printf '/dev/mtd1 0x0 0x10000\n' >"$TARGET_DIR/etc/fw_env.config"
	exit 0
fi

SRC="${BR2_EXTERNAL_THINGINO_PATH:-${BR2_EXTERNAL:?}}/board/sigmastar/overlay/etc/fw_env.config"

cp "$SRC" "$TARGET_DIR/etc/fw_env.config"
if ! grep -q '^/etc/fw_env\.dat ' "$TARGET_DIR/etc/fw_env.config"; then
	echo "board/sigmastar/post-build.sh: $SRC has no /etc/fw_env.dat line" >&2
	exit 1
fi
if grep -q '^/dev/' "$TARGET_DIR/etc/fw_env.config"; then
	echo "board/sigmastar/post-build.sh: fw_env.config names a device" >&2
	exit 1
fi
