WIFI_ATBM6031_SITE_METHOD = git
WIFI_ATBM6031_SITE = https://github.com/themactep/atbm-wifi
WIFI_ATBM6031_SITE_BRANCH = kernel-7.x
WIFI_ATBM6031_VERSION = e00219c277b967c8bce0ca422eaaf3a7a36274c1

WIFI_ATBM6031_LICENSE = GPL-2.0

ATBM6031_MODULE_NAME = atbm6031
ATBM6031_MODULE_OPTS = atbm_printk_mask=0

WIFI_ATBM6031_MODULE_MAKE_OPTS = \
	KDIR=$(LINUX_DIR) \
	INSTALL_MOD_STRIP=--strip-unneeded

define WIFI_ATBM6031_LINUX_CONFIG_FIXUPS
	$(call KCONFIG_ENABLE_OPT,CONFIG_WLAN)
	$(call KCONFIG_ENABLE_OPT,CONFIG_WIRELESS)
	$(call KCONFIG_SET_OPT,CONFIG_CFG80211,y)
	# wext compat so the interface shows up in /proc/net/wireless, which the
	# wifi init polls to detect when the driver has come up.
	$(call KCONFIG_ENABLE_OPT,CONFIG_WIRELESS_EXT)
	$(call KCONFIG_ENABLE_OPT,CONFIG_WEXT_CORE)
	$(call KCONFIG_ENABLE_OPT,CONFIG_WEXT_PROC)
	$(call KCONFIG_ENABLE_OPT,CONFIG_CFG80211_WEXT)
	# The driver vendors its own mac80211 (hal_apollo/mac80211) and references
	# no kernel mac80211 symbol, only cfg80211. Building the kernel's mac80211
	# as well just wastes ~300K of the tiny kernel partition.
	$(call KCONFIG_DISABLE_OPT,CONFIG_MAC80211)
	$(if $(BR2_PACKAGE_THINGINO_BLUETOOTH), \
	    $(call KCONFIG_SET_OPT,CONFIG_BT,y), \
	    $(call KCONFIG_ENABLE_OPT,CONFIG_BT_HCIBTSDIO))
endef

LINUX_CONFIG_LOCALVERSION = $(shell awk -F "=" '/^CONFIG_LOCALVERSION=/ {print $$2}' $(BR2_LINUX_KERNEL_CUSTOM_CONFIG_FILE))

define WIFI_ATBM6031_INSTALL_CONFIGS
	$(INSTALL) -m 0755 -d $(TARGET_DIR)/usr/lib/modules/$(KERNEL_VERSION)$(LINUX_CONFIG_LOCALVERSION)
	touch $(TARGET_DIR)/usr/lib/modules/$(KERNEL_VERSION)$(LINUX_CONFIG_LOCALVERSION)/modules.builtin.modinfo

	$(INSTALL) -m 0755 -d $(TARGET_DIR)/usr/share/wifi
	$(INSTALL) -m 0644 -t $(TARGET_DIR)/usr/share/wifi \
		$(WIFI_ATBM_WIFI_PKGDIR)/files/*.txt
endef

define WIFI_ATBM6031_INSTALL_CONFIGS_WIFI
	$(INSTALL) -D -m 0644 $(@D)/firmware/firmware_sdio.bin \
		$(TARGET_DIR)/usr/lib/firmware/$(call qstrip,$(ATBM6031_MODULE_NAME))_fw.bin
endef

define WIFI_ATBM6031_INSTALL_CONFIGS_BLE
	$(INSTALL) -D -m 0644 $(@D)/firmware/firmware_sdio_wifi_bt_comb.bin \
		$(TARGET_DIR)/usr/lib/firmware/$(call qstrip,$(ATBM6031_MODULE_NAME))_fw.bin
endef

define WIFI_ATBM6031_COPY_CONFIG
	$(INSTALL) -D -m 0644 $(@D)/configs/atbm6031.config \
		$(@D)/.config
	$(SED) 's/^# CONFIG_ATBM_FUNC_P2P_ENABLE is not set/CONFIG_ATBM_FUNC_P2P_ENABLE=y/' \
		$(@D)/.config
	# request_firmware() searches under /lib/firmware and prepends it to the
	# name, so the name must be a basename, not an absolute path.
	$(SED) 's#^CONFIG_ATBM_FW_NAME=.*#CONFIG_ATBM_FW_NAME="$(ATBM6031_MODULE_NAME)_fw.bin"#' \
		$(@D)/.config
endef

define WIFI_ATBM6031_COPY_CONFIG_BLE
	echo "CONFIG_ATBM_BLE=y" >> $(@D)/.config
	echo "CONFIG_ATBM_BLE_WIFI_PLATFORM=y" >> $(@D)/.config
endef

WIFI_ATBM6031_PRE_CONFIGURE_HOOKS += WIFI_ATBM6031_COPY_CONFIG

WIFI_ATBM6031_POST_INSTALL_TARGET_HOOKS += WIFI_ATBM6031_INSTALL_CONFIGS

ifeq ($(BR2_PACKAGE_THINGINO_BLUETOOTH),y)
	ATBM6031_MODULE_OPTS += wifi_bt_comb=1
	WIFI_ATBM6031_MODULE_MAKE_OPTS += EXTRA_CFLAGS="-DCONFIG_WIFI_BT_COMB -DCONFIG_ATBM_BLE_ADV_COEXIST"
	WIFI_ATBM6031_PRE_CONFIGURE_HOOKS += WIFI_ATBM6031_COPY_CONFIG_BLE
	WIFI_ATBM6031_POST_INSTALL_TARGET_HOOKS += WIFI_ATBM6031_INSTALL_CONFIGS_BLE
else
	WIFI_ATBM6031_POST_INSTALL_TARGET_HOOKS += WIFI_ATBM6031_INSTALL_CONFIGS_WIFI
endif

$(eval $(kernel-module))
$(eval $(generic-package))
