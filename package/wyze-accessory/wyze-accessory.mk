WYZE_ACCESSORY_VERSION = 1.0
WYZE_ACCESSORY_SITE_METHOD = local
WYZE_ACCESSORY_SITE = $(WYZE_ACCESSORY_PKGDIR)/files

# Wyze Video Doorbell v1: the wireless chime (CC1310 radio). The doorbell
# button's rules and doorbell_event come from thingino-doorbell; the chime
# rings from its event.d hook.
define WYZE_ACCESSORY_INSTALL_TARGET_CMDS_DOORBELL_CTRL
	$(TARGET_CC) $(TARGET_CFLAGS) -o $(TARGET_DIR)/usr/sbin/doorbell_ctrl $(WYZE_ACCESSORY_PKGDIR)/files/doorbell_chime.c $(TARGET_LDFLAGS)
	$(INSTALL) -D -m 0755 $(WYZE_ACCESSORY_PKGDIR)/files/doorbell-wireless-chime \
		$(TARGET_DIR)/usr/share/doorbell/event.d/50-wireless-chime
	$(INSTALL) -D -m 0755 $(WYZE_ACCESSORY_PKGDIR)/files/doorbell_alarm \
		$(TARGET_DIR)/usr/sbin/doorbell_alarm
	$(INSTALL) -D -m 0755 $(WYZE_ACCESSORY_PKGDIR)/files/S14doorbell-alarm \
		$(TARGET_DIR)/etc/init.d/S14doorbell-alarm
	$(INSTALL) -d $(TARGET_DIR)/var/www/a
	$(INSTALL) -d $(TARGET_DIR)/var/www/x
	$(INSTALL) -d $(TARGET_DIR)/var/www/a/plugins
	$(INSTALL) -D -m 0644 $(WYZE_ACCESSORY_PKGDIR)/files/www/config-doorbell.html \
		$(TARGET_DIR)/var/www/config-doorbell.html
	$(INSTALL) -D -m 0644 $(WYZE_ACCESSORY_PKGDIR)/files/www/a/config-doorbell.js \
		$(TARGET_DIR)/var/www/a/config-doorbell.js
	$(INSTALL) -D -m 0644 $(WYZE_ACCESSORY_PKGDIR)/files/www/a/doorbell-banner.js \
		$(TARGET_DIR)/var/www/a/doorbell-banner.js
	$(INSTALL) -D -m 0755 $(WYZE_ACCESSORY_PKGDIR)/files/www/x/json-config-doorbell.cgi \
		$(TARGET_DIR)/var/www/x/json-config-doorbell.cgi
	$(INSTALL) -D -m 0755 $(WYZE_ACCESSORY_PKGDIR)/files/www/x/json-chime-status.cgi \
		$(TARGET_DIR)/var/www/x/json-chime-status.cgi
	$(INSTALL) -D -m 0644 $(WYZE_ACCESSORY_PKGDIR)/files/doorbell.webui.json \
		$(TARGET_DIR)/var/www/a/plugins/doorbell.webui.json
endef

define WYZE_ACCESSORY_INSTALL_TARGET_CMDS_FLOODLIGHT
	$(INSTALL) -D -m 0755 $(WYZE_ACCESSORY_PKGDIR)/files/floodlight_ctl \
		$(TARGET_DIR)/usr/sbin/floodlight_ctl

	if [ "$(KERNEL_VERSION_7)" != y ]; then \
		$(INSTALL) -m 0755 -d $(TARGET_DIR)/etc/modules.d; \
		echo ch341 >> $(TARGET_DIR)/etc/modules.d/50-accessory; \
		echo snd-usb-audio >> $(TARGET_DIR)/etc/modules.d/50-accessory; \
	fi
endef

define WYZE_ACCESSORY_INSTALL_TARGET_CMDS_SPOTLIGHT
	$(INSTALL) -D -m 0755 $(WYZE_ACCESSORY_PKGDIR)/files/spotlight_ctl \
		$(TARGET_DIR)/usr/sbin/spotlight_ctl
	$(INSTALL) -D -m 0755 $(WYZE_ACCESSORY_PKGDIR)/files/S15spotlight \
		$(TARGET_DIR)/etc/init.d/S15spotlight
	$(INSTALL) -D -m 0644 $(WYZE_ACCESSORY_PKGDIR)/files/spotlight.json \
		$(TARGET_DIR)/usr/share/thingino-defaults/56-spotlight.json
endef

