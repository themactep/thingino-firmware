################################################################################
#
# thingino-lensd
#
################################################################################

THINGINO_LENSD_VERSION = 1.2
THINGINO_LENSD_SITE_METHOD = local
THINGINO_LENSD_SITE = $(THINGINO_LENSD_PKGDIR)/files
THINGINO_LENSD_LICENSE = MIT

# off, af or pelco (Config.in): whether lensd runs and whether the camera offers
# PTZ at all. The head names its calibration file (heads/), which ONVIF
# RelativeMove needs.
THINGINO_LENSD_MODE = $(call qstrip,$(BR2_PACKAGE_THINGINO_LENSD_MODE))
THINGINO_LENSD_HEAD = $(call qstrip,$(BR2_PACKAGE_THINGINO_LENSD_HEAD))

ifneq ($(THINGINO_LENSD_MODE),off)
ifeq ($(BR2_PACKAGE_THINGINO_WEBUI),y)
# The web UI PTZ plugin: installed after thingino-webui so that its plugin
# assembly (a target-finalize hook) finds lensd.webui.json.
THINGINO_LENSD_DEPENDENCIES += thingino-webui

define THINGINO_LENSD_INSTALL_WWW_CMDS
	$(INSTALL) -D -m 0644 $(@D)/www/a/preview-lensd.js \
		$(TARGET_DIR)/var/www/a/preview-lensd.js
	$(INSTALL) -D -m 0755 $(@D)/www/x/json-lensd.cgi \
		$(TARGET_DIR)/var/www/x/json-lensd.cgi
	$(INSTALL) -D -m 0644 $(@D)/lensd.webui.json \
		$(TARGET_DIR)/var/www/a/plugins/lensd.webui.json
	$(INSTALL) -D -m 0644 $(@D)/lensd.json \
		$(TARGET_DIR)/usr/share/thingino-defaults/30-lensd.json
endef
endif

# /usr/bin/motors is what turns the ONVIF server's PTZ on (/bin -> usr/bin):
# a link to lensctl, which answers the few motors calls made directly.
# S33lensd points the server's ptz section at lensctl with onvif-ptz.json.
# Every head's calibration ships; LENSD_HEAD picks this camera's.
define THINGINO_LENSD_INSTALL_PTZ_CMDS
	$(INSTALL) -d -m 0755 $(TARGET_DIR)/usr/bin
	ln -sf ../sbin/lensctl $(TARGET_DIR)/usr/bin/motors
	$(INSTALL) -D -m 0644 $(@D)/onvif-ptz.json \
		$(TARGET_DIR)/usr/share/lensd/onvif-ptz.json
	$(INSTALL) -d -m 0755 $(TARGET_DIR)/usr/share/lensd/heads
	$(INSTALL) -m 0644 -t $(TARGET_DIR)/usr/share/lensd/heads $(@D)/heads/*.conf
	printf '%s\n' \
		'LENSD_HEAD="$(THINGINO_LENSD_HEAD)"' \
		>>$(TARGET_DIR)/etc/default/lensd
	$(THINGINO_LENSD_INSTALL_WWW_CMDS)
endef
endif

# af_none.c: no autofocus feed, so lensd runs Pelco-D heads only (-P).
THINGINO_LENSD_SRCS = $(@D)/lensd.c $(@D)/af_none.c

# On SigmaStar the autofocus feed takes the focus values from the ISP's AF
# statistics: af_mi.c, linked with the MI libraries of the same vendor drop
# sigmastar-lib installs (see SIGMASTAR_LIB_BLOBS). Linked, not dlopened:
# libmi_isp and libcus3a call each other, and uClibc resolves a dlopened
# library's lazy calls only against libraries loaded before it, so no dlopen
# order works. --no-as-needed keeps libcus3a and libispalgo, which lensd
# itself does not call.
ifeq ($(BR2_SOC_VENDOR_SIGMASTAR),y)
THINGINO_LENSD_DEPENDENCIES += sigmastar-lib
THINGINO_LENSD_MI_LIBS = $(SIGMASTAR_LIB_DIR)/$(SOC_FAMILY)/lib/$(SIGMASTAR_DROP)/$(SIGMASTAR_LIBC)/$(SIGMASTAR_GCC)
THINGINO_LENSD_SRCS = $(@D)/lensd.c $(@D)/af_mi.c
THINGINO_LENSD_LDLIBS = -L$(THINGINO_LENSD_MI_LIBS) \
	-Wl,--no-as-needed -lmi_isp -lcus3a -lispalgo -lmi_sys \
	-lmi_common -lcam_os_wrapper -lcam_fs_wrapper \
	-Wl,--allow-shlib-undefined -ldl
endif

define THINGINO_LENSD_BUILD_CMDS
	$(TARGET_CC) $(TARGET_CFLAGS) $(TARGET_LDFLAGS) -Os -s -Wall -Wextra \
		-o $(@D)/lensd $(THINGINO_LENSD_SRCS) $(THINGINO_LENSD_LDLIBS)
endef

# /etc/raptor.d/lensd, a link to S33lensd, has raptor stop lensd before rvd
# goes down and start it once the stack is back (S33lensd does nothing in mode
# off): in mode af lensd reads the ISP every frame, and a call that lands while
# rvd tears the ISP channel down oopses the vendor MI module and leaves the MI
# device locked, so the next rvd hangs opening it. /etc/default/lensd carries
# the mode.
define THINGINO_LENSD_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(@D)/lensd $(TARGET_DIR)/usr/sbin/lensd
	$(INSTALL) -D -m 0755 $(@D)/lensctl $(TARGET_DIR)/usr/sbin/lensctl
	$(INSTALL) -D -m 0755 $(@D)/S33lensd $(TARGET_DIR)/etc/init.d/S33lensd
	$(INSTALL) -d -m 0755 $(TARGET_DIR)/etc/raptor.d
	ln -sf ../init.d/S33lensd $(TARGET_DIR)/etc/raptor.d/lensd
	$(INSTALL) -d -m 0755 $(TARGET_DIR)/etc/default
	printf '%s\n' \
		'LENSD_MODE="$(THINGINO_LENSD_MODE)"' \
		>$(TARGET_DIR)/etc/default/lensd
	$(THINGINO_LENSD_INSTALL_PTZ_CMDS)
endef

$(eval $(generic-package))
