#!/bin/sh
# Generate a ZRT tag for a T23 ZRT device.
#
#   make_zrt_tag.sh <tag_generator> <factory-tag-or-flash-dump> <out-tag> [env] [cmdline] [bootinfo]
#
# - The base is the device's factory tag (raw 352K) or a full flash dump, sliced
#   at 0x40000 for 352K. It carries the sensor init/AE/RISC-V firmware and the
#   device identity (user0/fwinfo), so it must be device-specific.
# - env/cmdline/bootinfo defaults below are for the Wansview A1 (T23ZN 36M/28M,
#   os02g10). A new T23 ZRT device sets its own: sensor resolution, mem/rmem,
#   mtdparts, and the SPL-validated bootinfo sizes/offsets.
# - For sensors the SDK ships parts for, use tag_generator --create with
#   --sensor_init/--aetab/--riscv_fw/--sensor_setting_mode* instead of --update.
set -eu
GEN=$1
BASE_IN=$2
OUT=$3
ENV=${4:-senv;[HW];init_vw=1920;init_vh=1080;nrvbs=1;[IR];ir_mode=auto;ir_led=auto;[AUDIO];mic=on;[VIDEO];antiflicker=2;flip=off;[IVS];sense=3;clip_length=10;retrigger_time=30;[IOT];ZONE=Asia/Hong_Kong;TZ=HKT-8;fac=0;[DEV];device_type=4;[PMODE];pmode=1;eenv;}
CMDLINE=${5:-console=ttyS1,115200n8 mem=36M@0x0 rmem=28M@0x2400000 root=/dev/ram0 rw rdinit=/linuxrc mtdparts=jz_sfc:256K(boot),352K(tag),2560K(kernel),5M(rootfs),2560K(recovery),672K(common),4M(system),768K(config),16M@0(all) lpj=6955008 quiet}
BOOTINFO=${6:-kernel=2560K@0x98000 rootfs=5M@0x318000}
BASE=$BASE_IN
if [ "$(stat -c%s "$BASE_IN")" -ne 360448 ]; then
	BASE=$(mktemp)
	dd if="$BASE_IN" of="$BASE" bs=1 skip=$((0x40000)) count=360448 status=none
fi
cp -f "$BASE" "$OUT"
"$GEN" --update --tag_path "$OUT" --cmdline "$CMDLINE" --env "$ENV" --bootinfo "$BOOTINFO" >/dev/null
echo "wrote $OUT"
sha256sum "$OUT"
