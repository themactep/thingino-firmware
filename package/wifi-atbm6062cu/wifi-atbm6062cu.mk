WIFI_ATBM6062CU_SITE_METHOD = git
WIFI_ATBM6062CU_SITE = https://github.com/wltechblog/unfortunateblobs
WIFI_ATBM6062CU_SITE_BRANCH = main
WIFI_ATBM6062CU_VERSION = 2d20f54875e34be8e62713c4cd62f7202a622c8a

WIFI_ATBM6062CU_LICENSE = GPL-2.0

ATBM6062CU_MODULE_NAME = atbm6062cu
ATBM6062CU_MODULE_OPTS = wifi_bt_comb=1

define WIFI_ATBM6062CU_LINUX_CONFIG_FIXUPS
	$(call KCONFIG_ENABLE_OPT,CONFIG_WLAN)
	$(call KCONFIG_ENABLE_OPT,CONFIG_BUG)
	$(call KCONFIG_ENABLE_OPT,CONFIG_TRACING)
	$(call KCONFIG_ENABLE_OPT,CONFIG_PRINTK)
	$(call KCONFIG_ENABLE_OPT,CONFIG_DEBUG_KERNEL)
	$(call KCONFIG_ENABLE_OPT,CONFIG_WIRELESS)
	$(call KCONFIG_ENABLE_OPT,CONFIG_WIRELESS_EXT)
	$(call KCONFIG_ENABLE_OPT,CONFIG_WEXT_CORE)
	$(call KCONFIG_ENABLE_OPT,CONFIG_WEXT_PROC)
	$(call KCONFIG_ENABLE_OPT,CONFIG_WEXT_PRIV)
	$(call KCONFIG_ENABLE_OPT,CONFIG_CFG80211)
	$(call KCONFIG_ENABLE_OPT,CONFIG_MAC80211)
	# On 3.10, lib/hexdump.c exports print_hex_dump_bytes only when
	# CONFIG_DYNAMIC_DEBUG is not set (#if !defined(CONFIG_DYNAMIC_DEBUG)).
	# The prebuilt blob links against that symbol, so enabling dynamic debug
	# makes the driver fail to load:
	#   atbm606x_bt_usb: Unknown symbol print_hex_dump_bytes (err 0)
	# and the provisioning AP never comes up.
	$(call KCONFIG_DISABLE_OPT,CONFIG_DYNAMIC_DEBUG)
	# The prebuilt blob is built against a kernel with CONFIG_XFRM=y; on 3.10
	# that adds sk_policy[2] to struct sock, so without it the blob misreads
	# socket structs and oopses. Enable the IPsec framework (and the ESP pieces
	# that ride with it) only for boards using this blob.
	$(call KCONFIG_ENABLE_OPT,CONFIG_XFRM)
	$(call KCONFIG_ENABLE_OPT,CONFIG_XFRM_ALGO)
	$(call KCONFIG_ENABLE_OPT,CONFIG_INET_ESP)
	$(call KCONFIG_ENABLE_OPT,CONFIG_INET_TUNNEL)
	$(call KCONFIG_ENABLE_OPT,CONFIG_CRYPTO_AUTHENC)
	$(call KCONFIG_ENABLE_OPT,CONFIG_CRYPTO_AEAD)
endef

LINUX_CONFIG_LOCALVERSION = $(shell awk -F "=" '/^CONFIG_LOCALVERSION=/ {print $$2}' $(BR2_LINUX_KERNEL_CUSTOM_CONFIG_FILE))

define WIFI_ATBM6062CU_INSTALL_MODULE
	$(INSTALL) -m 0755 -d $(TARGET_DIR)/usr/lib/modules/$(KERNEL_VERSION)$(LINUX_CONFIG_LOCALVERSION)
	$(INSTALL) -m 0755 -t $(TARGET_DIR)/usr/lib/modules/$(KERNEL_VERSION)$(LINUX_CONFIG_LOCALVERSION) $(WIFI_ATBM6062CU_BUILDDIR)/atbm6062cu.ko
	$(INSTALL) -m 0755 -t $(TARGET_DIR)/usr/bin $(WIFI_ATBM6062CU_PKGDIR)/files/rename-wifi.sh
	touch $(TARGET_DIR)/usr/lib/modules/$(KERNEL_VERSION)$(LINUX_CONFIG_LOCALVERSION)/modules.builtin.modinfo
endef

WIFI_ATBM6062CU_POST_INSTALL_TARGET_HOOKS += WIFI_ATBM6062CU_INSTALL_MODULE

$(eval $(generic-package))
