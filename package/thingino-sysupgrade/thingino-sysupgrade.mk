THINGINO_SYSUPGRADE_SITE_METHOD = local
THINGINO_SYSUPGRADE_SITE = $(BR2_EXTERNAL_THINGINO_PATH)/package/thingino-sysupgrade

define THINGINO_SYSUPGRADE_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(THINGINO_SYSUPGRADE_PKGDIR)/files/gestalt \
		$(TARGET_DIR)/usr/sbin/gestalt

	$(INSTALL) -D -m 0755 $(THINGINO_SYSUPGRADE_PKGDIR)/files/sysupgrade \
		$(TARGET_DIR)/usr/sbin/sysupgrade

	$(INSTALL) -D -m 0755 $(THINGINO_SYSUPGRADE_PKGDIR)/files/sysupgrade-stage2 \
		$(TARGET_DIR)/usr/sbin/sysupgrade-stage2

	$(INSTALL) -D -m 0755 $(BR2_EXTERNAL_THINGINO_PATH)/scripts/cfg-backup.sh \
		$(TARGET_DIR)/usr/sbin/cfg-backup

	$(if $(BR2_PACKAGE_THINGINO_SYSUPGRADE_OEM_UBOOT),\
		$(INSTALL) -D -m 0644 $(THINGINO_SYSUPGRADE_PKGDIR)/files/oem-uboot \
			$(TARGET_DIR)/usr/share/sysupgrade/oem-uboot)

	$(if $(BR2_PACKAGE_THINGINO_SYSUPGRADE_OEM_UBOOT),$(if $(BR2_SOC_VENDOR_SIGMASTAR),\
		$(INSTALL) -D -m 0755 $(THINGINO_SYSUPGRADE_PKGDIR)/files/thingino-update \
			$(TARGET_DIR)/usr/sbin/thingino-update))
endef

$(eval $(generic-package))
