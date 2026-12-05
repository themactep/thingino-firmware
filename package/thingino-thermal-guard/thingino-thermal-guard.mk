################################################################################
#
# thingino-thermal-guard
#
################################################################################

define THINGINO_THERMAL_GUARD_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(THINGINO_THERMAL_GUARD_PKGDIR)/files/S32thermal-guard $(TARGET_DIR)/etc/init.d/S32thermal-guard
	$(INSTALL) -D -m 0755 $(THINGINO_THERMAL_GUARD_PKGDIR)/files/thermal-guard $(TARGET_DIR)/usr/sbin/thermal-guard
endef

$(eval $(generic-package))
