WIFI_SITE_METHOD = local
WIFI_SITE = $(BR2_EXTERNAL_THINGINO_PATH)/package/wifi
WIFI_DEPENDENCIES = wpa_supplicant

WIFI_TEMPLATE_PYTHON = $(shell command -v python3)
WIFI_TEMPLATE_RENDERER = $(BR2_EXTERNAL_THINGINO_PATH)/scripts/render_template.py

# Extension of the system sound files thingino-sounds actually installs
# (mirrors THINGINO_SOUNDS_FORMAT in package/thingino-sounds/thingino-sounds.mk) -
# resolved once here at build time so S38wpa_supplicant's captive-portal
# sounds reference the one format this image ships, no runtime fallback.
WIFI_SOUND_EXT = $(if $(BR2_PACKAGE_THINGINO_SOUNDS_FORMAT_G711),ulaw,opus)

ifeq ($(BR2_PACKAGE_WIFI),y)
WIFI_DRIVER_SELECTED :=
WIFI_DRIVER_BR2_PACKAGE :=

define WIFI_ADD_DRIVER
WIFI_DRIVER_INTERFACE_$2 := $3
WIFI_DRIVER_BR2_NAME_$2 := $1
ifeq ($$($1),y)
WIFI_DRIVER_SELECTED += $2
WIFI_DRIVER_BR2_PACKAGE := $1
endif
endef

WIFI_AIC8800_INTERFACE := $(if $(BR2_PACKAGE_WIFI_AIC8800_SDIO),sdio,$(if $(BR2_PACKAGE_WIFI_AIC8800_PCIE),pcie,usb))
WIFI_WS73V100_INTERFACE := $(if $(BR2_PACKAGE_WIFI_WS73V100_USB),usb,sdio)

