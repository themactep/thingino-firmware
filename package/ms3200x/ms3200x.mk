MS3200X_VERSION = 1.0
MS3200X_SITE = $(BR2_EXTERNAL_THINGINO_PATH)/package/ms3200x
MS3200X_SITE_METHOD = local
MS3200X_LICENSE = MIT

define MS3200X_BUILD_CMDS
	$(TARGET_CC) $(TARGET_CFLAGS) -Os -Wall -Wextra -o $(@D)/ms3200x \
		$(@D)/files/ms3200x.c $(TARGET_LDFLAGS)
endef

define MS3200X_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(@D)/ms3200x $(TARGET_DIR)/usr/bin/ms3200x
endef

$(eval $(generic-package))
