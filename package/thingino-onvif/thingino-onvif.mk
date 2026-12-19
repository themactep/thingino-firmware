THINGINO_ONVIF_SITE_METHOD = git
THINGINO_ONVIF_SITE = https://github.com/thingino/thingino-onvif
THINGINO_ONVIF_SITE_BRANCH = master
THINGINO_ONVIF_VERSION = 096344010a47fb145ee9f50743990dc8915fb676

THINGINO_ONVIF_LICENSE = MIT
THINGINO_ONVIF_LICENSE_FILES = LICENSE

THINGINO_ONVIF_DEPENDENCIES += thingino-jct thingino-mxml

ifeq ($(BR2_PACKAGE_THINGINO_ONVIF_SYNOLOGY_COMPAT),y)
MAKE_OPTS += HAVE_SYNOLOGY_COMPAT=y
endif

ifeq ($(BR2_PACKAGE_MBEDTLS),y)
THINGINO_ONVIF_DEPENDENCIES += mbedtls
MAKE_OPTS += HAVE_MBEDTLS=y
else ifeq ($(BR2_PACKAGE_WOLFSSL),y)
THINGINO_ONVIF_DEPENDENCIES += wolfssl
MAKE_OPTS += HAVE_WOLFSSL=y
else
THINGINO_ONVIF_DEPENDENCIES += libtomcrypt
endif

# username | uid | group | gid | password | home | shell | groups | comment
define THINGINO_ONVIF_USERS
thingino -1 thingino -1 =thingino - - - Streaming Service
endef

define THINGINO_ONVIF_BUILD_CMDS
	$(TARGET_CONFIGURE_OPTS) $(MAKE) \
		CFLAGS="$(TARGET_CFLAGS) $(THINGINO_ONVIF_CFLAGS)" \
		LDFLAGS="$(TARGET_LDFLAGS)" -C $(@D) $(MAKE_OPTS)
endef

# The v2 PTZ command lines go with thingino-motors v2, which only 7.x builds
# get and only outside WS and timps (same condition as thingino-motors.mk).
# Every other build keeps the old single-letter commands from the template.
ifneq ($(filter y,$(BR2_PACKAGE_THINGINO_MOTORS_WS) $(if $(BR2_PACKAGE_THINGINO_MOTORS_DW9714_ONLY),,$(BR2_PACKAGE_THINGINO_STREAMER_TIMPS))),)
THINGINO_ONVIF_LEGACY_MOTORS = y
else ifneq ($(KERNEL_VERSION_7),y)
THINGINO_ONVIF_LEGACY_MOTORS = y
endif

ifneq ($(THINGINO_ONVIF_LEGACY_MOTORS),)
# SetPreset asks the daemon to re-read its config; the old CLI calls that -R.
define THINGINO_ONVIF_LEGACY_MOTORS_SOURCE
	sed -i 's|/bin/motors reload|/bin/motors -R|' $(@D)/src/ptz_service.c
endef
THINGINO_ONVIF_POST_PATCH_HOOKS += THINGINO_ONVIF_LEGACY_MOTORS_SOURCE

define THINGINO_ONVIF_LEGACY_MOTORS_TEMPLATE
	sed -i \
		-e '/"move_\(x\|y\|both\)_speed":/d' \
		-e 's|"get_position": ".*"|"get_position": "/bin/motors -p"|' \
		-e 's|"is_moving": ".*"|"is_moving": "/bin/motors -b"|' \
		-e 's|"goto_home_position": ".*"|"goto_home_position": "/bin/motors -d b"|' \
		-e 's|"jump_to_abs": ".*"|"jump_to_abs": "/bin/motors -d h -x %f -y %f"|' \
		-e 's|"jump_to_rel": ".*"|"jump_to_rel": "/bin/motors -d g -x %f -y %f"|' \
		-e 's|"move_both": ".*"|"move_both": "/bin/motors -d h -x %f -y %f"|' \
		-e 's|"move_stop": ".*"|"move_stop": "/bin/motors -d s"|' \
		-e 's|"move_x": ".*"|"move_x": "/bin/motors -d h -x %f"|' \
		-e 's|"move_y": ".*"|"move_y": "/bin/motors -d h -y %f"|' \
		$(TARGET_DIR)/etc/onvif.json
endef
THINGINO_ONVIF_POST_INSTALL_TARGET_HOOKS += THINGINO_ONVIF_LEGACY_MOTORS_TEMPLATE
endif

