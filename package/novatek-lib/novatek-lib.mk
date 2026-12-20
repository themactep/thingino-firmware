NOVATEK_LIB_SITE_METHOD = git
NOVATEK_LIB_SITE = https://github.com/thingino/novatek-lib
NOVATEK_LIB_SITE_BRANCH = main
NOVATEK_LIB_VERSION = 66d5bb696dfbdf7125efa79cc6782f793c5bab30
NOVATEK_LIB_LICENSE = MIT (repository packaging), PROPRIETARY (prebuilt Novatek HDAL libraries and headers)
NOVATEK_LIB_LICENSE_FILES = LICENSE
NOVATEK_LIB_INSTALL_STAGING = YES

NOVATEK_LIB_BLOBS = $(@D)/$(SOC_FAMILY)/lib/$(NOVATEK_LIB_DROP)/$(NOVATEK_LIBC)/$(NOVATEK_GCC)

define NOVATEK_LIB_INSTALL_STAGING_CMDS
	$(INSTALL) -m 755 -d $(STAGING_DIR)/usr/include/hdal
	$(INSTALL) -m 644 -t $(STAGING_DIR)/usr/include/hdal $(@D)/$(SOC_FAMILY)/include/hdal/*.h
	$(INSTALL) -m 644 -t $(STAGING_DIR)/usr/lib $(NOVATEK_LIB_BLOBS)/*.so
endef

define NOVATEK_LIB_INSTALL_TARGET_CMDS
	$(INSTALL) -m 755 -d $(TARGET_DIR)/usr/lib
	$(INSTALL) -m 644 -t $(TARGET_DIR)/usr/lib $(NOVATEK_LIB_BLOBS)/*.so
endef

$(eval $(generic-package))