define WYZE_ACCESSORY_INSTALL_TARGET_CMDS_LAMP_SOCKET
	$(INSTALL) -D -m 0755 $(WYZE_ACCESSORY_PKGDIR)/files/lamp_socket_ctl \
		$(TARGET_DIR)/usr/sbin/lamp_socket_ctl
	$(INSTALL) -D -m 0755 $(WYZE_ACCESSORY_PKGDIR)/files/S15lamp-socket \
		$(TARGET_DIR)/etc/init.d/S15lamp-socket
	$(INSTALL) -D -m 0644 $(WYZE_ACCESSORY_PKGDIR)/files/lamp-socket.json \
		$(TARGET_DIR)/usr/share/thingino-defaults/55-lamp-socket.json
	$(INSTALL) -D -m 0644 $(WYZE_ACCESSORY_PKGDIR)/files/www/config-lamp-socket.html \
		$(TARGET_DIR)/var/www/config-lamp-socket.html
	$(INSTALL) -D -m 0644 $(WYZE_ACCESSORY_PKGDIR)/files/www/a/config-lamp-socket.js \
		$(TARGET_DIR)/var/www/a/config-lamp-socket.js
	$(INSTALL) -D -m 0644 $(WYZE_ACCESSORY_PKGDIR)/files/www/a/lamp-socket-button.js \
		$(TARGET_DIR)/var/www/a/lamp-socket-button.js
	$(INSTALL) -D -m 0755 $(WYZE_ACCESSORY_PKGDIR)/files/www/x/json-lamp-socket.cgi \
		$(TARGET_DIR)/var/www/x/json-lamp-socket.cgi
	$(INSTALL) -D -m 0644 $(WYZE_ACCESSORY_PKGDIR)/files/lamp-socket.webui.json \
		$(TARGET_DIR)/var/www/a/plugins/lamp-socket.webui.json
endef

# Wyze Video Doorbell v2: the house chime wired to the doorbell's terminals.
# It rings from a doorbell_event press hook (thingino-doorbell).
define WYZE_ACCESSORY_INSTALL_TARGET_CMDS_WIRED_CHIME
	$(INSTALL) -D -m 0755 $(WYZE_ACCESSORY_PKGDIR)/files/wired_chime_ctl \
		$(TARGET_DIR)/usr/sbin/wired_chime_ctl
	$(INSTALL) -D -m 0755 $(WYZE_ACCESSORY_PKGDIR)/files/wired-chime-hook \
		$(TARGET_DIR)/usr/share/doorbell/press.d/50-wired-chime
	$(INSTALL) -D -m 0755 $(WYZE_ACCESSORY_PKGDIR)/files/S15wired-chime \
		$(TARGET_DIR)/etc/init.d/S15wired-chime
	$(INSTALL) -D -m 0644 $(WYZE_ACCESSORY_PKGDIR)/files/wired-chime.json \
		$(TARGET_DIR)/usr/share/thingino-defaults/57-wired-chime.json
	$(INSTALL) -D -m 0644 $(WYZE_ACCESSORY_PKGDIR)/files/www/config-wired-chime.html \
		$(TARGET_DIR)/var/www/config-wired-chime.html
	$(INSTALL) -D -m 0644 $(WYZE_ACCESSORY_PKGDIR)/files/www/a/config-wired-chime.js \
		$(TARGET_DIR)/var/www/a/config-wired-chime.js
	$(INSTALL) -D -m 0755 $(WYZE_ACCESSORY_PKGDIR)/files/www/x/json-wired-chime.cgi \
		$(TARGET_DIR)/var/www/x/json-wired-chime.cgi
	$(INSTALL) -D -m 0644 $(WYZE_ACCESSORY_PKGDIR)/files/wired-chime.webui.json \
		$(TARGET_DIR)/var/www/a/plugins/wired-chime.webui.json
endef

define WYZE_ACCESSORY_INSTALL_TARGET_CMDS_CH341
	if [ "$(KERNEL_VERSION_7)" != y ]; then \
		$(INSTALL) -m 0755 -d $(TARGET_DIR)/etc/modules.d; \
		echo ch341 >> $(TARGET_DIR)/etc/modules.d/50-accessory; \
	fi
endef

define WYZE_ACCESSORY_INSTALL_TARGET_CMDS_CAR
	$(INSTALL) -D -m 0755 $(WYZE_ACCESSORY_PKGDIR)/files/car_control \
		$(TARGET_DIR)/usr/sbin/car_control

	if [ "$(KERNEL_VERSION_7)" != y ]; then \
		$(INSTALL) -m 0755 -d $(TARGET_DIR)/etc/modules.d; \
		echo cp210x >> $(TARGET_DIR)/etc/modules.d/50-accessory; \
	fi
endef