$(eval $(call WIFI_ADD_DRIVER,BR2_PACKAGE_WIFI_AIC8800,aic8800_fdrv,$(WIFI_AIC8800_INTERFACE)))
$(eval $(call WIFI_ADD_DRIVER,BR2_PACKAGE_WIFI_ATBM6012B,atbm6012b,usb))
$(eval $(call WIFI_ADD_DRIVER,BR2_PACKAGE_WIFI_ATBM6012BX,atbm6012bx,usb))
$(eval $(call WIFI_ADD_DRIVER,BR2_PACKAGE_WIFI_ATBM6031,atbm6031,sdio))
$(eval $(call WIFI_ADD_DRIVER,BR2_PACKAGE_WIFI_ATBM6031X,atbm6031x,sdio))
$(eval $(call WIFI_ADD_DRIVER,BR2_PACKAGE_WIFI_ATBM6032,atbm6032,usb))
$(eval $(call WIFI_ADD_DRIVER,BR2_PACKAGE_WIFI_ATBM6032X,atbm6032x,usb))
$(eval $(call WIFI_ADD_DRIVER,BR2_PACKAGE_WIFI_ATBM6041,atbm6041,sdio))
$(eval $(call WIFI_ADD_DRIVER,BR2_PACKAGE_WIFI_ATBM6132CU,atbm6132cu,usb))
$(eval $(call WIFI_ADD_DRIVER,BR2_PACKAGE_WIFI_ATBM6132S,atbm6132s,sdio))
$(eval $(call WIFI_ADD_DRIVER,BR2_PACKAGE_WIFI_ATBM6132U,atbm6132u,usb))
$(eval $(call WIFI_ADD_DRIVER,BR2_PACKAGE_WIFI_ATBM6062S,atbm6062s,sdio))
$(eval $(call WIFI_ADD_DRIVER,BR2_PACKAGE_WIFI_ATBM6062CU,atbm6062cu,usb))
$(eval $(call WIFI_ADD_DRIVER,BR2_PACKAGE_WIFI_ATBM6062U,atbm6062u,usb))
$(eval $(call WIFI_ADD_DRIVER,BR2_PACKAGE_WIFI_ATBM6162S,atbm6162s,sdio))
$(eval $(call WIFI_ADD_DRIVER,BR2_PACKAGE_WIFI_ATBM6162U,atbm6162u,usb))
$(eval $(call WIFI_ADD_DRIVER,BR2_PACKAGE_WIFI_ATBM6441,atbm6441_wifi_sdio,sdio))
$(eval $(call WIFI_ADD_DRIVER,BR2_PACKAGE_WIFI_ATBM6461,atbm6461_wifi_sdio,sdio))
$(eval $(call WIFI_ADD_DRIVER,BR2_PACKAGE_WIFI_ATK9,atk9,usb))
$(eval $(call WIFI_ADD_DRIVER,BR2_PACKAGE_WIFI_BCM43362,brcmfmac,sdio))
$(eval $(call WIFI_ADD_DRIVER,BR2_PACKAGE_WIFI_BCM43438,bcmdhd,sdio))
$(eval $(call WIFI_ADD_DRIVER,BR2_PACKAGE_WIFI_BCMDHD_AP6214A,bcmdhd,sdio))
$(eval $(call WIFI_ADD_DRIVER,BR2_PACKAGE_WIFI_HI3881,hi3881,sdio))
$(eval $(call WIFI_ADD_DRIVER,BR2_PACKAGE_WIFI_MT7601U,mt7601sta,usb))
$(eval $(call WIFI_ADD_DRIVER,BR2_PACKAGE_WIFI_RT5370,rt2800usb,usb))
$(eval $(call WIFI_ADD_DRIVER,BR2_PACKAGE_WIFI_RTL8188EU,8188eu,usb))
$(eval $(call WIFI_ADD_DRIVER,BR2_PACKAGE_WIFI_RTL8188EUS,8188eu,usb))
$(eval $(call WIFI_ADD_DRIVER,BR2_PACKAGE_WIFI_RTL8188FU,8188fu,usb))
$(eval $(call WIFI_ADD_DRIVER,BR2_PACKAGE_WIFI_RTL8189ES,8189es,sdio))
$(eval $(call WIFI_ADD_DRIVER,BR2_PACKAGE_WIFI_RTL8189FS,8189fs,sdio))
$(eval $(call WIFI_ADD_DRIVER,BR2_PACKAGE_WIFI_RTL8821CS,8821cs,sdio))
$(eval $(call WIFI_ADD_DRIVER,BR2_PACKAGE_WIFI_RTL8192FS,8192fs,sdio))
$(eval $(call WIFI_ADD_DRIVER,BR2_PACKAGE_WIFI_RTL8192EU,8192eu,usb))
$(eval $(call WIFI_ADD_DRIVER,BR2_PACKAGE_WIFI_RTL8812AU,8812au,usb))
$(eval $(call WIFI_ADD_DRIVER,BR2_PACKAGE_WIFI_RTL8733BU,8733bu,usb))
$(eval $(call WIFI_ADD_DRIVER,BR2_PACKAGE_WIFI_SSV6X5X,ssv6x5x,usb))
$(eval $(call WIFI_ADD_DRIVER,BR2_PACKAGE_WIFI_SSV6158,ssv6158,sdio))
$(eval $(call WIFI_ADD_DRIVER,BR2_PACKAGE_WIFI_SSW101B,ssw101b,usb))
$(eval $(call WIFI_ADD_DRIVER,BR2_PACKAGE_WIFI_SYN4343,bcmdhd,sdio))
$(eval $(call WIFI_ADD_DRIVER,BR2_PACKAGE_WIFI_TXW901U,txw901u,usb))
$(eval $(call WIFI_ADD_DRIVER,BR2_PACKAGE_WIFI_WS73V100,ws73v100,$(WIFI_WS73V100_INTERFACE)))
$(eval $(call WIFI_ADD_DRIVER,BR2_PACKAGE_WIFI_WQ9001,wq9001,usb))
$(eval $(call WIFI_ADD_DRIVER,BR2_PACKAGE_WIFI_ZT9101,zt9101_ztopmac_usb,usb))
$(eval $(call WIFI_ADD_DRIVER,BR2_PACKAGE_WIFI_HWSIM,hwsim,virtual))
$(eval $(call WIFI_ADD_DRIVER,BR2_PACKAGE_WIFI_SWT6621S,skw_usb_lite,usb))

WIFI_DRIVER_SELECTED := $(strip $(WIFI_DRIVER_SELECTED))

ifeq ($(WIFI_DRIVER_SELECTED),)
$(error No Thingino Wi-Fi driver (BR2_PACKAGE_WIFI_*) selected)
endif
ifneq ($(words $(WIFI_DRIVER_SELECTED)),1)
ifeq ($(CAMERA),build_cache)
$(warning Multiple Thingino Wi-Fi drivers selected for cache-only config: $(WIFI_DRIVER_SELECTED))
else
$(error Multiple Thingino Wi-Fi drivers selected: $(WIFI_DRIVER_SELECTED))
endif
endif

