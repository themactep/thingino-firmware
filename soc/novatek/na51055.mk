# Novatek NA51055 family (NT98528/NT98529, sold for dashcams as NT96580/NT9657x).
# Included for every board; the filter limits it to this family's models.
ifneq ($(filter $(SOC_MODEL),nt98528 nt98529),)

SOC_ARCH   := cortex_a9
SOC_FAMILY := na51055
SOC_RAM_MB := 512
# installed by novatek-uboot
SOC_UBOOT_BIN := u-boot.bin

# The vendor builds novatek-sdk's modules and novatek-lib's libraries come from,
# here so the two packages cannot be pinned to different ones.
NOVATEK_KMOD_DROP := v363w
NOVATEK_LIB_DROP  := usb529pro
NOVATEK_LIBC      := uclibc
NOVATEK_GCC       := 6.5.0
NOVATEK_KREL      := 4.19.91
export NOVATEK_KMOD_DROP NOVATEK_LIB_DROP NOVATEK_LIBC NOVATEK_GCC NOVATEK_KREL

endif
