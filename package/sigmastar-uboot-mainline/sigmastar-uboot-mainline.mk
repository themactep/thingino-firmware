################################################################################
#
# sigmastar-uboot-mainline
#
################################################################################

# Mainline U-Boot with the Infinity6C port: thingino/thingino-uboot, branch
# sigmastar-infinity6c, on the U-Boot base of gtxaspec's ingenic-t-series.
SIGMASTAR_UBOOT_MAINLINE_VERSION = 6e03284cad93e2b87e6df873c58d972eda7d84db
SIGMASTAR_UBOOT_MAINLINE_SITE = https://github.com/thingino/thingino-uboot
SIGMASTAR_UBOOT_MAINLINE_SITE_METHOD = git
SIGMASTAR_UBOOT_MAINLINE_LICENSE = GPL-2.0+
SIGMASTAR_UBOOT_MAINLINE_LICENSE_FILES = Licenses/gpl-2.0.txt
SIGMASTAR_UBOOT_MAINLINE_INSTALL_IMAGES = YES
SIGMASTAR_UBOOT_MAINLINE_INSTALL_TARGET = NO
SIGMASTAR_UBOOT_MAINLINE_DEPENDENCIES = sigmastar-uboot host-uboot-tools host-xz \
	host-dtc host-bison host-flex host-openssl

SIGMASTAR_UBOOT_MAINLINE_DEFCONFIG = \
	$(call qstrip,$(BR2_PACKAGE_SIGMASTAR_UBOOT_MAINLINE_DEFCONFIG))

ifeq ($(BR2_PACKAGE_SIGMASTAR_UBOOT_MAINLINE),y)
ifeq ($(SIGMASTAR_UBOOT_MAINLINE_DEFCONFIG),)
$(error sigmastar-uboot-mainline: BR2_PACKAGE_SIGMASTAR_UBOOT_MAINLINE_DEFCONFIG is empty)
endif
endif

# The vendor IPL loads the UBOOT entry of its partition table as a legacy
# uImage holding xz (marked lzma), to 0x23D00000, and jumps to 0x23E00000,
# U-Boot's TEXT_BASE. The board's own table says where the entry is.
# post-image.sh looks for the name given to mkimage below.
SIGMASTAR_UBOOT_MAINLINE_UBOOT_OFFSET = \
	$(shell printf '%d' $(BR2_PACKAGE_SIGMASTAR_UBOOT_MAINLINE_SLOT_OFFSET))
SIGMASTAR_UBOOT_MAINLINE_UBOOT_SIZE = \
	$(shell printf '%d' $(BR2_PACKAGE_SIGMASTAR_UBOOT_MAINLINE_SLOT_SIZE))

SIGMASTAR_UBOOT_MAINLINE_MAKE_OPTS = \
	CROSS_COMPILE="$(TARGET_CROSS)" ARCH=arm \
	HOSTCC="$(HOSTCC)" HOSTCFLAGS="$(HOST_CFLAGS)" HOSTLDFLAGS="$(HOST_LDFLAGS)"

# post-image.sh writes the environment right after the boot partition, so
# U-Boot has to look for it there. Its built-in bootcmd, for a bad environment,
# has to name the same kernel and rootfs partitions as the profile.
define SIGMASTAR_UBOOT_MAINLINE_CHECK_LAYOUT
	test $$(($(SIGMASTAR_UBOOT_MAINLINE_UBOOT_OFFSET) % 4096)) -eq 0 || \
		{ echo "sigmastar-uboot-mainline: slot offset $(BR2_PACKAGE_SIGMASTAR_UBOOT_MAINLINE_SLOT_OFFSET) is not on a 4 KiB sector, is its 0x missing?" >&2; exit 1; }
	test $$(($$(sed -n 's/^CONFIG_ENV_OFFSET=//p' $(@D)/.config))) -eq $$(($(U_BOOT_SIZE_KB) * 1024)) && \
	test $$(($$(sed -n 's/^CONFIG_ENV_SIZE=//p' $(@D)/.config))) -eq $$(($(UB_ENV_SIZE_KB) * 1024)) || \
		{ echo "sigmastar-uboot-mainline: $(SIGMASTAR_UBOOT_MAINLINE_DEFCONFIG) keeps its environment outside the env partition" >&2; exit 1; }
	grep -q '^CONFIG_BOOTCOMMAND=.*,$(KERNEL_PARTITION_KB)k(kernel),$(ROOTFS_PARTITION_KB)k(rootfs),' $(@D)/.config || \
		{ echo "sigmastar-uboot-mainline: KERNEL_PARTITION_KB and ROOTFS_PARTITION_KB are not the sizes in $(SIGMASTAR_UBOOT_MAINLINE_DEFCONFIG)'s bootcmd" >&2; exit 1; }
endef

define SIGMASTAR_UBOOT_MAINLINE_CONFIGURE_CMDS
	$(TARGET_MAKE_ENV) $(MAKE) -C $(@D) $(SIGMASTAR_UBOOT_MAINLINE_MAKE_OPTS) \
		$(SIGMASTAR_UBOOT_MAINLINE_DEFCONFIG)_defconfig
	$(SIGMASTAR_UBOOT_MAINLINE_CHECK_LAYOUT)
endef

# The container: what sigmastar-uboot puts before the slot, then mainline
# U-Boot in it. On a board whose slot is not at 0x20000 those first bytes are
# not the board's (its table differs), so only the slot may be written there.
define SIGMASTAR_UBOOT_MAINLINE_BUILD_CMDS
	$(TARGET_MAKE_ENV) $(MAKE) -C $(@D) $(SIGMASTAR_UBOOT_MAINLINE_MAKE_OPTS) u-boot.bin
	$(HOST_DIR)/bin/xz --check=crc64 -k -f $(@D)/u-boot.bin
	$(HOST_DIR)/bin/mkimage -A arm -O u-boot -T kernel -C lzma \
		-a 0x23D00000 -e 0x23E00000 -n "U-Boot mainline i6c" \
		-d $(@D)/u-boot.bin.xz $(@D)/u-boot.img
	test $$(stat -c%s $(@D)/u-boot.img) -le $(SIGMASTAR_UBOOT_MAINLINE_UBOOT_SIZE) || \
		{ echo "sigmastar-uboot-mainline: u-boot.img is over the UBOOT slot" >&2; exit 1; }
	head -c $(SIGMASTAR_UBOOT_MAINLINE_UBOOT_OFFSET) $(SIGMASTAR_UBOOT_DIR)/BOOT.bin >$(@D)/boot.bin
	test $$(stat -c%s $(@D)/boot.bin) -eq $(SIGMASTAR_UBOOT_MAINLINE_UBOOT_OFFSET)
	cat $(@D)/u-boot.img >>$(@D)/boot.bin
endef

define SIGMASTAR_UBOOT_MAINLINE_INSTALL_IMAGES_CMDS
	$(INSTALL) -D -m 0644 $(@D)/boot.bin \
		$(BINARIES_DIR)/u-boot-$(SOC_MODEL)-nor.bin
endef

$(eval $(generic-package))