WLAN_MODULE := $(firstword $(WIFI_DRIVER_SELECTED))
WIFI_INTERFACE := $(strip $(WIFI_DRIVER_INTERFACE_$(WLAN_MODULE)))

WIFI_IS_HI3881_FLAG := 0
ifeq ($(BR2_PACKAGE_WIFI_HI3881),y)
WIFI_IS_HI3881_FLAG := 1
WIFI_STA_NETDEV = ap0
WIFI_AP_NETDEV = ap0
else ifeq ($(BR2_PACKAGE_WIFI_WQ9001),y)
WIFI_STA_NETDEV = wlan0
WIFI_AP_NETDEV = wlan1
else
WIFI_STA_NETDEV = wlan0
WIFI_AP_NETDEV = wlan0
endif

ifeq ($(WIFI_INTERFACE),)
$(error Thingino Wi-Fi driver '$(WLAN_MODULE)' is missing interface metadata)
endif

# Extract the driver package prefix (e.g., BR2_PACKAGE_WIFI_BCM43438 -> BCM43438)
WIFI_DRIVER_PREFIX := $(patsubst BR2_PACKAGE_WIFI_%,%,$(WIFI_DRIVER_BR2_PACKAGE))

# Get the MODULE_NAME and MODULE_OPTS from the driver package
# Convert to uppercase for variable lookup (e.g., BCM43438_MODULE_NAME)
WLAN_MODULE_NAME := $($(WIFI_DRIVER_PREFIX)_MODULE_NAME)
WLAN_MODULE_OPTS := $($(WIFI_DRIVER_PREFIX)_MODULE_OPTS)

WIFI_IS_FAMILY_AIC_FLAG  := $(if $(filter aic%,$(WLAN_MODULE)),1,0)
WIFI_IS_FAMILY_ATBM_FLAG := $(if $(filter atbm%,$(WLAN_MODULE)),1,0)
WIFI_IS_FAMILY_BCM_FLAG  := $(if $(filter bcm% syn%,$(WLAN_MODULE)),1,0)
WIFI_IS_FAMILY_HI_FLAG   := $(if $(filter hi%,$(WLAN_MODULE)),1,0)
WIFI_IS_FAMILY_MTK_FLAG  := $(if $(filter mt7%,$(WLAN_MODULE)),1,0)
WIFI_IS_FAMILY_RTL_FLAG  := $(if $(filter rtl% 818% 87% 88%,$(WLAN_MODULE)),1,0)
WIFI_IS_FAMILY_SSV_FLAG  := $(if $(filter ssv%,$(WLAN_MODULE)),1,0)
WIFI_IS_ATBM6441_FLAG    := $(if $(filter BR2_PACKAGE_WIFI_ATBM6441,$(WIFI_DRIVER_BR2_PACKAGE)),1,0)
WIFI_IS_ATBM6461_FLAG    := $(if $(filter BR2_PACKAGE_WIFI_ATBM6461,$(WIFI_DRIVER_BR2_PACKAGE)),1,0)

# The mt7601sta vendor driver cannot bring up an AP with key_mgmt=NONE
# (open); it requires a PSK. Give the portal AP a well-known PSK on those
# cameras so the captive portal stays reachable.
WIFI_PORTAL_KEY_MGMT := NONE
WIFI_PORTAL_PSK_LINE :=
ifeq ($(WLAN_MODULE_NAME),mt7601sta)
WIFI_PORTAL_KEY_MGMT := WPA-PSK
WIFI_PORTAL_PSK_LINE := psk="thingino"
endif

WIFI_SDIO_SET_GPIO_FLAG := 0
WIFI_SDIO_RETURN_EARLY_FLAG := 0
WIFI_SDIO_UNSUPPORTED_FLAG := 0
WIFI_SDIO_SHARED_GMAC_FLAG := $(if $(BR2_PACKAGE_WIFI_SDIO_SHARED_GMAC),1,0)
WIFI_SDIO_PRESENT_FLAG := 0

WIFI_MODULE_IS_SDIO_FLAG := $(if $(filter sdio,$(WIFI_INTERFACE)),1,0)
WIFI_MODULE_IS_HOST_ENUMERATED_FLAG := $(if $(filter usb pcie,$(WIFI_INTERFACE)),1,0)

