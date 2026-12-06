################################################################################
#
# novatek-hdal
#
################################################################################

NOVATEK_HDAL_SITE = $(call qstrip,$(BR2_PACKAGE_NOVATEK_HDAL_BLOBS))
NOVATEK_HDAL_SITE_METHOD = local
NOVATEK_HDAL_LICENSE = PROPRIETARY
NOVATEK_HDAL_INSTALL_STAGING = YES
NOVATEK_HDAL_DEPENDENCIES = linux

ifeq ($(BR2_PACKAGE_NOVATEK_HDAL)$(NOVATEK_HDAL_SITE),y)
$(error BR2_PACKAGE_NOVATEK_HDAL_BLOBS is empty: set it in user/<camera>/local.fragment)
endif

NOVATEK_HDAL_SENSOR = $(call qstrip,$(BR2_SENSOR_1_NAME))
NOVATEK_HDAL_MODDIR = $(TARGET_DIR)/lib/modules/$(LINUX_VERSION_PROBED)
NOVATEK_HDAL_DEPENDENCIES += host-thingino-jct
NOVATEK_HDAL_JCT = $(HOST_DIR)/bin/jct
NOVATEK_HDAL_CAMERA_JSON = $(BR2_EXTERNAL_THINGINO_PATH)/$(CAMERA_SUBDIR)/$(CAMERA)/thingino.json

# The speaker-amp enable line, gpio.speaker in thingino.json (a bare int is
# active high, {"pin": N, "active_low": true} active low), for the raptor
# HAL, which drives it around playback.
define NOVATEK_HDAL_BOARD_CONF
	spk=; spk_al=0; \
	if [ -r $(NOVATEK_HDAL_CAMERA_JSON) ]; then \
		spk=$$($(NOVATEK_HDAL_JCT) $(NOVATEK_HDAL_CAMERA_JSON) get gpio.speaker.pin 2>/dev/null); \
		[ -n "$$spk" ] || spk=$$($(NOVATEK_HDAL_JCT) $(NOVATEK_HDAL_CAMERA_JSON) get gpio.speaker 2>/dev/null); \
		[ "$$($(NOVATEK_HDAL_JCT) $(NOVATEK_HDAL_CAMERA_JSON) get gpio.speaker.active_low 2>/dev/null)" = true ] && spk_al=1; \
	fi; \
	case "$$spk" in "" | *[!0-9]*) spk=-1 ;; esac; \
	printf 'spk_gpio=%s\nspk_active_low=%s\n' "$$spk" "$$spk_al" > $(TARGET_DIR)/etc/hdal-board.conf
endef

# The sensor driver itself comes from novatek-sensors, built from source.
# Stock's load order (S10_SysInit2). The *_id_list masks are what stock
# passes on NA51084-class chips such as the NT98529.
define NOVATEK_HDAL_MODULES_D
	printf '%s\n' \
		kwrap kdrv_builtin kdrv_comm kdrv_gfx2d kdrv_videocapture \
		kdrv_videoprocess kflow_common nvt_videosprite kflow_videocapture \
		kflow_videoprocess kdrv_afn_neon kdrv_afn nvt_gfx \
		"nvt_sen_$(NOVATEK_HDAL_SENSOR) sen_cfg_path=/etc/sensor/sen_$(NOVATEK_HDAL_SENSOR).cfg" \
		kdrv_h26x nvt_vencrc kflow_videoenc \
		"nvt_isp isp_id_list=0x1B" "nvt_awb awb_id_list=0x1B" \
		"nvt_iq iq_id_list=0x1B" "nvt_ae ae_id_list=0x1B" \
		> $(TARGET_DIR)/etc/modules.d/30-hdal
endef

define NOVATEK_HDAL_INSTALL_STAGING_CMDS
	$(INSTALL) -d $(STAGING_DIR)/usr/include/hdal
	$(INSTALL) -m 0644 -t $(STAGING_DIR)/usr/include/hdal $(@D)/include/*.h
	$(INSTALL) -m 0644 -t $(STAGING_DIR)/usr/lib $(@D)/lib/*.so
endef

define NOVATEK_HDAL_INSTALL_TARGET_CMDS
	$(INSTALL) -d $(NOVATEK_HDAL_MODDIR)/hdal $(TARGET_DIR)/etc/modules.d $(TARGET_DIR)/etc/sensor
	$(INSTALL) -D -m 0644 $(@D)/vos/kwrap/kwrap.ko $(NOVATEK_HDAL_MODDIR)/vos/kwrap/kwrap.ko
	cd $(@D)/hdal && for m in \
		kdrv_builtin/kdrv_builtin.ko comm/kdrv_comm.ko kdrv_gfx2d/kdrv_gfx2d.ko \
		kdrv_videocapture/kdrv_videocapture.ko kdrv_videoprocess/kdrv_videoprocess.ko \
		kflow_common/kflow_common.ko kflow_gfx/videosprite/nvt_videosprite.ko \
		kflow_videocapture/kflow_videocapture.ko kflow_videoprocess/kflow_videoprocess.ko \
		kdrv_gfx2d/kdrv_affine/affine_neon/kdrv_afn_neon.ko kdrv_gfx2d/kdrv_affine/kdrv_afn.ko \
		kflow_gfx/nvt_gfx.ko kdrv_videocodec/kdrv_h26x.ko nvt_vencrc/nvt_vencrc.ko \
		kflow_videoenc/unit/kflow_videoenc.ko isp/nvt_isp.ko awb/nvt_awb.ko iq/nvt_iq.ko ae/nvt_ae.ko; do \
		$(INSTALL) -D -m 0644 $$m $(NOVATEK_HDAL_MODDIR)/hdal/$$m || exit 1; \
	done
	$(INSTALL) -m 0644 -t $(TARGET_DIR)/usr/lib $(@D)/lib/*.so
	$(INSTALL) -m 0644 $(@D)/sensor/sen_$(NOVATEK_HDAL_SENSOR).cfg $(TARGET_DIR)/etc/sensor/
	if [ -f $(@D)/sensor/$(NOVATEK_HDAL_SENSOR)_isp.dtb ]; then \
		$(INSTALL) -m 0644 $(@D)/sensor/$(NOVATEK_HDAL_SENSOR)_isp.dtb $(TARGET_DIR)/etc/sensor/; \
	fi
	# The camera's MIPI lane and pinmux wiring, read by the raptor HAL.
	if [ -f $(dir $(CAMERA_CONFIG_REAL))$(NOVATEK_HDAL_SENSOR).pinmux ]; then \
		$(INSTALL) -m 0644 $(dir $(CAMERA_CONFIG_REAL))$(NOVATEK_HDAL_SENSOR).pinmux \
			$(TARGET_DIR)/etc/sensor/; \
	fi
	$(NOVATEK_HDAL_MODULES_D)
	$(NOVATEK_HDAL_BOARD_CONF)
	$(INSTALL) -D -m 0755 $(NOVATEK_HDAL_PKGDIR)/files/S10debugfs $(TARGET_DIR)/etc/init.d/S10debugfs
	$(INSTALL) -D -m 0755 $(NOVATEK_HDAL_PKGDIR)/files/S98nvtclk $(TARGET_DIR)/etc/init.d/S98nvtclk
endef

$(eval $(generic-package))
