THINGINO_SYSTEM_SITE_METHOD = local
THINGINO_SYSTEM_SITE = $(BR2_EXTERNAL_THINGINO_PATH)/package/thingino-system

define THINGINO_SYSTEM_BUSYBOX_CONFIG_FIXUPS_SWAP
	$(call KCONFIG_ENABLE_OPT,CONFIG_MKSWAP)
	$(call KCONFIG_ENABLE_OPT,CONFIG_FEATURE_MKSWAP_UUID)
	$(call KCONFIG_ENABLE_OPT,CONFIG_SWAPON)
	$(call KCONFIG_ENABLE_OPT,CONFIG_SWAPOFF)
	$(call KCONFIG_ENABLE_OPT,CONFIG_FEATURE_SWAPON_DISCARD)
	$(call KCONFIG_ENABLE_OPT,CONFIG_FEATURE_SWAPON_PRI)
endef

define THINGINO_SYSTEM_BUSYBOX_CONFIG_FIXUPS_NAND
	$(call KCONFIG_ENABLE_OPT,CONFIG_NANDWRITE)
	$(call KCONFIG_ENABLE_OPT,CONFIG_NANDDUMP)
	$(call KCONFIG_ENABLE_OPT,CONFIG_UBIATTACH)
	$(call KCONFIG_ENABLE_OPT,CONFIG_UBIDETACH)
	$(call KCONFIG_ENABLE_OPT,CONFIG_UBIMKVOL)
	$(call KCONFIG_ENABLE_OPT,CONFIG_UBIRMVOL)
	$(call KCONFIG_ENABLE_OPT,CONFIG_UBIRSVOL)
	$(call KCONFIG_ENABLE_OPT,CONFIG_UBIUPDATEVOL)
	$(call KCONFIG_ENABLE_OPT,CONFIG_UBIRENAME)
	$(call KCONFIG_ENABLE_OPT,CONFIG_FEATURE_VOLUMEID_UBIFS)
endef

# modprobe ignores "blacklist" without this, and the alias pass would load
# every driver the profile loads by hand with its own options.
define THINGINO_SYSTEM_BUSYBOX_CONFIG_FIXUPS_MODALIAS
	$(call KCONFIG_ENABLE_OPT,CONFIG_FEATURE_MODPROBE_BLACKLIST)
endef

define THINGINO_SYSTEM_BUSYBOX_CONFIG_FIXUPS
	$(if $(filter y,$(KERNEL_VERSION_7)),$(call THINGINO_SYSTEM_BUSYBOX_CONFIG_FIXUPS_MODALIAS))
	$(if $(filter y,$(BR2_PACKAGE_THINGINO_SYSTEM_SWAP) $(BR2_PACKAGE_THINGINO_SYSTEM_ZRAM)),$(call THINGINO_SYSTEM_BUSYBOX_CONFIG_FIXUPS_SWAP))
	$(if $(filter y,$(BR2_THINGINO_FLASH_NAND)),$(call THINGINO_SYSTEM_BUSYBOX_CONFIG_FIXUPS_NAND))
endef