ifeq ($(WIFI_MODULE_IS_SDIO_FLAG),1)
	ifeq ($(SOC_VENDOR),novatek)
		# The SDIO card enumerates at boot: no pin setup, no MMC insert
		WIFI_SDIO_PRESENT_FLAG := 1
	else ifneq ($(filter $(SOC_FAMILY),t23 t31),)
		ifeq ($(SOC_MODEL),t31a)
			WIFI_SDIO_RETURN_EARLY_FLAG := 1
		else
			WIFI_SDIO_SET_GPIO_FLAG := 1
		endif
	else ifneq ($(filter $(SOC_FAMILY),t10 t20 t21 t30 t32 t33 t40 t41),)
		# Skip mmc_gpio but still send MMC insert
	else
		WIFI_SDIO_UNSUPPORTED_FLAG := 1
	endif
endif

WIFI_TEMPLATE_VARS = \
	--var WLAN_MODULE=$(WLAN_MODULE) \
	--var WLAN_MODULE_NAME=$(WLAN_MODULE_NAME) \
	--var "WLAN_MODULE_OPTS=$(strip $(WLAN_MODULE_OPTS))" \
	--var SOC_FAMILY=$(SOC_FAMILY) \
	--var SOC_MODEL=$(SOC_MODEL) \
	--var WIFI_MODULE_IS_SDIO=$(WIFI_MODULE_IS_SDIO_FLAG) \
	--var WIFI_MODULE_IS_HOST_ENUMERATED=$(WIFI_MODULE_IS_HOST_ENUMERATED_FLAG) \
	--var WIFI_ATBM6441=$(WIFI_IS_ATBM6441_FLAG) \
	--var WIFI_ATBM6461=$(WIFI_IS_ATBM6461_FLAG) \
	--var WIFI_SDIO_SET_GPIO=$(WIFI_SDIO_SET_GPIO_FLAG) \
	--var WIFI_SDIO_RETURN_EARLY=$(WIFI_SDIO_RETURN_EARLY_FLAG) \
	--var WIFI_SDIO_UNSUPPORTED=$(WIFI_SDIO_UNSUPPORTED_FLAG) \
	--var WIFI_SDIO_SHARED_GMAC=$(WIFI_SDIO_SHARED_GMAC_FLAG) \
	--var WIFI_SDIO_PRESENT=$(WIFI_SDIO_PRESENT_FLAG) \
	--var WIFI_IS_HI3881=$(WIFI_IS_HI3881_FLAG) \
	--var WIFI_FAMILY_AIC=$(WIFI_IS_FAMILY_AIC_FLAG) \
	--var WIFI_FAMILY_ATBM=$(WIFI_IS_FAMILY_ATBM_FLAG) \
	--var WIFI_FAMILY_BCM=$(WIFI_IS_FAMILY_BCM_FLAG) \
	--var WIFI_FAMILY_HI=$(WIFI_IS_FAMILY_HI_FLAG) \
	--var WIFI_FAMILY_MTK=$(WIFI_IS_FAMILY_MTK_FLAG) \
	--var WIFI_FAMILY_RTL=$(WIFI_IS_FAMILY_RTL_FLAG) \
	--var WIFI_FAMILY_SSV=$(WIFI_IS_FAMILY_SSV_FLAG)

define WIFI_LINUX_CONFIG_FIXUPS
	$(call KCONFIG_SET_OPT,CONFIG_RFKILL,y)
endef

