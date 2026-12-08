################################################################################
#
# thingino-detect
#
################################################################################

THINGINO_DETECT_VERSION = 0.1
THINGINO_DETECT_SITE_METHOD = local
THINGINO_DETECT_SITE = $(THINGINO_DETECT_PKGDIR)/files
THINGINO_DETECT_LICENSE = MIT

THINGINO_DETECT_DEPENDENCIES = thingino-jct

# The event front end (detfront.c, detfront.h) is source that thingino-ipud
# compiles into ipud from this package's build folder; detectd, on a camera
# whose rvd detects, is built with it here and talks to rvd through
# raptor-ipc's control-socket client.
ifeq ($(BR2_PACKAGE_THINGINO_RAPTOR_IVS_DETECT),y)
THINGINO_DETECT_DEPENDENCIES += thingino-raptor-ipc
define THINGINO_DETECT_BUILD_CMDS
	$(TARGET_CC) $(TARGET_CFLAGS) $(TARGET_LDFLAGS) -Os -s -Wall -Wextra \
		-o $(@D)/detectd $(@D)/detectd.c $(@D)/detfront.c -ldl -lrss_ipc
endef
define THINGINO_DETECT_INSTALL_DETECTD_CMDS
	$(INSTALL) -D -m 0755 $(@D)/detectd $(TARGET_DIR)/usr/sbin/detectd
	$(INSTALL) -D -m 0755 $(@D)/S36detectd $(TARGET_DIR)/etc/init.d/S36detectd
	$(INSTALL) -D -m 0755 $(@D)/raptor-hook $(TARGET_DIR)/etc/raptor.d/detectd
	$(INSTALL) -D -m 0644 $(@D)/detect.json \
		$(TARGET_DIR)/usr/share/thingino-defaults/46-detect.json
	if [ "$(BR2_PACKAGE_THINGINO_WEBUI)" = "y" ]; then \
		$(INSTALL) -D -m 0755 $(@D)/www/x/json-detectd.cgi \
			$(TARGET_DIR)/var/www/x/json-detectd.cgi; \
	fi
endef
endif

ifeq ($(BR2_PACKAGE_THINGINO_WEBUI),y)
THINGINO_DETECT_DEPENDENCIES += thingino-webui
define THINGINO_DETECT_INSTALL_WWW_CMDS
	$(INSTALL) -D -m 0644 $(@D)/www/config-detect.html \
		$(TARGET_DIR)/var/www/config-detect.html
	$(INSTALL) -D -m 0644 $(@D)/www/a/config-detect.js \
		$(TARGET_DIR)/var/www/a/config-detect.js
	$(INSTALL) -D -m 0644 $(@D)/www/a/detect-overlay.js \
		$(TARGET_DIR)/var/www/a/detect-overlay.js
	$(INSTALL) -D -m 0644 $(@D)/detect.webui.json \
		$(TARGET_DIR)/var/www/a/plugins/detect.webui.json
endef
endif

# The publishers keep ipud's names (/usr/libexec/ipud-*): the ONVIF events,
# Home Assistant entities and Frigate events they make are named after ipud on
# every camera, so a controller sees one kind of camera.
define THINGINO_DETECT_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0644 $(@D)/detect-events $(TARGET_DIR)/usr/libexec/detect-events
	$(INSTALL) -D -m 0755 $(@D)/ipud-onvif $(TARGET_DIR)/usr/libexec/ipud-onvif
	$(INSTALL) -D -m 0755 $(@D)/ipud-ha $(TARGET_DIR)/usr/libexec/ipud-ha
	$(INSTALL) -D -m 0755 $(@D)/ipud-frigate $(TARGET_DIR)/usr/libexec/ipud-frigate
	$(THINGINO_DETECT_INSTALL_DETECTD_CMDS)
	$(THINGINO_DETECT_INSTALL_WWW_CMDS)
endef

$(eval $(generic-package))
