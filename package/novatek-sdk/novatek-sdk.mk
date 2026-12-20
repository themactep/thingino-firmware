NOVATEK_SDK_SITE_METHOD = git
NOVATEK_SDK_SITE = https://github.com/thingino/novatek-sdk
NOVATEK_SDK_SITE_BRANCH = main
NOVATEK_SDK_VERSION = 2b906b7b28b28f7d598d87fc07bd18e59e1ed08c
NOVATEK_SDK_LICENSE = GPL-2.0 (sensor drivers, Makefile), PROPRIETARY (prebuilt HDAL modules, sensor configuration and tuning)
NOVATEK_SDK_LICENSE_FILES = LICENSE
NOVATEK_SDK_DEPENDENCIES = linux novatek-lib

NOVATEK_SDK_FAMILY = $(@D)/$(SOC_FAMILY)
NOVATEK_SDK_KMOD = $(NOVATEK_SDK_FAMILY)/kmod-$(NOVATEK_KREL)-$(NOVATEK_KMOD_DROP)-$(NOVATEK_LIBC)-$(NOVATEK_GCC)
NOVATEK_SDK_BOARD = $(call qstrip,$(BR2_PACKAGE_NOVATEK_SDK_SENSOR_BOARD))

# The sensor driver is built from sensor-src against the HDAL modules, which
# ship no Module.symvers: take their CRCs from the modules themselves.
NOVATEK_SDK_MODULE_SUBDIRS = $(SOC_FAMILY)/sensor-src
define NOVATEK_SDK_HDAL_SYMVERS
	cd $(NOVATEK_SDK_KMOD) && find hdal vos -name '*.ko' | sort | while read ko; do \
		$(TARGET_NM) $$ko | awk -v m="$${ko%.ko}" \
			'/ __crc_/ { sub("__crc_", "", $$3); printf "0x%s\t%s\t%s\tEXPORT_SYMBOL\n", $$1, $$3, m }'; \
	done > $(@D)/hdal.symvers
endef
NOVATEK_SDK_PRE_BUILD_HOOKS += NOVATEK_SDK_HDAL_SYMVERS
NOVATEK_SDK_MODULE_MAKE_OPTS = \
	SENSOR=$(NOVATEK_SDK_SENSOR) \
	KBUILD_EXTRA_SYMBOLS=$(@D)/hdal.symvers

NOVATEK_SDK_SENSOR = $(call qstrip,$(BR2_SENSOR_1_NAME))
NOVATEK_SDK_MODDIR = $(TARGET_DIR)/lib/modules/$(LINUX_VERSION_PROBED)
NOVATEK_SDK_DEPENDENCIES += host-thingino-jct
NOVATEK_SDK_JCT = $(HOST_DIR)/bin/jct
NOVATEK_SDK_CAMERA_JSON = $(BR2_EXTERNAL_THINGINO_PATH)/$(CAMERA_SUBDIR)/$(CAMERA)/thingino.json

# The speaker-amp enable line, gpio.speaker in thingino.json (a bare int is
# active high, {"pin": N, "active_low": true} active low), for the raptor
# HAL, which drives it around playback.
define NOVATEK_SDK_BOARD_CONF
	spk=; spk_al=0; \
	if [ -r $(NOVATEK_SDK_CAMERA_JSON) ]; then \
		spk=$$($(NOVATEK_SDK_JCT) $(NOVATEK_SDK_CAMERA_JSON) get gpio.speaker.pin 2>/dev/null); \
		[ -n "$$spk" ] || spk=$$($(NOVATEK_SDK_JCT) $(NOVATEK_SDK_CAMERA_JSON) get gpio.speaker 2>/dev/null); \
		[ "$$($(NOVATEK_SDK_JCT) $(NOVATEK_SDK_CAMERA_JSON) get gpio.speaker.active_low 2>/dev/null)" = true ] && spk_al=1; \
	fi; \
	case "$$spk" in "" | *[!0-9]*) spk=-1 ;; esac; \
	printf 'spk_gpio=%s\nspk_active_low=%s\n' "$$spk" "$$spk_al" > $(TARGET_DIR)/etc/hdal-board.conf
endef