define THINGINO_ONVIF_INSTALL_TARGET_CMDS
	$(INSTALL) -m 0755 -d $(TARGET_DIR)/var/www/onvif/device_service_files
	$(INSTALL) -m 0644 -t $(TARGET_DIR)/var/www/onvif/device_service_files \
		$(@D)/res/device_service_files/*

	$(INSTALL) -m 0755 -d $(TARGET_DIR)/var/www/onvif/deviceio_service_files
	$(INSTALL) -m 0644 -t $(TARGET_DIR)/var/www/onvif/deviceio_service_files \
		$(@D)/res/deviceio_service_files/*

	$(INSTALL) -m 0755 -d $(TARGET_DIR)/var/www/onvif/events_service_files
	$(INSTALL) -m 0644 -t $(TARGET_DIR)/var/www/onvif/events_service_files \
		$(@D)/res/events_service_files/*

	$(INSTALL) -m 0755 -d $(TARGET_DIR)/var/www/onvif/generic_files
	$(INSTALL) -m 0644 -t $(TARGET_DIR)/var/www/onvif/generic_files \
		$(@D)/res/generic_files/*

	$(INSTALL) -m 0755 -d $(TARGET_DIR)/var/www/onvif/imaging_service_files
	$(INSTALL) -m 0644 -t $(TARGET_DIR)/var/www/onvif/imaging_service_files \
		$(@D)/res/imaging_service_files/*

	$(INSTALL) -m 0755 -d $(TARGET_DIR)/var/www/onvif/media_service_files
	$(INSTALL) -m 0644 -t $(TARGET_DIR)/var/www/onvif/media_service_files \
		$(@D)/res/media_service_files/*
	# Synology compatibility shims are optional and non-compliant; only install
	# their templates when the build opted in (BR2_PACKAGE_THINGINO_ONVIF_SYNOLOGY_COMPAT).
	if [ "$(BR2_PACKAGE_THINGINO_ONVIF_SYNOLOGY_COMPAT)" = "y" ]; then \
		$(INSTALL) -m 0644 -t $(TARGET_DIR)/var/www/onvif/media_service_files \
			$(@D)/res/synology/CreateProfile.xml; \
	fi

	$(INSTALL) -m 0755 -d $(TARGET_DIR)/var/www/onvif/media2_service_files
	$(INSTALL) -m 0644 -t $(TARGET_DIR)/var/www/onvif/media2_service_files \
		$(@D)/res/media2_service_files/*

	$(INSTALL) -m 0755 -d $(TARGET_DIR)/var/www/onvif/notify_files
	$(INSTALL) -m 0644 -t $(TARGET_DIR)/var/www/onvif/notify_files \
		$(@D)/res/notify_files/*

	$(INSTALL) -m 0755 -d $(TARGET_DIR)/var/www/onvif/ptz_service_files
	$(INSTALL) -m 0644 -t $(TARGET_DIR)/var/www/onvif/ptz_service_files \
		$(@D)/res/ptz_service_files/*

	$(INSTALL) -m 0755 -d $(TARGET_DIR)/var/www/onvif/recording_service_files
	$(INSTALL) -m 0644 -t $(TARGET_DIR)/var/www/onvif/recording_service_files \
		$(@D)/res/recording_service_files/*

	$(INSTALL) -m 0755 -d $(TARGET_DIR)/var/www/onvif/search_service_files
	$(INSTALL) -m 0644 -t $(TARGET_DIR)/var/www/onvif/search_service_files \
		$(@D)/res/search_service_files/*

	$(INSTALL) -m 0755 -d $(TARGET_DIR)/var/www/onvif/wsd_files
	$(INSTALL) -m 0644 -t $(TARGET_DIR)/var/www/onvif/wsd_files \
		$(@D)/res/wsd_files/*

	$(INSTALL) -D -m 0755 $(@D)/onvif_simple_server \
		$(TARGET_DIR)/var/www/onvif/onvif.cgi
	ln -sf onvif.cgi $(TARGET_DIR)/var/www/onvif/device_service
	ln -sf onvif.cgi $(TARGET_DIR)/var/www/onvif/deviceio_service
	ln -sf onvif.cgi $(TARGET_DIR)/var/www/onvif/events_service
	ln -sf onvif.cgi $(TARGET_DIR)/var/www/onvif/imaging_service
	ln -sf onvif.cgi $(TARGET_DIR)/var/www/onvif/media_service
	ln -sf onvif.cgi $(TARGET_DIR)/var/www/onvif/media2_service
	ln -sf onvif.cgi $(TARGET_DIR)/var/www/onvif/ptz_service
	ln -sf onvif.cgi $(TARGET_DIR)/var/www/onvif/search_service
	ln -sf onvif.cgi $(TARGET_DIR)/var/www/onvif/recording_service

	ln -sf /var/www/x/ch0.jpg $(TARGET_DIR)/var/www/onvif/image.cgi

	$(INSTALL) -D -m 0755 $(@D)/onvif_notify_server \
		$(TARGET_DIR)/usr/sbin/onvif_notify_server

	$(INSTALL) -D -m 0755 $(@D)/wsd_simple_server \
		$(TARGET_DIR)/usr/sbin/wsd_simple_server

	$(INSTALL) -D -m 0644 $(@D)/res/onvif.json \
		$(TARGET_DIR)/etc/onvif.json

	# S96onvif_discovery is streamer-specific and installed by the selected streamer package.
	$(INSTALL) -D -m 0755 $(THINGINO_ONVIF_PKGDIR)/files/S97onvif_notify \
		$(TARGET_DIR)/etc/init.d/S97onvif_notify
endef

$(eval $(generic-package))
