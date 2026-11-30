THINGINO_JCT_SITE_METHOD = git
THINGINO_JCT_SITE = https://github.com/themactep/jct
THINGINO_JCT_SITE_BRANCH = master
THINGINO_JCT_VERSION = 46e15ef8a8688842bd7ef2d86ed03977360eeaa1

THINGINO_JCT_LICENSE = MIT
THINGINO_JCT_LICENSE_FILES = LICENSE

# This package provides development files (headers and libraries)
THINGINO_JCT_INSTALL_STAGING = YES

define THINGINO_JCT_BUILD_CMDS
	$(TARGET_MAKE_ENV) $(MAKE) \
		CROSS_COMPILE=$(TARGET_CROSS) \
		LDFLAGS="$(TARGET_LDFLAGS)" \
		-C $(@D) lib jct
endef

define THINGINO_JCT_INSTALL_STAGING_CMDS
	$(INSTALL) -D -m 0644 $(@D)/libjct.a \
		$(STAGING_DIR)/usr/lib/libjct.a
	$(INSTALL) -D -m 0755 $(@D)/libjct.so \
		$(STAGING_DIR)/usr/lib/libjct.so.1.0.0
	$(INSTALL) -D -m 0644 $(@D)/src/json_config.h \
		$(STAGING_DIR)/usr/include/json_config.h
	$(INSTALL) -D -m 0644 $(@D)/src/json.h \
		$(STAGING_DIR)/usr/include/json.h
	$(INSTALL) -D -m 0644 $(@D)/src/json-c/json.h \
		$(STAGING_DIR)/usr/include/json-c/json.h
	$(INSTALL) -D -m 0644 $(@D)/src/json-c.pc \
		$(STAGING_DIR)/usr/lib/pkgconfig/json-c.pc
	ln -sf libjct.so.1.0.0 $(STAGING_DIR)/usr/lib/libjct.so.1
	ln -sf libjct.so.1.0.0 $(STAGING_DIR)/usr/lib/libjct.so
	ln -sf libjct.so.1.0.0 $(STAGING_DIR)/usr/lib/libjson-c.so
	ln -sf libjct.so.1.0.0 $(STAGING_DIR)/usr/lib/libjson.so
	ln -sf libjct.a $(STAGING_DIR)/usr/lib/libjson-c.a
	ln -sf libjct.a $(STAGING_DIR)/usr/lib/libjson.a
endef

define THINGINO_JCT_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(@D)/jct \
		$(TARGET_DIR)/usr/bin/jct.real
	$(INSTALL) -D -m 0755 $(THINGINO_JCT_PKGDIR)/files/jct \
		$(TARGET_DIR)/usr/bin/jct
	$(INSTALL) -D -m 0755 $(@D)/libjct.so \
		$(TARGET_DIR)/usr/lib/libjct.so.1.0.0
	$(INSTALL) -D -m 0644 $(@D)/libjct.a \
		$(TARGET_DIR)/usr/lib/libjct.a
	$(INSTALL) -D -m 0644 $(@D)/src/json_config.h \
		$(TARGET_DIR)/usr/include/json_config.h
	$(INSTALL) -D -m 0644 $(@D)/src/json.h \
		$(TARGET_DIR)/usr/include/json.h
	$(INSTALL) -D -m 0644 $(@D)/src/json-c/json.h \
		$(TARGET_DIR)/usr/include/json-c/json.h
	ln -sf libjct.so.1.0.0 $(TARGET_DIR)/usr/lib/libjct.so.1
	ln -sf libjct.so.1.0.0 $(TARGET_DIR)/usr/lib/libjct.so
	ln -sf libjct.so.1.0.0 $(TARGET_DIR)/usr/lib/libjson-c.so
	ln -sf libjct.so.1.0.0 $(TARGET_DIR)/usr/lib/libjson.so
	ln -sf libjct.a $(TARGET_DIR)/usr/lib/libjson-c.a
	ln -sf libjct.a $(TARGET_DIR)/usr/lib/libjson.a
endef

define HOST_THINGINO_JCT_BUILD_CMDS
	$(HOST_MAKE_ENV) $(MAKE) \
		CC="$(HOSTCC)" \
		LD="$(HOSTCC)" \
		AR="$(HOSTAR)" \
		RANLIB="$(HOSTRANLIB)" \
		-C $(@D) lib jct
endef

define HOST_THINGINO_JCT_INSTALL_CMDS
	$(INSTALL) -D -m 0755 $(@D)/jct $(HOST_DIR)/bin/jct
endef

$(eval $(generic-package))
$(eval $(host-generic-package))
