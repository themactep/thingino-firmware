THINGINO_MMC_SITE_METHOD = local
THINGINO_MMC_SITE = $(BR2_EXTERNAL_THINGINO_PATH)/package/thingino-mmc

# XBurst1 drives the MSC with jzmmc; XBurst2 (T40/T41) uses sdhci-ingenic, and
# t32 uses sdhci-jz. The latter two both build as ingenic_sdhci_sdio.ko. S09mmc
# ships the jzmmc name, so patch it for those or the modprobe fails and the card
# slot never comes up. S09mmc also keys the cd_gpio_pin parameter off this name;
# only jzmmc takes it, the sdhci drivers get their pins from platform data.
# The mainline 7.4 kernel builds its MSC host into the image and binds it from
# the device tree, so there is no host module to load.
ifeq ($(KERNEL_VERSION_7),y)
THINGINO_MMC_MODULE =
else ifeq ($(BR2_mips_xburst2)$(if $(filter t32 t33,$(SOC_FAMILY)),y),)
THINGINO_MMC_MODULE = jzmmc_v12
else
THINGINO_MMC_MODULE = ingenic_sdhci_sdio
endif

define THINGINO_MMC_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(THINGINO_MMC_PKGDIR)/files/S09mmc \
		$(TARGET_DIR)/etc/init.d/S09mmc
	$(SED) 's|^MMC_MODULE=.*|MMC_MODULE="$(THINGINO_MMC_MODULE)"|' \
		$(TARGET_DIR)/etc/init.d/S09mmc

	# 180 KB of filesystem modules wait for a card (automount loads them)
	$(if $(BR2_THINGINO_LOW_MEMORY),$(SED) '/modprobe \(vfat\|exfat\) /d' $(TARGET_DIR)/etc/init.d/S09mmc)

	$(INSTALL) -D -m 0755 $(THINGINO_MMC_PKGDIR)/files/mmc \
		$(TARGET_DIR)/usr/sbin/mmc
endef

# formatsd needs mkfs.exfat only, not the rest of exfatprogs
ifeq ($(KERNEL_VERSION_7),y)
define THINGINO_MMC_TRIM_EXFATPROGS
	rm -f $(addprefix $(TARGET_DIR)/usr/sbin/,dump.exfat exfat2img exfatlabel fsck.exfat tune.exfat)
endef
EXFATPROGS_POST_INSTALL_TARGET_HOOKS += THINGINO_MMC_TRIM_EXFATPROGS
endif

$(eval $(generic-package))