# Stock's load order (S10_SysInit2). The *_id_list masks are what stock
# passes on NA51084-class chips such as the NT98529.
define NOVATEK_SDK_MODULES_D
	printf '%s\n' \
		kwrap kdrv_builtin kdrv_comm kdrv_gfx2d kdrv_videocapture \
		kdrv_videoprocess kflow_common nvt_videosprite kflow_videocapture \
		kflow_videoprocess \
		"nvt_sen_$(NOVATEK_SDK_SENSOR) sen_cfg_path=/etc/sensor/sen_$(NOVATEK_SDK_SENSOR).cfg" \
		kdrv_h26x nvt_vencrc kflow_videoenc \
		"nvt_isp isp_id_list=0x1B" "nvt_awb awb_id_list=0x1B" \
		"nvt_iq iq_id_list=0x1B" "nvt_ae ae_id_list=0x1B" \
		> $(TARGET_DIR)/etc/modules.d/30-hdal
endef

define NOVATEK_SDK_INSTALL_TARGET_CMDS
	$(INSTALL) -d $(NOVATEK_SDK_MODDIR)/hdal $(TARGET_DIR)/etc/modules.d $(TARGET_DIR)/etc/sensor
	$(INSTALL) -D -m 0644 $(NOVATEK_SDK_KMOD)/vos/kwrap/kwrap.ko $(NOVATEK_SDK_MODDIR)/vos/kwrap/kwrap.ko
	cd $(NOVATEK_SDK_KMOD)/hdal && for m in \
		kdrv_builtin/kdrv_builtin.ko comm/kdrv_comm.ko kdrv_gfx2d/kdrv_gfx2d.ko \
		kdrv_videocapture/kdrv_videocapture.ko kdrv_videoprocess/kdrv_videoprocess.ko \
		kflow_common/kflow_common.ko kflow_gfx/videosprite/nvt_videosprite.ko \
		kflow_videocapture/kflow_videocapture.ko kflow_videoprocess/kflow_videoprocess.ko \
		kdrv_videocodec/kdrv_h26x.ko nvt_vencrc/nvt_vencrc.ko \
		kflow_videoenc/unit/kflow_videoenc.ko isp/nvt_isp.ko awb/nvt_awb.ko iq/nvt_iq.ko ae/nvt_ae.ko; do \
		$(INSTALL) -D -m 0644 $$m $(NOVATEK_SDK_MODDIR)/hdal/$$m || exit 1; \
	done
	$(INSTALL) -m 0644 $(NOVATEK_SDK_FAMILY)/sensor-cfg/$(NOVATEK_SDK_BOARD)/sen_$(NOVATEK_SDK_SENSOR).cfg $(TARGET_DIR)/etc/sensor/
	if [ -f $(NOVATEK_SDK_FAMILY)/sensor-iq/$(NOVATEK_SDK_BOARD)/$(NOVATEK_SDK_SENSOR)_isp.dtb ]; then \
		$(INSTALL) -m 0644 $(NOVATEK_SDK_FAMILY)/sensor-iq/$(NOVATEK_SDK_BOARD)/$(NOVATEK_SDK_SENSOR)_isp.dtb $(TARGET_DIR)/etc/sensor/; \
	fi
	# The camera's MIPI lane and pinmux wiring, read by the raptor HAL.
	if [ -f $(dir $(CAMERA_CONFIG_REAL))$(NOVATEK_SDK_SENSOR).pinmux ]; then \
		$(INSTALL) -m 0644 $(dir $(CAMERA_CONFIG_REAL))$(NOVATEK_SDK_SENSOR).pinmux \
			$(TARGET_DIR)/etc/sensor/; \
	fi
	$(NOVATEK_SDK_MODULES_D)
	$(NOVATEK_SDK_BOARD_CONF)
	$(INSTALL) -D -m 0755 $(NOVATEK_SDK_PKGDIR)/files/S10debugfs $(TARGET_DIR)/etc/init.d/S10debugfs
	$(INSTALL) -D -m 0755 $(NOVATEK_SDK_PKGDIR)/files/S98nvtclk $(TARGET_DIR)/etc/init.d/S98nvtclk
endef

$(eval $(kernel-module))
$(eval $(generic-package))