define WIFI_INSTALL_TARGET_CMDS
	$(INSTALL) -d $(TARGET_DIR)/etc/init.d

	# Wireless service script
	$(WIFI_TEMPLATE_PYTHON) $(WIFI_TEMPLATE_RENDERER) --template $(WIFI_PKGDIR)/files/S36wireless.in \
		--output $(TARGET_DIR)/etc/init.d/S36wireless $(WIFI_TEMPLATE_VARS)
	chmod 0755 $(TARGET_DIR)/etc/init.d/S36wireless

	# USB/PCIe radios enumerate on their own before the streamer starts.
	# Load the driver in the early module phase so the radio boots its
	# firmware while the ISP is still idle; under the running pipeline its
	# loader loses the bus and loops. The 7.4 kernel builds the USB host
	# controller as a module, which S10modalias has already loaded.
	if [ -n "$(filter usb pcie,$(WIFI_INTERFACE))" ] && \
	   [ -n "$(WLAN_MODULE_NAME)" ]; then \
		$(INSTALL) -d $(TARGET_DIR)/etc/modules.d; \
		: > $(TARGET_DIR)/etc/modules.d/05-wifi; \
		echo "$(WLAN_MODULE_NAME) $(WLAN_MODULE_OPTS)" >> \
			$(TARGET_DIR)/etc/modules.d/05-wifi; \
	fi

	# S36wireless loads the radio driver with its own options and at its own
	# time; the alias pass must not get there first.
	if [ "$(KERNEL_VERSION_7)" = y ] && [ -n "$(WLAN_MODULE_NAME)" ]; then \
		mkdir -p $(TARGET_DIR)/etc/modprobe.d; \
		echo "blacklist $(WLAN_MODULE_NAME)" > $(TARGET_DIR)/etc/modprobe.d/wifi.conf; \
	fi

	# mdev starts the wireless stack when wlan0 appears after boot
	$(INSTALL) -D -m 0755 $(WIFI_PKGDIR)/files/wlan0.mdev \
		$(TARGET_DIR)/usr/lib/mdev/wlan0

	# WPA supplicant script (runs before network, so DHCP can get a lease)
	sed -e 's,@WLAN_STA_NETDEV@,$(WIFI_STA_NETDEV),g' \
		-e 's,@WLAN_AP_NETDEV@,$(WIFI_AP_NETDEV),g' \
		-e 's,@WLAN_MODULE_NAME@,$(WLAN_MODULE_NAME),g' \
		-e 's,@SOUND_EXT@,$(WIFI_SOUND_EXT),g' \
		-e 's,@WLAN_PORTAL_KEY_MGMT@,$(WIFI_PORTAL_KEY_MGMT),g' \
		-e 's,@WLAN_PORTAL_PSK_LINE@,$(WIFI_PORTAL_PSK_LINE),g' \
		$(WIFI_PKGDIR)/files/S38wpa_supplicant.in > $(TARGET_DIR)/etc/init.d/S38wpa_supplicant
	chmod 0755 $(TARGET_DIR)/etc/init.d/S38wpa_supplicant

	# Wired-gateway preempt shim (runs after network, stops WiFi if wired is up)
	$(WIFI_TEMPLATE_PYTHON) $(WIFI_TEMPLATE_RENDERER) \
		--template $(WIFI_PKGDIR)/files/S40wired-gateway \
		--output $(TARGET_DIR)/etc/init.d/S40wired-gateway \
		$(WIFI_TEMPLATE_VARS)
	chmod 0755 $(TARGET_DIR)/etc/init.d/S40wired-gateway
	$(INSTALL) -D -m 0755 $(WIFI_PKGDIR)/files/udhcpc-wired-gateway \
		$(TARGET_DIR)/usr/share/udhcpc/default.script.d/wired-gateway

	# Network interface config
	$(INSTALL) -D -m 0644 $(WIFI_PKGDIR)/files/wlan0 \
		$(TARGET_DIR)/etc/network/interfaces.d/wlan0

	# MMC GPIO config
	if [ "$(BR2_PACKAGE_THINGINO_KOPT_MMC1_PA_4BIT)" = "y" ]; then \
		$(INSTALL) -D -m 0755 $(WIFI_PKGDIR)/files/mmc_gpio_pa \
			$(TARGET_DIR)/usr/sbin/mmc_gpio ; \
	else \
		$(INSTALL) -D -m 0755 $(WIFI_PKGDIR)/files/mmc_gpio_pb \
			$(TARGET_DIR)/usr/sbin/mmc_gpio ; \
	fi

	# CLI tool
	$(INSTALL) -d $(TARGET_DIR)/usr/sbin
	$(WIFI_TEMPLATE_PYTHON) $(WIFI_TEMPLATE_RENDERER) \
		--template $(WIFI_PKGDIR)/files/wlan.in \
		--output $(TARGET_DIR)/usr/sbin/wlan \
		$(WIFI_TEMPLATE_VARS)
	chmod 0755 $(TARGET_DIR)/usr/sbin/wlan

	ln -sfr $(TARGET_DIR)/usr/sbin/wlan $(TARGET_DIR)/usr/sbin/wlancli
	ln -sfr $(TARGET_DIR)/usr/sbin/wlan $(TARGET_DIR)/usr/sbin/wlaninfo
	ln -sfr $(TARGET_DIR)/usr/sbin/wlan $(TARGET_DIR)/usr/sbin/wlanreset
	ln -sfr $(TARGET_DIR)/usr/sbin/wlan $(TARGET_DIR)/usr/sbin/wlanrssi
	ln -sfr $(TARGET_DIR)/usr/sbin/wlan $(TARGET_DIR)/usr/sbin/wlansetup
	ln -sfr $(TARGET_DIR)/usr/sbin/wlan $(TARGET_DIR)/usr/sbin/wlantemp

	# Access point on demand (button, timer) or always
	sed -e 's,@WLAN_AP_NETDEV@,$(WIFI_AP_NETDEV),g' \
		-e 's,@SOUND_EXT@,$(WIFI_SOUND_EXT),g' \
		$(WIFI_PKGDIR)/files/wlanap.in > $(TARGET_DIR)/usr/sbin/wlanap
	chmod 0755 $(TARGET_DIR)/usr/sbin/wlanap
	$(INSTALL) -D -m 0755 $(WIFI_PKGDIR)/files/S42wlanap \
		$(TARGET_DIR)/etc/init.d/S42wlanap

	# Captive Portal
	$(INSTALL) -D -m 0644 $(WIFI_PKGDIR)/files/wpa_supplicant.conf \
		$(TARGET_DIR)/etc/wpa_supplicant.conf
	$(INSTALL) -D -m 0755 $(WIFI_PKGDIR)/files/disable_wlan \
		$(TARGET_DIR)/etc/network/if-pre-up.d/disable_wlan
	$(INSTALL) -D -m 0644 $(WIFI_PKGDIR)/files/dnsd-portal.conf \
		$(TARGET_DIR)/etc/dnsd-portal.conf
	$(INSTALL) -D -m 0644 $(WIFI_PKGDIR)/files/httpd-portal.conf \
		$(TARGET_DIR)/etc/httpd-portal.conf
	$(INSTALL) -D -m 0644 $(WIFI_PKGDIR)/files/udhcpd-portal.conf \
		$(TARGET_DIR)/etc/udhcpd-portal.conf
	$(INSTALL) -D -m 0644 $(WIFI_PKGDIR)/files/favicon.ico \
		$(TARGET_DIR)/var/www-portal/favicon.ico
	$(INSTALL) -D -m 0644 $(WIFI_PKGDIR)/files/index.html \
		$(TARGET_DIR)/var/www-portal/index.html
	$(INSTALL) -D -m 0644 $(WIFI_PKGDIR)/files/portal.min.js \
		$(TARGET_DIR)/var/www-portal/portal.min.js
	$(INSTALL) -D -m 0644 $(WIFI_PKGDIR)/files/portal.min.css \
		$(TARGET_DIR)/var/www-portal/portal.min.css
	$(INSTALL) -D -m 0644 $(WIFI_PKGDIR)/files/logo.svg \
		$(TARGET_DIR)/var/www-portal/logo.svg
	$(INSTALL) -D -m 0755 $(WIFI_PKGDIR)/files/portal.cgi \
		$(TARGET_DIR)/var/www-portal/x/portal.cgi
	$(INSTALL) -D -m 0755 $(WIFI_PKGDIR)/files/api.cgi \
		$(TARGET_DIR)/var/www-portal/x/api.cgi

	# AP
	$(INSTALL) -D -m 0644 $(WIFI_PKGDIR)/files/dnsd-ap.conf $(TARGET_DIR)/etc/dnsd-ap.conf
	$(INSTALL) -D -m 0644 $(WIFI_PKGDIR)/files/udhcpd-ap.conf $(TARGET_DIR)/etc/udhcpd-ap.conf
	$(INSTALL) -D -m 0644 $(WIFI_PKGDIR)/files/resolv-ap.conf $(TARGET_DIR)/etc/resolv-ap.conf
	$(INSTALL) -D -m 0755 $(WIFI_PKGDIR)/files/hosts-update $(TARGET_DIR)/usr/sbin/hosts-update

	# AP assets
	#$(INSTALL) -D -m 0644 $(WIFI_PKGDIR)/files/bootstrap.min.css $(TARGET_DIR)/var/www/a/bootstrap.min.css
	#$(INSTALL) -D -m 0644 $(WIFI_PKGDIR)/files/bootstrap.bundle.min.js $(TARGET_DIR)/var/www/a/bootstrap.bundle.min.js
	#$(INSTALL) -D -m 0644 $(WIFI_PKGDIR)/files/bootstrap-icons.min.css $(TARGET_DIR)/var/www/a/bootstrap-icons.min.css
	#$(INSTALL) -D -m 0644 $(WIFI_PKGDIR)/files/bootstrap-icons.woff2 $(TARGET_DIR)/var/www/a/fonts/bootstrap-icons.woff2

endef

$(eval $(generic-package))

endif
