LINUX_EXTENSIONS += thingino-kopt

# Run the LED header/patch hook after patches: the cumulative thingino
# kernel patch ships its own board_base.c, which overwrites the changes
# made by the PRE_PATCH hook.
LINUX_POST_PATCH_HOOKS += THINGINO_KOPT_PREPARE_KERNEL

THINGINO_LED_CONFIG = $(BR2_CONFIG)
THINGINO_LED_HEADER = $(LINUX_DIR)/arch/mips/xburst/soc-$(SOC_FAMILY)/chip-$(SOC_FAMILY)/isvp/common/thingino_leds.h
THINGINO_LED_BOARD_BASE = $(LINUX_DIR)/arch/mips/xburst/soc-$(SOC_FAMILY)/chip-$(SOC_FAMILY)/isvp/common/board_base.c

define THINGINO_KOPT_PREPARE_KERNEL
	sh $(BR2_EXTERNAL_THINGINO_PATH)/scripts/generate_kernel_led_header.sh \
		$(THINGINO_LED_CONFIG) \
		$(THINGINO_LED_HEADER)
	sh $(BR2_EXTERNAL_THINGINO_PATH)/scripts/patch_kernel_leds_board_base.sh \
		$(THINGINO_LED_BOARD_BASE)
endef

# Per-device dts from the camera profile dir (CAMERA_DTS_FILE/DEST come
# from thingino.mk). Copied before every kernel build, so a profile
# change or dts edit can never leak a stale tree into the build.
ifneq ($(CAMERA_DTS_FILE),)
define THINGINO_KOPT_SYNC_CAMERA_DTS
	cp -f $(CAMERA_DTS_FILE) \
		$(LINUX_DIR)/arch/mips/boot/dts/ingenic/$(CAMERA_DTS_DEST).dts
endef
LINUX_PRE_BUILD_HOOKS += THINGINO_KOPT_SYNC_CAMERA_DTS
endif

# The DWC2 driver needs its controller and PHY enabled in the 4.4 device
# tree too, which most vendor trees ship disabled. Runs after the sync above
# so a profile's own .dts is covered.
ifeq ($(BR2_PACKAGE_THINGINO_KOPT_DWC2),y)
define THINGINO_KOPT_USB_DT
	sh $(BR2_EXTERNAL_THINGINO_PATH)/package/thingino-kopt/inject-usb-dt.sh \
		$(LINUX_DIR) $(if $(BR2_PACKAGE_THINGINO_KOPT_DWC2_DUAL_ROLE),otg,host)
endef
LINUX_PRE_BUILD_HOOKS += THINGINO_KOPT_USB_DT
endif

# The mainline kernel's device tree is one generic board per SoC, so the board's
# MMC, Wi-Fi and LED nodes come from its thingino.json and config the way U-Boot's do
# (package/thingino-uboot/inject-uboot-*-dt.sh). Runs after the sync above so a
# profile's own .dts is covered; self-skips what the json does not describe.
ifeq ($(KERNEL_VERSION_7),y)
define THINGINO_KOPT_BOARD_DT
	sh $(BR2_EXTERNAL_THINGINO_PATH)/package/thingino-kopt/inject-kernel-dt.sh \
		$(BR2_EXTERNAL_THINGINO_PATH)/$(CAMERA_SUBDIR)/$(CAMERA)/thingino.json \
		$(LINUX_DIR) "$(if $(BR2_PACKAGE_WIFI),$(WIFI_INTERFACE))" \
		"$(if $(BR2_PACKAGE_THINGINO_KOPT_MMC0_1BIT),1)" \
		"$(if $(BR2_THINGINO_AUDIO_DMIC),1)" \
		"$(if $(BR2_ETHERNET),1,0)" \
		$(BR2_CONFIG) \
		"$(if $(THINGINO_USES_USB),1,0)" \
		"$(if $(BR2_PACKAGE_THINGINO_KOPT_DWC2_DUAL_ROLE),peripheral)"
endef
LINUX_PRE_BUILD_HOOKS += THINGINO_KOPT_BOARD_DT
endif

# The 7.4 kernel packs uImage.lzma with xz --format=lzma and MIPS-tuned
# lc/lp/pb, which buildroot's host-lzma (LZMA Utils 4.32) cannot do.
ifeq ($(KERNEL_VERSION_7),y)
LINUX_DEPENDENCIES += host-xz
LINUX_MAKE_FLAGS += XZ=$(HOST_DIR)/bin/xz
endif

# GCC 16 narrows "readl(reg) & 0xff" to a byte load; some registers read zero
# unless accessed as a word. Out-of-tree modules get this too.
ifeq ($(BR2_mipsel)$(BR2_TOOLCHAIN_GCC_AT_LEAST_16),yy)
LINUX_CFLAGS += -fno-fuse-ops-with-volatile-access
endif