define THINGINO_SYSTEM_INSTALL_TARGET_CMDS
	# Utilities always installed
	$(INSTALL) -D -m 0755 $(THINGINO_SYSTEM_PKGDIR)/files/firstboot \
		$(TARGET_DIR)/usr/sbin/firstboot
	$(INSTALL) -D -m 0755 $(THINGINO_SYSTEM_PKGDIR)/files/blink \
		$(TARGET_DIR)/usr/sbin/blink
	$(INSTALL) -D -m 0755 $(THINGINO_SYSTEM_PKGDIR)/files/gpio \
		$(TARGET_DIR)/usr/sbin/gpio
	$(INSTALL) -D -m 0755 $(THINGINO_SYSTEM_PKGDIR)/files/led \
		$(TARGET_DIR)/usr/sbin/led
	$(INSTALL) -D -m 0755 $(THINGINO_SYSTEM_PKGDIR)/files/lssdio \
		$(TARGET_DIR)/usr/sbin/lssdio
	$(INSTALL) -D -m 0755 $(THINGINO_SYSTEM_PKGDIR)/files/send2termbin \
		$(TARGET_DIR)/usr/sbin/send2termbin
	$(INSTALL) -D -m 0755 $(THINGINO_SYSTEM_PKGDIR)/files/service \
		$(TARGET_DIR)/usr/sbin/service
	$(INSTALL) -D -m 0755 $(THINGINO_SYSTEM_PKGDIR)/files/timectl \
		$(TARGET_DIR)/usr/sbin/timectl
	$(INSTALL) -D -m 0755 $(THINGINO_SYSTEM_PKGDIR)/files/tzselect \
		$(TARGET_DIR)/usr/sbin/tzselect

	# Optional utilities
	if [ "$(BR2_PACKAGE_THINGINO_SYSTEM_ENTROPY_GENERATOR)" = "y" ]; then \
		$(INSTALL) -D -m 0755 $(THINGINO_SYSTEM_PKGDIR)/files/S01entropy \
			$(TARGET_DIR)/etc/init.d/S01entropy; \
	fi

	if [ "$(BR2_PACKAGE_THINGINO_SYSTEM_RTC_OFFSET)" = "y" ]; then \
		$(INSTALL) -D -m 0755 $(THINGINO_SYSTEM_PKGDIR)/files/rtc-offset \
			$(TARGET_DIR)/usr/sbin/rtc-offset; \
	fi

	if [ "$(BR2_PACKAGE_THINGINO_SYSTEM_AUTOMOUNT)" = "y" ]; then \
		mkdir -p $(TARGET_DIR)/usr/lib/mdev; \
		$(INSTALL) -D -m 0755 $(THINGINO_SYSTEM_PKGDIR)/files/automount \
			$(TARGET_DIR)/usr/lib/mdev/automount; \
		if [ "$(KERNEL_VERSION_7)" != "y" ]; then \
			$(INSTALL) -D -m 0755 $(THINGINO_SYSTEM_PKGDIR)/files/S30mdev \
				$(TARGET_DIR)/etc/init.d/S30mdev; \
		fi; \
	fi

	if [ "$(BR2_THINGINO_SDCARD)" = "y" ] || [ "$(BR2_THINGINO_DEV_DASHCAM)" = "y" ]; then \
		$(INSTALL) -D -m 0755 $(THINGINO_SYSTEM_PKGDIR)/files/formatsd \
			$(TARGET_DIR)/usr/sbin/formatsd; \
		$(INSTALL) -D -m 0755 $(THINGINO_SYSTEM_PKGDIR)/files/mmc-system-disk \
			$(TARGET_DIR)/usr/sbin/mmc-system-disk; \
	fi
	if [ "$(BR2_THINGINO_SDCARD)" = "y" ]; then \
		$(INSTALL) -D -m 0755 $(THINGINO_SYSTEM_PKGDIR)/files/envfromcard \
			$(TARGET_DIR)/usr/sbin/envfromcard; \
	fi

	if [ "$(BR2_PACKAGE_THINGINO_SYSTEM_SWAP)" = "y" ]; then \
		$(INSTALL) -D -m 0755 $(THINGINO_SYSTEM_PKGDIR)/files/S35swap \
			$(TARGET_DIR)/etc/init.d/S35swap; \
	fi

	if [ "$(BR2_PACKAGE_THINGINO_SYSTEM_ZRAM)" = "y" ]; then \
		$(INSTALL) -D -m 0755 $(THINGINO_SYSTEM_PKGDIR)/files/S12swap \
			$(TARGET_DIR)/etc/init.d/S12swap; \
	fi

	# 7.x loads drivers by modalias: mdev -d, a MODALIAS rule in mdev.conf
	# and one modprobe pass over every modalias already in sysfs. It
	# replaces S30mdev (SD automount, scan only). mdev.conf and the
	# modprobe.d blacklist are written by scripts/rootfs_script.sh.
	if [ "$(KERNEL_VERSION_7)" = "y" ]; then \
		$(INSTALL) -D -m 0755 $(THINGINO_SYSTEM_PKGDIR)/files/S10modalias \
			$(TARGET_DIR)/etc/init.d/S10modalias; \
		$(INSTALL) -D -m 0644 $(THINGINO_SYSTEM_PKGDIR)/files/sysctl.vm \
			$(TARGET_DIR)/etc/sysctl.d/10-vm.conf; \
	fi

	# The A1 keeps USB and its disk filesystems out of the kernel image -
	# nothing mounts a disk or talks USB before userspace, and that is what
	# lets the kernel fit the 1600 KiB partition. Without modalias loading
	# (3.10/4.4) dwc2 is a platform driver nobody probes, so it goes first
	# so the bus exists, and usb-storage is listed too. /usr/lib/mdev/automount
	# then mounts with "mount -t auto", which only tries filesystems already
	# listed in /proc/filesystems, so ext4 and vfat have to be resident before
	# the first disk appears on every kernel: no modalias names a filesystem.
	# modprobe pulls usbcore/usb-common in behind usb-storage, jbd2/mbcache
	# behind ext4, and fat behind vfat.
	if [ "$(SOC_FAMILY)" = "a1" ]; then \
		mkdir -p $(TARGET_DIR)/etc/modules.d; \
		{ if [ "$(KERNEL_VERSION_7)" != "y" ]; then \
			  echo "dwc2"; \
		  fi; \
		  echo "ext4"; \
		  echo "vfat"; \
		  if [ "$(KERNEL_VERSION_7)" != "y" ] && \
		     [ "$(BR2_PACKAGE_THINGINO_KOPT_USB_MASS_STORAGE)" = "y" ]; then \
			  echo "usb-storage"; \
		  fi; \
		} > $(TARGET_DIR)/etc/modules.d/30-storage; \
	fi

	# Platform utilities. One block per vendor, each installing out of its own
	# files/<vendor>/ -- these read SoC registers, so there is nothing shared to
	# factor out. The optional ones keep the gates they already had.
	if [ "$(BR2_PACKAGE_THINGINO_SYSTEM_INGENIC)" = "y" ]; then \
		$(INSTALL) -D -m 0755 $(THINGINO_SYSTEM_PKGDIR)/files/ingenic/soc \
			$(TARGET_DIR)/usr/sbin/soc; \
		$(INSTALL) -D -m 0755 $(THINGINO_SYSTEM_PKGDIR)/files/ingenic/S03mac \
			$(TARGET_DIR)/etc/init.d/S03mac; \
		$(INSTALL) -D -m 0644 $(THINGINO_SYSTEM_PKGDIR)/files/ingenic/lib-serial-mac \
			$(TARGET_DIR)/etc/init.d/lib-serial-mac; \
		if [ "$(BR2_PACKAGE_THINGINO_SYSTEM_USB_ROLE)" = "y" ]; then \
			$(INSTALL) -D -m 0755 $(THINGINO_SYSTEM_PKGDIR)/files/ingenic/usb-role \
				$(TARGET_DIR)/usr/sbin/usb-role; \
		fi; \
		if [ "$(BR2_PACKAGE_THINGINO_SYSTEM_SENSOR_UTILS)" = "y" ]; then \
			$(INSTALL) -D -m 0755 $(THINGINO_SYSTEM_PKGDIR)/files/ingenic/sensor \
				$(TARGET_DIR)/usr/sbin/sensor; \
		fi; \
	fi
	if [ "$(BR2_PACKAGE_THINGINO_SYSTEM_NOVATEK)" = "y" ]; then \
		$(INSTALL) -D -m 0755 $(THINGINO_SYSTEM_PKGDIR)/files/novatek/soc \
			$(TARGET_DIR)/usr/sbin/soc; \
		$(SED) 's/@SOC_MODEL@/$(SOC_MODEL)/' $(TARGET_DIR)/usr/sbin/soc; \
		$(INSTALL) -D -m 0644 $(THINGINO_SYSTEM_PKGDIR)/files/novatek/lib-serial-mac \
			$(TARGET_DIR)/etc/init.d/lib-serial-mac; \
		if [ "$(BR2_PACKAGE_THINGINO_KOPT_USB_MASS_STORAGE)" = "y" ]; then \
			mkdir -p $(TARGET_DIR)/etc/modules.d; \
			printf '%s\n' ehci-hcd usb-storage > $(TARGET_DIR)/etc/modules.d/30-storage; \
		fi; \
		if [ "$(BR2_PACKAGE_NOVATEK_UBOOT_BOOT_SD)" = "y" ]; then \
			$(INSTALL) -D -m 0755 $(THINGINO_SYSTEM_PKGDIR)/files/novatek/S02growroot \
				$(TARGET_DIR)/etc/init.d/S02growroot; \
			$(INSTALL) -D -m 0755 $(THINGINO_SYSTEM_PKGDIR)/files/novatek/S03nandimport \
				$(TARGET_DIR)/etc/init.d/S03nandimport; \
		fi; \
	fi
	if [ "$(BR2_PACKAGE_THINGINO_SYSTEM_SIGMASTAR)" = "y" ]; then \
		$(INSTALL) -D -m 0755 $(THINGINO_SYSTEM_PKGDIR)/files/sigmastar/soc \
			$(TARGET_DIR)/usr/sbin/soc; \
		$(INSTALL) -D -m 0755 $(THINGINO_SYSTEM_PKGDIR)/files/sigmastar/S03mac \
			$(TARGET_DIR)/etc/init.d/S03mac; \
		$(INSTALL) -D -m 0644 $(THINGINO_SYSTEM_PKGDIR)/files/sigmastar/lib-serial-mac \
			$(TARGET_DIR)/etc/init.d/lib-serial-mac; \
		if [ "$(BR2_PACKAGE_THINGINO_SYSTEM_USB_ROLE)" = "y" ]; then \
			$(INSTALL) -D -m 0755 $(THINGINO_SYSTEM_PKGDIR)/files/sigmastar/usb-role \
				$(TARGET_DIR)/usr/sbin/usb-role; \
		fi; \
		if [ "$(BR2_PACKAGE_THINGINO_SYSTEM_SENSOR_UTILS)" = "y" ]; then \
			$(INSTALL) -D -m 0755 $(THINGINO_SYSTEM_PKGDIR)/files/sigmastar/sensor \
				$(TARGET_DIR)/usr/sbin/sensor; \
		fi; \
	fi
endef

$(eval $(generic-package))
