################################################################################
#
# sigmastar-uboot
#
# U-Boot for SigmaStar Infinity6-family SoCs, from OpenIPC's fork of the vendor
# tree. Builds a NOR boot image into images/ and installs nothing to the target.
#
# The artifact is not u-boot.bin. A SigmaStar NOR boot image is a container the
# mask ROM reads, assembled by make_boot_spinor.sh from four pieces at fixed
# offsets in the first 128KB -- IPL at 0, MXP_SF at 60k, IPL_CUST at 64k -- with
# the compressed U-Boot appended at 128k. The first three are vendor blobs
# carried in the tree; only the tail is built here. Flashing u-boot.bin instead
# produces a board that does not boot and cannot be recovered over the network.
#
# The SoC model reaches the compiler as a define rather than a defconfig: one
# defconfig covers the whole family. PRODUCT_SOC does NOT select DDR timing --
# it is stringified into the "soc=" environment variable and used only to build
# TFTP filenames (u-boot-${soc}-nor.bin, uImage.${soc}); see
# include/configs/sstar-common.h. DDR init lives in the IPL/GCIS blobs, which
# are per family, not per part: make_boot_spinor.sh takes the family and there
# is one ipl/infinity6c/ set. Upstream's build.sh iterates ssc377 ssc377d
# ssc377de ssc377qe ssc378de ssc378qe over that single build, so the bootloader
# binary differs between those parts in name only.
#
# Building this does not flash it, and nothing in the image references it. The
# boot partition is the only one on this board where a bad write cannot be
# undone in software.
#
################################################################################

SIGMASTAR_UBOOT_VERSION = bf77aff5d44f34d14b89b3f4014aa8dda9834794
SIGMASTAR_UBOOT_SITE = https://github.com/openipc/u-boot-sigmastar
SIGMASTAR_UBOOT_SITE_METHOD = git
SIGMASTAR_UBOOT_LICENSE = GPL-2.0+ (u-boot), PROPRIETARY (ipl/)
SIGMASTAR_UBOOT_LICENSE_FILES = Licenses/gpl-2.0.txt
SIGMASTAR_UBOOT_INSTALL_IMAGES = YES
SIGMASTAR_UBOOT_INSTALL_TARGET = NO
SIGMASTAR_UBOOT_INSTALL_STAGING = NO

# From thingino.mk's exported environment, not from .config: the model reaches
# Kconfig too, but the family is derived there and never written back. Both are
# checked below because an empty one here builds a target named "_defconfig" and
# fails several steps later with nothing naming the cause.
SIGMASTAR_UBOOT_SOC_MODEL = $(SOC_MODEL)
SIGMASTAR_UBOOT_SOC_FAMILY = $(SOC_FAMILY)

# Only when the package is actually selected. external.mk includes every
# package .mk for every build, and a toolchain producer has no SoC at all.
ifeq ($(BR2_PACKAGE_SIGMASTAR_UBOOT),y)
ifeq ($(SIGMASTAR_UBOOT_SOC_MODEL),)
$(error sigmastar-uboot: SOC_MODEL is empty -- expected it exported by thingino.mk)
endif
ifeq ($(SIGMASTAR_UBOOT_SOC_FAMILY),)
$(error sigmastar-uboot: SOC_FAMILY is empty -- expected it exported by thingino.mk)
endif
endif

# For mkenvimage, which the post-image script uses to build the environment
# image describing the partition table. host-uboot-tools installs it
# unconditionally. BR2_PACKAGE_HOST_UBOOT_TOOLS_ENVIMAGE is a different thing
# and not what is wanted here -- it asks Buildroot to generate an environment
# image from a static source file, which cannot express a table whose sizes
# come from the images this build produces.
SIGMASTAR_UBOOT_DEPENDENCIES = host-uboot-tools

SIGMASTAR_UBOOT_MAKE_ENV = ARCH=arm CROSS_COMPILE="$(TARGET_CROSS)"

define SIGMASTAR_UBOOT_CONFIGURE_CMDS
	$(SIGMASTAR_UBOOT_MAKE_ENV) $(MAKE1) -C $(@D) \
		$(SIGMASTAR_UBOOT_SOC_FAMILY)_defconfig
endef

# -std=gnu11 because this tree predates C23 and GCC 16 defaults to it. Its
# include/fwfs.h carries
#
#     #ifndef bool
#     typedef unsigned char       bool;
#     #endif
#
# which guards against bool being a *macro* from stdbool.h. Under C23 it is a
# keyword instead, so the guard passes and the typedef is rejected. Infinity6C
# is where this surfaces -- infinity6c_defconfig builds fs/firmwarefs and the
# Infinity6E one does not -- but the flag is set for every family, since it
# describes the age of the source rather than anything about a chip.
define SIGMASTAR_UBOOT_BUILD_CMDS
	$(SIGMASTAR_UBOOT_MAKE_ENV) $(MAKE) -C $(@D) \
		KCFLAGS="-DPRODUCT_SOC=$(SIGMASTAR_UBOOT_SOC_MODEL) -std=gnu11"
	cd $(@D) && $(SHELL) make_boot_spinor.sh $(SIGMASTAR_UBOOT_SOC_FAMILY)
	$(SIGMASTAR_UBOOT_PUT_SFDCIS)
endef

# The SFDCIS block at 0x9000 tells the IPL how to drive the NOR chip.
# make_boot_spinor.sh writes OpenIPC's generic one (ID ee ee 00); a profile
# that names its chip gets that chip's record instead, the block the vendor
# tools leave on the board, so a full image writes back what the unit holds.
SIGMASTAR_UBOOT_SFDCIS = $(call qstrip,$(BR2_PACKAGE_SIGMASTAR_UBOOT_SFDCIS))
ifneq ($(SIGMASTAR_UBOOT_SFDCIS),)
SIGMASTAR_UBOOT_SFDCIS_FILE = \
	$(BR2_EXTERNAL_THINGINO_PATH)/board/sigmastar/$(SIGMASTAR_UBOOT_SOC_FAMILY)/sfdcis/$(SIGMASTAR_UBOOT_SFDCIS).bin
define SIGMASTAR_UBOOT_PUT_SFDCIS
	test $$(stat -c%s $(SIGMASTAR_UBOOT_SFDCIS_FILE)) -eq 4096
	test "$$(head -c 16 $(SIGMASTAR_UBOOT_SFDCIS_FILE))" = MSTARSEMIUSFDCIS
	test "$$(dd if=$(@D)/BOOT.bin bs=1 skip=$$((0x9000)) count=16 status=none)" = MSTARSEMIUSFDCIS
	dd if=$(SIGMASTAR_UBOOT_SFDCIS_FILE) of=$(@D)/BOOT.bin bs=4096 seek=9 \
		conv=notrunc status=none
endef
endif

# sigmastar-uboot-mainline installs the container under the same name, with its
# own U-Boot in it.
ifneq ($(BR2_PACKAGE_SIGMASTAR_UBOOT_MAINLINE),y)
define SIGMASTAR_UBOOT_INSTALL_IMAGES_CMDS
	$(INSTALL) -D -m 0644 $(@D)/BOOT.bin \
		$(BINARIES_DIR)/u-boot-$(SIGMASTAR_UBOOT_SOC_MODEL)-nor.bin
endef
endif

$(eval $(generic-package))
