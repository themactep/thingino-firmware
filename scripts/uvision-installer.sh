#!/bin/bash
# Build the file that installs Thingino from the vendor's upgrade page on a
# camera with a UVision SigmaStar module: docs/cameras/uvision-infinity6c.md.
#
# Usage: scripts/uvision-installer.sh CAMERA
#        scripts/uvision-installer.sh --list
#
# It is the camera's own profile, built for the vendor's flash map: without
# Thingino's U-Boot, and with a kernel that forces its command line, because
# the vendor's U-Boot stays and passes one for its own firmware. The result is
# output/installer/installer-CAMERA.bin and its .sha256sum.
set -euo pipefail

# camera, the vendor's flash map, the RAM and the part of it for video, then
# what the vendor's page or the file's script tells the board by: the platform
# and the board of the version strings (mc), or the sensor (n)
BOARDS="
uvision_mca85_ssc378de_gc8613_eth    mc  0x8000000   0x4600000  378DE  MCA85_V0
uvision_mcf46d_ssc377d_gc4653_eth    mc  0x8000000   0x4600000  377D   MCF46D_V4
uvision_mcl12d2_ssc377d_imx335_eth   mc  0x8000000   0x4750000  377D   MCL12D2_V100
uvision_mc800s5_ssc378de_imx415_eth  mc  0x10000000  0x9600000  378DE  MC800S5_V100
uvision_n801b_ssc378de_gc8613_eth    n   0x8000000   0x4600000  gc8613
uvision_n803_ssc378qe_imx415_eth     n   0x10000000  0xa600000  imx415
"

die() {
	echo "${0##*/}: $*" >&2
	exit 1
}

cd "$(dirname "$0")/.."

# The boards whose profile is in this tree
if [ "${1:-}" = --list ]; then
	while read -r camera _; do
		[ -n "$camera" ] && [ -d "configs/cameras/$camera" ] && echo "$camera"
	done <<<"$BOARDS"
	exit 0
fi

[ $# -eq 1 ] || die "usage: scripts/${0##*/} CAMERA | --list"
camera=$1
read -r _ map ram video id board <<<"$(grep "^$camera " <<<"$BOARDS")" || true
[ -n "$id" ] || die "no installer for $camera (see --list)"
[ -d "configs/cameras/$camera" ] || die "configs/cameras/$camera is not in this tree"

case $map in
	mc)
		root=/dev/mtdblock2
		parts="0x30000(BOOT),0x200000(kernel),0xCD0000(rootfs),0x100000(data)"
		pack=(--kernel-version "MSTAR_I6C_LINUX_$id" --rootfs-version "${board}_THINGINO")
		;;
	n)
		root=/dev/mtdblock3
		parts="0x4F000(BOOT),0x1000(ENV),0x200000(kernel),0xD10000(rootfs),0xA0000(data)"
		pack=(--sensor "$id")
		;;
esac

out=$PWD/output/installer
user=$out/user
bin=$out/installer-$camera.bin
rm -rf "$bin" "$bin.sha256sum" "${out:?}/$camera" "${user:?}/$camera" "$user/common"
mkdir -p "$user/$camera"

# Without Thingino's U-Boot its fw_env.config is left out too: it names
# /dev/mtd1, which is the kernel in the vendor's map.
cat >"$user/$camera/local.fragment" <<EOT
# BR2_PACKAGE_SIGMASTAR_UBOOT_MAINLINE is not set
BR2_LINUX_KERNEL_CONFIG_FRAGMENT_FILES="\$(BR2_EXTERNAL_THINGINO_PATH)/configs/cameras/$camera/$camera.kernel.config \$(THINGINO_USER_DIR)/$camera/vendor-map.config"
EOT

# sysupgrade writes the release image through the "all" partition, and sees the
# room in /tmp only with SHMEM and TMPFS.
cat >"$user/$camera/vendor-map.config" <<EOT
CONFIG_CMDLINE="console=ttyS0,115200 panic=20 root=$root rootfstype=squashfs ro init=/init mtdparts=NOR_FLASH:$parts,0x1000000@0(all) LX_MEM=$ram mma_heap=mma_heap_name0,miu=0,sz=$video mma_memblock_remove=1 cma=2M"
CONFIG_CMDLINE_FORCE=y
# CONFIG_CMDLINE_FROM_BOOTLOADER is not set
# CONFIG_CMDLINE_EXTEND is not set
CONFIG_SHMEM=y
CONFIG_TMPFS=y
EOT

# The N modules' U-Boot has the same address for every unit, and the unit's own
# is in the vendor's settings, which the first start replaces. The script of
# the file leaves it in the last block of the rootfs partition.
if [ "$map" = n ]; then
	cat >>"$user/$camera/local.fragment" <<EOT
BR2_ROOTFS_OVERLAY="\$(BR2_EXTERNAL_THINGINO_PATH)/overlay \$(BR2_EXTERNAL_THINGINO_PATH)/board/sigmastar/overlay \$(THINGINO_USER_DIR)/$camera/rootfs"
EOT
	mkdir -p "$user/$camera/rootfs/etc/init.d"
	cat >"$user/$camera/rootfs/etc/init.d/S02vendormac" <<'EOT'
#!/bin/sh
# The unit's MAC address, as the vendor's firmware had it (uvisionpack.py)
[ "$1" = start ] || exit 0
jct /etc/thingino.json get eth.mac >/dev/null 2>&1 && exit 0
mtd=$(sed -n 's/^\(mtd[0-9]*\): 00d10000 .* "rootfs"$/\1/p' /proc/mtd)
[ -n "$mtd" ] || exit 0
mac=$(dd if="/dev/$mtd" bs=64k skip=208 count=1 2>/dev/null | tr -d '\000\377' |
	sed -n 's/^eth\.mac=\(\([0-9a-f]\{2\}:\)\{5\}[0-9a-f]\{2\}\)$/\1/p')
[ -n "$mac" ] || exit 0
echo "- ETH MAC from the vendor's firmware: $mac"
jct /etc/thingino.json set eth.mac "$mac"
EOT
	chmod 755 "$user/$camera/rootfs/etc/init.d/S02vendormac"
fi

# The channel is where sysupgrade looks for the release image. The firmware-
# releases come from another branch and do not have these cameras.
export BUILD_CHANNEL=${BUILD_CHANNEL:-master}
# As arguments: ~/.thingino/env, which the Makefile reads, wins over variables
# of the environment.
make cleanbuild "CAMERA=$camera" "THINGINO_USER_DIR=$user" "THINGINO_OUTPUT_DIR=$out/$camera"

grep -q '^/etc/fw_env.dat' "$out/$camera/target/etc/fw_env.config" ||
	die "the build has Thingino's U-Boot settings, which would overwrite the kernel"

scripts/uvisionpack.py make "${pack[@]}" \
	"$out/$camera/images/uImage" "$out/$camera/images/rootfs.squashfs" "$bin"
scripts/uvisionpack.py verify "$bin"
(cd "$out" && sha256sum "${bin##*/}" >"${bin##*/}.sha256sum")
echo "Installer: $bin"
