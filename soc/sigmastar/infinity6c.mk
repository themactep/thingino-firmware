# SigmaStar Infinity6C family. Included for every board; the filter
# below is what limits it to this family's models.
ifneq ($(filter $(SOC_MODEL),ssc377 ssc377d ssc377de ssc377qe ssc378de ssc378qe),)

# what's common
SOC_FAMILY := infinity6c
SOC_ARCH   := infinity6c

# what's different
SOC_RAM_MB_ssc377   := 64
SOC_RAM_MB_ssc377d  := 128
SOC_RAM_MB_ssc377de := 128
SOC_RAM_MB_ssc377qe := 256
SOC_RAM_MB_ssc378de := 128
SOC_RAM_MB_ssc378qe := 256
SOC_RAM_MB := $(SOC_RAM_MB_$(SOC_MODEL))

# ---- Not upstream yet: the rest of the SigmaStar series ----

# No SOC_UBOOT_NOR/NAND: this vendor does not use BR2_TARGET_UBOOT. It does
# build a bootloader, though -- sigmastar-uboot produces a NOR boot image and
# installs it under this name, so U_BOOT_BIN has to point at what exists rather
# than at Buildroot's u-boot-with-spl-lzma.bin default. Left unset, pack looks
# for a file nothing produces and falls through to `uboot-dirclean`, a target
# Buildroot does not define when BR2_TARGET_UBOOT is off.
SOC_UBOOT_BIN := u-boot-$(SOC_MODEL)-nor.bin

# The kernel (5.10, pinned) is named in kernels/sigmastar.mk, not here.

# The vendor build the prebuilt halves come from. It lives here rather than in
# either package so the two cannot be pinned to different vendor builds.
#
# 1230 is 2024-12-30, harvested from this board's own shipped firmware, and is
# the only drop proven to stream on it. 0907 is 2022-09-07 from the vendor
# release tree: better provenance, still carried, never got a frame out.
#
# uclibc, matching the camera's toolchain: these libraries are loaded into our
# processes, and every .so in the uclibc flavour carries NEEDED libc.so.0. GCC
# moves with the libc.
SIGMASTAR_DROP := 1230
SIGMASTAR_LIBC := uclibc
SIGMASTAR_GCC  := 9.1.0
SIGMASTAR_KREL := 5.10.61

# This drop ships its own sensor drivers and sigmastar-sdk must not build over
# them. ms_cus_sensor gained fields since 0907, so a driver compiled from the
# sensor-src in that repository writes pCus_sensor_GetVideoResNum at 2620 while
# this mi.ko reads 2624. Nothing fails at load; MI_SNR_QueryResCount just
# returns success with zero modes. Only imx335 and imx307 exist prebuilt.
#
# The sensor-src headers that match this mi.ko (the ones before fe5d953) come
# from sigmastar-sensor-headers, so the other sensors can be built against
# 1230. BR2_SIGMASTAR_SENSOR_SOURCE builds them, and sigmastar-sdk then puts
# the drop's prebuilt imx335 and imx307 back over the source-built ones. Every
# camera defconfig sets it, so each image carries the same driver set. It must
# be in the defconfig: this file reads it from the defconfig included as a
# makefile, and a fragment never reaches that.
ifeq ($(BR2_SIGMASTAR_SENSOR_SOURCE),y)
SIGMASTAR_SENSOR := source
else
SIGMASTAR_SENSOR := prebuilt
endif

# sigmastar-sdk and sigmastar-lib read these inside Buildroot's make, which only
# sees what this one exports. Unexported, the repository paths built from them
# fail to resolve -- or, for SIGMASTAR_SENSOR, which is read at parse time, the
# sensor drivers a prebuilt drop must not have built over its own get built.
export SIGMASTAR_DROP SIGMASTAR_LIBC SIGMASTAR_GCC SIGMASTAR_KREL SIGMASTAR_SENSOR

endif