define WYZE_ACCESSORY_LINUX_CONFIG_FIXUPS_FLOODLIGHT
	$(call KCONFIG_SET_OPT,CONFIG_USB_SERIAL,m)
	$(call KCONFIG_SET_OPT,CONFIG_USB_SERIAL_CH341,m)
	$(call KCONFIG_ENABLE_OPT,CONFIG_SND)
	$(call KCONFIG_ENABLE_OPT,CONFIG_SND_USB)
	$(call KCONFIG_ENABLE_OPT,CONFIG_USB_DWC2_FULLSPEED_HOST)
	$(call KCONFIG_SET_OPT,CONFIG_SND_USB_AUDIO,m)
endef

define WYZE_ACCESSORY_LINUX_CONFIG_FIXUPS_CH341
	$(call KCONFIG_SET_OPT,CONFIG_USB_SERIAL,m)
	$(call KCONFIG_SET_OPT,CONFIG_USB_SERIAL_CH341,m)
endef

define WYZE_ACCESSORY_LINUX_CONFIG_FIXUPS_CAR
	$(call KCONFIG_SET_OPT,CONFIG_USB_SERIAL,m)
	$(call KCONFIG_SET_OPT,CONFIG_USB_SERIAL_CP210X,m)
endef

# GNU make's += would join the last line of one variant block onto the
# first line of the next, corrupting the recipe (see 9657a0417 vs 4b7d80524).
# $(sep) is a newline; append it to every block so each ends its own line.
ifeq ($(BR2_PACKAGE_WYZE_ACCESSORY_FLOODLIGHT),y)
	WYZE_ACCESSORY_INSTALL_TARGET_CMDS += $(WYZE_ACCESSORY_INSTALL_TARGET_CMDS_FLOODLIGHT)$(sep)
	WYZE_ACCESSORY_LINUX_CONFIG_FIXUPS += $(WYZE_ACCESSORY_LINUX_CONFIG_FIXUPS_FLOODLIGHT)
endif

ifeq ($(BR2_PACKAGE_WYZE_ACCESSORY_SPOTLIGHT),y)
	WYZE_ACCESSORY_INSTALL_TARGET_CMDS += $(WYZE_ACCESSORY_INSTALL_TARGET_CMDS_SPOTLIGHT)$(sep)
endif

ifeq ($(BR2_PACKAGE_WYZE_ACCESSORY_LAMP_SOCKET),y)
	WYZE_ACCESSORY_INSTALL_TARGET_CMDS += $(WYZE_ACCESSORY_INSTALL_TARGET_CMDS_LAMP_SOCKET)$(sep)
ifeq ($(BR2_PACKAGE_THINGINO_WEBUI),y)
	WYZE_ACCESSORY_DEPENDENCIES += thingino-webui
endif
endif

# The Spotlight and the Lamp Socket share the CH341 serial driver.
ifneq ($(filter y,$(BR2_PACKAGE_WYZE_ACCESSORY_SPOTLIGHT) $(BR2_PACKAGE_WYZE_ACCESSORY_LAMP_SOCKET)),)
	WYZE_ACCESSORY_INSTALL_TARGET_CMDS += $(WYZE_ACCESSORY_INSTALL_TARGET_CMDS_CH341)$(sep)
	WYZE_ACCESSORY_LINUX_CONFIG_FIXUPS += $(WYZE_ACCESSORY_LINUX_CONFIG_FIXUPS_CH341)
endif

ifeq ($(BR2_PACKAGE_WYZE_ACCESSORY_CAR),y)
	WYZE_ACCESSORY_INSTALL_TARGET_CMDS += $(WYZE_ACCESSORY_INSTALL_TARGET_CMDS_CAR)$(sep)
	WYZE_ACCESSORY_LINUX_CONFIG_FIXUPS += $(WYZE_ACCESSORY_LINUX_CONFIG_FIXUPS_CAR)
endif

ifeq ($(BR2_PACKAGE_WYZE_ACCESSORY_DOORBELL_CTRL),y)
	WYZE_ACCESSORY_INSTALL_TARGET_CMDS += $(WYZE_ACCESSORY_INSTALL_TARGET_CMDS_DOORBELL_CTRL)$(sep)
ifeq ($(BR2_PACKAGE_THINGINO_WEBUI),y)
	WYZE_ACCESSORY_DEPENDENCIES += thingino-webui
endif
endif

# Wyze Video Doorbell v2: wired chime.
ifeq ($(BR2_PACKAGE_WYZE_ACCESSORY_WIRED_CHIME),y)
	WYZE_ACCESSORY_INSTALL_TARGET_CMDS += $(WYZE_ACCESSORY_INSTALL_TARGET_CMDS_WIRED_CHIME)$(sep)
ifeq ($(BR2_PACKAGE_THINGINO_WEBUI),y)
	WYZE_ACCESSORY_DEPENDENCIES += thingino-webui
endif
endif

$(eval $(generic-package))
