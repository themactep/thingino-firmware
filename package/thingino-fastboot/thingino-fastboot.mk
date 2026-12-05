################################################################################
#
# thingino-fastboot
#
################################################################################

THINGINO_FASTBOOT_VERSION = 1.0
THINGINO_FASTBOOT_SITE_METHOD = local
THINGINO_FASTBOOT_SITE = $(THINGINO_FASTBOOT_PKGDIR)/files
THINGINO_FASTBOOT_LICENSE = MIT

THINGINO_FASTBOOT_FAST_KB = $(call qstrip,$(BR2_PACKAGE_THINGINO_FASTBOOT_FAST_KB))
# fastcfg keeps its snapshot in the last 64 KiB block of the "fast" partition
THINGINO_FASTBOOT_CFG_OFFS = $(shell printf '0x%x' $$(( $(THINGINO_FASTBOOT_FAST_KB) * 1024 - 65536 )))

ifeq ($(BR2_PACKAGE_THINGINO_FASTBOOT_DEBUG),y)
THINGINO_FASTBOOT_INIT_FLAGS = -DFASTINIT_DEBUG
endif

# fastinit runs as /init of the initramfs, before any library is there
define THINGINO_FASTBOOT_BUILD_CMDS
	$(TARGET_CC) $(TARGET_CFLAGS) -Os -Wall -static \
		-DFASTCFG_OFFS=$(THINGINO_FASTBOOT_CFG_OFFS) $(THINGINO_FASTBOOT_INIT_FLAGS) \
		-o $(@D)/fastinit $(@D)/fastinit.c $(TARGET_LDFLAGS)
	$(TARGET_CC) $(TARGET_CFLAGS) -Os -Wall \
		-DFASTCFG_OFFS=$(THINGINO_FASTBOOT_CFG_OFFS) \
		-o $(@D)/fastcfg $(@D)/fastcfg.c $(TARGET_LDFLAGS)
	$(TARGET_STRIP) $(@D)/fastinit
endef

# The sysfs line: fastinit's own /sys mount does not reach the final root
# (Thingino's /init builds the overlay root after it), and "mount -a" skips
# /sys because /proc/mounts already lists it; xr871net and friends need it.
define THINGINO_FASTBOOT_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(@D)/fastcfg $(TARGET_DIR)/usr/sbin/fastcfg
	$(INSTALL) -D -m 0755 $(@D)/S96fastcfg $(TARGET_DIR)/etc/init.d/S96fastcfg
	$(INSTALL) -D -m 0755 $(@D)/S00fastroot $(TARGET_DIR)/etc/init.d/S00fastroot
	$(THINGINO_FASTBOOT_INSTALL_SUSPEND)
endef

# Suspend-to-RAM (experimental): kernel sleep code, the t30wake module as
# wake source and the t30suspend script
ifeq ($(BR2_PACKAGE_THINGINO_FASTBOOT_SUSPEND),y)
THINGINO_FASTBOOT_MODULE_SUBDIRS = t30wake
THINGINO_FASTBOOT_WAKE_GPIO = $(call qstrip,$(BR2_PACKAGE_THINGINO_FASTBOOT_WAKE_GPIO))
define THINGINO_FASTBOOT_INSTALL_SUSPEND
	$(INSTALL) -D -m 0755 $(@D)/t30suspend $(TARGET_DIR)/usr/sbin/t30suspend
	$(INSTALL) -d $(TARGET_DIR)/etc/modules.d
	echo "t30wake wake_gpio=$(THINGINO_FASTBOOT_WAKE_GPIO)" > \
		$(TARGET_DIR)/etc/modules.d/60-t30wake
endef
define THINGINO_FASTBOOT_LINUX_SUSPEND
	$(call KCONFIG_ENABLE_OPT,CONFIG_SUSPEND)
endef
$(eval $(kernel-module))
endif

ifneq ($(call qstrip,$(BR2_PACKAGE_THINGINO_FASTBOOT_I2C0_KHZ)),0)
define THINGINO_FASTBOOT_LINUX_I2C0
	$(call KCONFIG_SET_OPT,CONFIG_I2C0_SPEED,$(call qstrip,$(BR2_PACKAGE_THINGINO_FASTBOOT_I2C0_KHZ)))
endef
endif

# inittab comes from the Thingino rootfs overlay, which is copied after the
# target-finalize hooks: patch the tree the rootfs image is made from
ifeq ($(BR2_PACKAGE_THINGINO_FASTBOOT),y)
define THINGINO_FASTBOOT_INITTAB_SYSFS
	grep -q '^::sysinit:/bin/mount -t sysfs' $(TARGET_DIR)/etc/inittab || \
		$(SED) '/^::sysinit:\/bin\/mount -t proc/a ::sysinit:/bin/mount -t sysfs sysfs /sys' \
			$(TARGET_DIR)/etc/inittab
endef
ROOTFS_PRE_CMD_HOOKS += THINGINO_FASTBOOT_INITTAB_SYSFS
endif

THINGINO_FASTBOOT_DEPENDENCIES = linux host-lzop host-uboot-tools

# fastinit for the image assembly (Makefile.utils packs the initramfs around
# it), and an LZO uImage next to the LZMA one (same load address and entry):
# the SPL unpacks LZO several times faster
define THINGINO_FASTBOOT_INSTALL_IMAGES_CMDS
	$(INSTALL) -D -m 0755 $(@D)/fastinit $(BINARIES_DIR)/fastinit
	$(HOST_DIR)/bin/lzop -9 -f -q -o $(@D)/vmlinux.bin.lzo \
		$(LINUX_DIR)/arch/mips/boot/vmlinux.bin
	addr=$$(od -An -tx1 -j16 -N4 $(BINARIES_DIR)/uImage | tr -d ' \n') && \
	entry=$$(od -An -tx1 -j20 -N4 $(BINARIES_DIR)/uImage | tr -d ' \n') && \
	$(HOST_DIR)/bin/mkimage -A mips -O linux -T kernel -C lzo \
		-a 0x$$addr -e 0x$$entry -n "Linux-$(LINUX_VERSION_PROBED)" \
		-d $(@D)/vmlinux.bin.lzo $(BINARIES_DIR)/uImage.lzo
endef
THINGINO_FASTBOOT_INSTALL_IMAGES = YES

ifeq ($(BR2_PACKAGE_THINGINO_FASTBOOT),y)
# the SPL unpacks the ramdisk; Linux only has to take it over
define THINGINO_FASTBOOT_LINUX_CONFIG_FIXUPS
	$(call KCONFIG_ENABLE_OPT,CONFIG_BLK_DEV_INITRD)
	$(call KCONFIG_SET_OPT,CONFIG_INITRAMFS_SOURCE,"")
	$(THINGINO_FASTBOOT_LINUX_I2C0)
	$(THINGINO_FASTBOOT_LINUX_SUSPEND)
endef
endif

$(eval $(generic-package))
