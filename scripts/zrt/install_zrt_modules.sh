#!/bin/sh
# Install the ZRT mmc/atbm module set into a rootfs staging tree, in the layout
# the init scripts expect (verified on hardware).
#
#   install_zrt_modules.sh <staging-rootfs> <kernel-tree> <atbm.ko> <vermagic>
#
# - mmc_core.ko, mmc_block.ko, jzmmc_v12.ko come from the kernel build tree
# - jzmmc_v12.ko is installed as jzmmc.ko (S09mmc: modprobe jzmmc)
# - atbm6461_wifi_sdio.ko must already be vermagic-patched to <vermagic>
set -eu
ROOT=$1
KTREE=$2
ATBM=$3
VER=$4
V=$ROOT/usr/lib/modules/$VER
mkdir -p "$V/kernel/drivers/mmc/core" "$V/kernel/drivers/mmc/card" "$V/kernel/drivers/mmc/host" "$V/extra"
cp -f "$KTREE/drivers/mmc/core/mmc_core.ko" "$V/kernel/drivers/mmc/core/"
cp -f "$KTREE/drivers/mmc/card/mmc_block.ko" "$V/kernel/drivers/mmc/card/"
cp -f "$KTREE/drivers/mmc/host/jzmmc_v12.ko" "$V/kernel/drivers/mmc/host/jzmmc.ko"
cp -f "$ATBM" "$V/extra/atbm6461_wifi_sdio.ko"
B=$(mktemp -d)
mkdir -p "$B/lib/modules"
cp -a "$V" "$B/lib/modules/$VER"
depmod -b "$B" -F "$KTREE/System.map" "$VER" 2>/dev/null || true
cp -f "$B/lib/modules/$VER/modules.dep" "$V/modules.dep"
rm -rf "$B"
echo "installed ZRT modules under $V"
cat "$V/modules.dep"
