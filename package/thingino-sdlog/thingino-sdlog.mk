################################################################################
#
# thingino-sdlog
#
################################################################################

define THINGINO_SDLOG_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(THINGINO_SDLOG_PKGDIR)/files/S97sdlog $(TARGET_DIR)/etc/init.d/S97sdlog
	$(INSTALL) -D -m 0755 $(THINGINO_SDLOG_PKGDIR)/files/sdlog $(TARGET_DIR)/usr/sbin/sdlog
endef

$(eval $(generic-package))
