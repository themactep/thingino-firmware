################################################################################
#
# thingino-ipud
#
################################################################################

THINGINO_IPUD_VERSION = 0.1
THINGINO_IPUD_SITE_METHOD = local
THINGINO_IPUD_SITE = $(THINGINO_IPUD_PKGDIR)/files
THINGINO_IPUD_LICENSE = MIT

THINGINO_IPUD_DEPENDENCIES = sigmastar-lib thingino-core thingino-jct thingino-detect

# The MI libraries (libmi_ipu, libmi_scl, libmi_sys and their deps) and
# libmosquitto are dlopened at run time, so nothing links against the drop.
# The event front end is thingino-detect's (detfront.c), shared with detectd.
define THINGINO_IPUD_BUILD_CMDS
	$(TARGET_CC) $(TARGET_CFLAGS) $(TARGET_LDFLAGS) -Os -s -Wall -Wextra \
		-I$(THINGINO_DETECT_DIR) \
		-o $(@D)/ipud $(@D)/ipud.c $(@D)/ipu_rt.c $(@D)/scl_src.c \
		$(@D)/yolo.c $(THINGINO_DETECT_DIR)/detfront.c -ldl -lm
	$(TARGET_CC) $(TARGET_CFLAGS) $(TARGET_LDFLAGS) -Os -s -Wall -Wextra \
		-o $(@D)/ipucat $(@D)/ipucat.c
endef

ifeq ($(BR2_PACKAGE_THINGINO_WEBUI),y)
THINGINO_IPUD_DEPENDENCIES += thingino-webui
define THINGINO_IPUD_INSTALL_WWW_CMDS
	$(INSTALL) -d $(TARGET_DIR)/var/www/a
	$(INSTALL) -d $(TARGET_DIR)/var/www/x
	$(INSTALL) -d $(TARGET_DIR)/var/www/a/plugins
	$(INSTALL) -D -m 0644 $(@D)/www/a/preview-ipud.js \
		$(TARGET_DIR)/var/www/a/preview-ipud.js
	$(INSTALL) -D -m 0755 $(@D)/www/x/json-ipud.cgi \
		$(TARGET_DIR)/var/www/x/json-ipud.cgi
	$(INSTALL) -D -m 0644 $(@D)/ipud.webui.json \
		$(TARGET_DIR)/var/www/a/plugins/ipud.webui.json
endef
endif

# The built-in model: a vendor file that no license lets us publish, so it is
# never in the repository (vendor/ is git-ignored). A private build stages it
# in vendor/ first, with model.labels, and both go to /usr/share/ipud/. Without
# it the image has no built-in model, and ipud runs from the SD card or a
# custom path. No IPU firmware is installed: the Infinity6C runtime never reads
# the file (files/README.md), so an ipu_firmware.bin in vendor/ stays there.
THINGINO_IPUD_VENDOR_DIR = $(THINGINO_IPUD_PKGDIR)/vendor
define THINGINO_IPUD_INSTALL_VENDOR_CMDS
	for f in model.img model.labels; do \
		if [ -f $(THINGINO_IPUD_VENDOR_DIR)/$$f ]; then \
			$(INSTALL) -D -m 0644 $(THINGINO_IPUD_VENDOR_DIR)/$$f \
				$(TARGET_DIR)/usr/share/ipud/$$f || exit 1; \
		fi; \
	done
endef

# /etc/raptor.d/ipud has raptor stop ipud before its daemons go down and start
# it once they are back; ipud also reopens its port by itself if raptor
# restarts under it. Defaults go to the thingino.json merge (thingino-core).
# /usr/libexec/ipud-paths resolves the model source for S35ipud and the CGI.
# The event outputs (ipud-onvif, ipud-ha, ipud-frigate, and detect-events,
# which sets them up) are thingino-detect's, shared with detectd; so is the
# Detection page, which reads and saves through json-ipud.cgi here.
define THINGINO_IPUD_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(@D)/ipud $(TARGET_DIR)/usr/sbin/ipud
	$(INSTALL) -D -m 0755 $(@D)/ipucat $(TARGET_DIR)/usr/bin/ipucat
	$(INSTALL) -D -m 0755 $(@D)/S35ipud $(TARGET_DIR)/etc/init.d/S35ipud
	$(INSTALL) -D -m 0755 $(@D)/raptor-hook $(TARGET_DIR)/etc/raptor.d/ipud
	$(INSTALL) -D -m 0644 $(@D)/ipud-paths $(TARGET_DIR)/usr/libexec/ipud-paths
	$(INSTALL) -D -m 0644 $(@D)/ipud.json \
		$(TARGET_DIR)/usr/share/thingino-defaults/45-ipud.json
	$(THINGINO_IPUD_INSTALL_VENDOR_CMDS)
	$(THINGINO_IPUD_INSTALL_WWW_CMDS)
endef

$(eval $(generic-package))
