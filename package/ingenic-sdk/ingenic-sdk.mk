INGENIC_SDK_SITE_METHOD = git
INGENIC_SDK_SITE = https://github.com/themactep/ingenic-sdk
INGENIC_SDK_SITE_BRANCH = master
INGENIC_SDK_VERSION = fb8d2ee6236b3ebeaf9b01edc824dd4727e3723e

INGENIC_SDK_LICENSE = GPL-3.0
INGENIC_SDK_LICENSE_FILES = LICENSE

# Ensure thingino-core is installed before ingenic-sdk so thingino.json is available
INGENIC_SDK_DEPENDENCIES = thingino-core host-thingino-jct

# Optional ISP firmware version for sensor IQ selection. When set, IQ tuning is
# taken from sensor-iq/<soc>/<version>/ (e.g. t23 2.10) instead of the flat
# per-soc default. Empty selects the primary version.
SENSOR_ISP_FW = $(call qstrip,$(BR2_SENSOR_ISP_FW))

INGENIC_SDK_MODULE_MAKE_OPTS = \
	SOC_FAMILY=$(SOC_FAMILY) \
	KERNEL_VERSION=$(KERNEL_VERSION) \
	INSTALL_MOD_PATH=$(TARGET_DIR) \
	INSTALL_MOD_DIR=ingenic \
	SENSOR_1_MODEL=$(SENSOR_1_MODEL) \
	$(MULTI_SENSOR_ENABLED) \
	$(MULTI_SENSOR_1_ENABLED) \
	$(MULTI_SENSOR_2_ENABLED)

ifeq ($(KERNEL_VERSION),3.10.14)
INGENIC_SDK_EXTRA_CFLAGS = -DCONFIG_KERNEL_3_10
else
INGENIC_SDK_EXTRA_CFLAGS = -DCONFIG_KERNEL_4_4_94
endif

ifeq ($(BR2_MIPS_NAN_2008),y)
INGENIC_SDK_EXTRA_CFLAGS += -mnan=legacy
endif

ifeq ($(BR2_INGENIC_SDK_ISP_TRACE),y)
INGENIC_SDK_EXTRA_CFLAGS += -DCONFIG_JZ_ISP_TRACE
define INGENIC_SDK_LINUX_CONFIG_FIXUPS
	$(call KCONFIG_ENABLE_OPT,CONFIG_JZ_ISP_TRACE)
endef
endif

# open-tx-isp's tx_isp_sinfo owns /proc/jz/sensor and is the registry both
# userspaces resolve a sensor through (IMP_ISP_AddSensor -> driver_add/bind),
# so the sensor modules always feed it - that is the SENSOR_PROC_OWNED_BY_ISP
# hook in common/isp/<arch>/include/sensor-common.h.
#
# OpenIMP's Raptor model reads the same registry as the indexed sensorN/ tree,
# and the sensor modules must not create the procfs node in that case: procfs
# resolves a duplicated name to the last registrant, so the vendor flat tree
# would shadow sensorN/ and Raptor could not autodetect the active sensor.
ifeq ($(BR2_PACKAGE_THINGINO_ISP_OPEN),y)
INGENIC_SDK_EXTRA_CFLAGS += -DSENSOR_PROC_OWNED_BY_ISP
# The stock libimp.so userspace (prudynt, and the open driver's libimp.so
# compatibility goal) reads the vendor's flat /proc/jz/sensor/{width,height,
# max_fps,...} tree - which also carries max_fps, a value the T23 open driver
# does not expose. Publish it for the consumers that read it: the vendor
# libimp, or prudynt. OpenIMP/raptor resolve the sensor through the registry
# and the flat tree would shadow sensorN/, so leave it off for them.
ifneq ($(filter y,$(BR2_PACKAGE_THINGINO_ISP_OPEN_VENDOR_LIBIMP) $(BR2_PACKAGE_THINGINO_STREAMER_PRUDYNT)),)
INGENIC_SDK_EXTRA_CFLAGS += -DSENSOR_PROC_PUBLISH_FLAT_TREE
endif
else ifneq ($(filter $(SOC_FAMILY),t23 t31 t40 t41),)
# Proprietary ISP: compile the SDK registry (common/isp/common/tx-isp-sinfo.c)
# into tx-isp-<soc> and feed it from the sensor modules via the
# SENSOR_REGISTRY_IN_SDK hook, the same sensorN/ ABI the open stack uses.
# The vendor flat tree stays published by the sensor modules: prudynt reads
# /proc/jz/sensor/{width,height,max_fps,min_fps}, which the registry cannot
# supply for every family (the sensor attribute carries no min/max fps).
INGENIC_SDK_EXTRA_CFLAGS += -DSENSOR_REGISTRY_IN_SDK
INGENIC_SDK_MODULE_MAKE_OPTS += SENSOR_REGISTRY_IN_SDK=1
endif

INGENIC_SDK_MODULE_MAKE_OPTS += EXTRA_CFLAGS="$(INGENIC_SDK_EXTRA_CFLAGS)"

# SENSOR_N_MODEL comes from the top-level make, which reads the camera
# defconfig only. A user local.fragment that drops a dual-sensor profile to
# BR2_THINGINO_IMAGE_SENSOR_QTY=1 reaches .config but not that export, so the
# second sensor's module/IQ install ran with no bin name. The .config wins.
ifeq ($(BR2_THINGINO_IMAGE_SENSOR_QTY),1)
SENSOR_2_MODEL :=
endif

# Per-camera IQ file overrides. A bare file name (no '/') is resolved against
# the SDK's sensor-iq/<SOC_FAMILY>/ directory; anything else is a path relative
# to the BR2_EXTERNAL root.
ifneq ($(call qstrip,$(BR2_SENSOR_1_IQ_FILE)),)
	SENSOR_1_IQ_OVERRIDE = $(call qstrip,$(BR2_SENSOR_1_IQ_FILE))
endif
ifneq ($(call qstrip,$(BR2_SENSOR_2_IQ_FILE)),)
	SENSOR_2_IQ_OVERRIDE = $(call qstrip,$(BR2_SENSOR_2_IQ_FILE))
endif
SENSOR_1_NCU_FILE = $(call qstrip,$(BR2_SENSOR_1_NCU_FILE))

# Old SDK's don't set the SOC in the IQ file name
ifneq ($(SENSOR_1_MODEL),)
	ifneq ($(filter $(SOC_FAMILY),t10 t20 t30),)
		SENSOR_1_CONFIG_NAME = $(SENSOR_1_MODEL).bin
	else
		SENSOR_1_CONFIG_NAME = $(SENSOR_1_MODEL)-$(SOC_FAMILY).bin
	endif

	ifneq ($(BR2_THINGINO_IMAGE_SENSOR_QTY),1)
		MULTI_SENSOR_ENABLED   = CONFIG_MULTI_SENSOR=1
		SENSOR_1_CONFIG_NAME   = $(patsubst %s0,%,$(SENSOR_1_MODEL))-$(SOC_FAMILY).bin
		SENSOR_1_BIN_NAME      = $(patsubst %s0,%,$(SENSOR_1_MODEL))
		MULTI_SENSOR_1_ENABLED = SENSOR_1_MODEL=$(SENSOR_1_MODEL)
		MULTI_SENSOR_2_ENABLED = SENSOR_2_MODEL=$(SENSOR_2_MODEL)
		SENSOR_2_BIN_NAME      = $(patsubst %s1,%,$(SENSOR_2_MODEL))
		SENSOR_2_CONFIG_NAME   = $(patsubst %s1,%,$(SENSOR_2_MODEL))-$(SOC_FAMILY).bin
	else
		MULTI_SENSOR_ENABLED =
		SENSOR_1_BIN_NAME = $(SENSOR_1_MODEL)
	endif
endif

LINUX_CONFIG_LOCALVERSION = \
	$(shell awk -F "=" '/^CONFIG_LOCALVERSION=/ {print $$2}' $(BR2_LINUX_KERNEL_CUSTOM_CONFIG_FILE))

TARGET_MODULES_PATH = $(TARGET_DIR)/usr/lib/modules/$(KERNEL_VERSION)$(call qstrip,$(LINUX_CONFIG_LOCALVERSION))

# Use the host jct tool by absolute path, not a bare `which jct`: the
# host PATH is not guaranteed to carry it, and a silent miss here drops
# the button config with no error. host-thingino-jct is a build
# dependency (above) so the tool exists when this runs.
INGENIC_SDK_JCT = $(HOST_DIR)/bin/jct

# 3.10 buttons are read through the gpio-userkeys module, whose gpio_config
# lists "code,gpio,active_low" entries. The pins come from the camera dtsi
# fragment (BUTTON_PIN/CHIME_PIN, exported by thingino.mk) - the same gpio-keys
# node the 4.4+ kernel and the U-Boot injection use. Codes match
# thingino-button.conf: reset is KEY_ENTER, chime is KEY_1.
define GENERATE_GPIO_USERKEYS_CONFIG
	gpio_userkeys_config=""; \
	[ -n "$(BUTTON_PIN)" ] && gpio_userkeys_config="28,$(BUTTON_PIN),1"; \
	[ -n "$(CHIME_PIN)" ] && gpio_userkeys_config="$${gpio_userkeys_config:+$$gpio_userkeys_config;}2,$(CHIME_PIN),1"; \
	if [ -n "$$gpio_userkeys_config" ]; then \
		echo "gpio-userkeys gpio_config=\"$$gpio_userkeys_config\"" > $(TARGET_DIR)/etc/modules.d/gpio-userkeys; \
	fi
endef

# $(call INSTALL_SENSOR_BIN, model, bin_name, config_name, iq_override)
# iq_override is either a bare file name found under the SDK's
# sensor-iq/<SOC_FAMILY>/ directory, or a path relative to BR2_EXTERNAL.
define INSTALL_SENSOR_BIN
	if [ "$(1)" != "" ] && [ "$(1)" != "none" ]; then \
		$(if $(filter-out $(SENSOR_2_MODEL),$(1)),ln -sf /usr/share/sensor $(TARGET_DIR)/etc/sensor;) \
		iqdir=$(@D)/sensor-iq/$(SOC_FAMILY); \
		iqfile="$(4)"; \
		if [ -n "$$iqfile" ]; then \
			case "$$iqfile" in \
				*/*) iqfile="$(BR2_EXTERNAL_THINGINO_PATH)/$$iqfile" ;; \
				*)   iqfile="$$iqdir/$$iqfile" ;; \
			esac; \
			if [ ! -f "$$iqfile" ]; then \
				echo "ERROR: sensor IQ file '$(4)' for $(1) not found"; \
				exit 1; \
			fi; \
			$(INSTALL) -D -m 0644 $$iqfile \
				$(TARGET_DIR)/usr/share/sensor/$(3); \
		else \
			if [ -n "$(SENSOR_ISP_FW)" ] && [ -f $$iqdir/$(SENSOR_ISP_FW)/$(2).bin ]; then \
				iqdir=$$iqdir/$(SENSOR_ISP_FW); \
			fi; \
			if [ ! -f $$iqdir/$(2).bin ]; then \
				echo "ERROR: no IQ file $$iqdir/$(2).bin for sensor $(1) ($(SOC_FAMILY)); add one or set BR2_SENSOR_1_IQ_FILE"; \
				exit 1; \
			fi; \
			$(INSTALL) -D -m 0644 $$iqdir/$(2).bin \
				$(TARGET_DIR)/usr/share/sensor/$(3); \
			if [ -f $$iqdir/$(2)-cust.bin ]; then \
				$(INSTALL) -D -m 0644 $$iqdir/$(2)-cust.bin \
					$(TARGET_DIR)/usr/share/sensor/$(patsubst %.bin,$(2)-cust-$(SOC_FAMILY).bin,$(3)); \
			fi; \
		fi; \
		if [ "$(1)" != "$(2)" ]; then \
			ln -sf $(3) $(TARGET_DIR)/usr/share/sensor/$(1)-$(SOC_FAMILY).bin; \
		fi; \
		$(if $(filter-out $(SENSOR_2_MODEL),$(1)),echo $(1) > $(TARGET_DIR)/usr/share/sensor/model;) \
	fi
endef

# $(call INSTALL_SENSOR_NCU_BIN, model, ncu_file)
# Installs /usr/share/sensor/ncu_<model>.bin (read by libimp as /etc/sensor/ncu_<model>.bin,
# the T30 NCU denoise parameters). ncu_file: bare name under the SDK's sensor-iq/<SOC_FAMILY>/,
# a path relative to BR2_EXTERNAL, or an absolute path.
define INSTALL_SENSOR_NCU_BIN
	if [ -n "$(2)" ] && [ "$(1)" != "" ] && [ "$(1)" != "none" ]; then \
		ncufile="$(2)"; \
		case "$$ncufile" in \
			/*) ;; \
			*/*) ncufile="$(BR2_EXTERNAL_THINGINO_PATH)/$$ncufile" ;; \
			*)   ncufile="$(@D)/sensor-iq/$(SOC_FAMILY)/$$ncufile" ;; \
		esac; \
		if [ ! -f "$$ncufile" ]; then \
			echo "ERROR: sensor NCU file '$(2)' for $(1) not found"; \
			exit 1; \
		fi; \
		$(INSTALL) -D -m 0644 $$ncufile $(TARGET_DIR)/usr/share/sensor/ncu_$(1).bin; \
	fi
endef

define GENERATE_MODULE_LOADER
	$(INSTALL) -m 0755 -d $(TARGET_DIR)/etc/modules.d

	if [ "$(BR2_THINGINO_AIP)" = "y" ]; then \
		echo "ingenic-aip" > $(TARGET_DIR)/etc/modules.d/08-aip; \
	fi

	if [ "$(BR2_THINGINO_VIDEO_OUT)" = "y" ]; then \
		echo "vde" > $(TARGET_DIR)/etc/modules.d/21-vde; \
		echo "fb" > $(TARGET_DIR)/etc/modules.d/22-fb; \
		echo "ipu $(IPU_CLK_SRC) $(IPU_CLK)" > $(TARGET_DIR)/etc/modules.d/23-ipu; \
	fi

	if [ "$(BR2_THINGINO_VDEC)" = "y" ]; then \
		echo "vdec" > $(TARGET_DIR)/etc/modules.d/24-vdec; \
	fi

	if [ "$(BR2_THINGINO_HDMI_AUDIO)" = "y" ]; then \
		echo "hdmi_audio" > $(TARGET_DIR)/etc/modules.d/25-hdmi_audio; \
	fi

	if [ "$(BR2_THINGINO_DEV_CAMERA)" = "y" ] && [ "$(SOC_FAMILY)" != "a1" ]; then \
		if [ "$(SOC_FAMILY)" = "t23" ]; then \
			if [ "$(BR2_PACKAGE_OPEN_TX_ISP)" = "y" ]; then \
				echo tx_isp_$(SOC_FAMILY) $(ISP_CLK_SRC) $(ISP_CLK) $(ISP_CLKA_CLK_SRC) $(ISP_CLKA_CLK) $(ISP_DAY_NIGHT_SWITCH_DROP_FRAME_NUM) $(ISP_CH0_PRE_DEQUEUE_TIME) $(ISP_CH0_PRE_DEQUEUE_INTERRUPT_PROCESS) $(ISP_CH0_PRE_DEQUEUE_VALID_LINES) $(ISP_CH1_DEQUEUE_DELAY_TIME) $(ISP_DIRECT_MODE) $(ISP_IVDC_MEM_LINE) $(ISP_IVDC_THRESHOLD_LINE) $(ISP_MEMOPT) $(ISP_PRINT_LEVEL) $(BR2_ISP_PARAMS) > $(TARGET_DIR)/etc/modules.d/20-isp; \
			else \
				echo tx_isp_$(SOC_FAMILY) $(ISP_CLK_SRC) $(ISP_CLK) $(ISP_CLKA_CLK_SRC) $(ISP_CLKA_CLK) $(ISP_DAY_NIGHT_SWITCH_DROP_FRAME_NUM) $(ISP_CH0_PRE_DEQUEUE_TIME) $(ISP_CH0_PRE_DEQUEUE_INTERRUPT_PROCESS) $(ISP_CH0_PRE_DEQUEUE_VALID_LINES) $(ISP_CH1_DEQUEUE_DELAY_TIME) $(ISP_MIPI_SWITCH_GPIO) $(ISP_DIRECT_MODE) $(ISP_IVDC_MEM_LINE) $(ISP_IVDC_THRESHOLD_LINE) $(ISP_CONFIG_HZ) $(ISP_MEMOPT) $(ISP_PRINT_LEVEL) $(BR2_ISP_PARAMS) > $(TARGET_DIR)/etc/modules.d/20-isp; \
			fi; \
		elif [ "$(SOC_FAMILY)" = "t30" ]; then \
			echo tx_isp_$(SOC_FAMILY) $(ISP_CLK) $(ISP_PRINT_LEVEL) $(ISP_ISPW) $(ISP_ISPH) $(ISP_ISPTOP) $(ISP_ISPLEFT) $(ISP_ISPCROP) $(ISP_ISPCROPWH) $(ISP_ISPCROPTL) $(ISP_ISPSCALER) $(ISP_ISPSCALERWH) $(ISP_ISP_M1_BUFS) $(ISP_ISP_M2_BUFS) $(BR2_ISP_PARAMS) > $(TARGET_DIR)/etc/modules.d/20-isp; \
		elif [ "$(SOC_FAMILY)" = "t40" ] && [ "$(BR2_PACKAGE_OPEN_TX_ISP)" = "y" ]; then \
			echo tx_isp_$(SOC_FAMILY) $(ISP_CLK_SRC) $(ISP_CLK) $(ISP_CH0_PRE_DEQUEUE_TIME) $(ISP_MEMOPT) $(ISP_PRINT_LEVEL) $(BR2_ISP_PARAMS) > $(TARGET_DIR)/etc/modules.d/20-isp; \
		elif [ "$(SOC_FAMILY)" = "t41" ]; then \
			echo tx_isp_$(SOC_FAMILY) $(ISP_CLK_SRC) $(ISP_CLK) $(ISP_CLKA_CLK_SRC) $(ISP_CLKA_CLK) $(ISP_CLKS_CLK_SRC) $(ISP_CLKS_CLK) $(ISP_DIRECT_MODE) $(ISP_MEMOPT) $(BR2_ISP_PARAMS) > $(TARGET_DIR)/etc/modules.d/20-isp; \
		else \
			echo tx_isp_$(SOC_FAMILY) $(ISP_CLK) $(ISP_DAY_NIGHT_SWITCH_DROP_FRAME_NUM) $(ISP_CH0_PRE_DEQUEUE_TIME) $(ISP_CH0_PRE_DEQUEUE_INTERRUPT_PROCESS) $(ISP_CH0_PRE_DEQUEUE_VALID_LINES) $(ISP_CH1_DEQUEUE_DELAY_TIME) $(ISP_MEMOPT) $(ISP_PRINT_LEVEL) $(BR2_ISP_PARAMS) > $(TARGET_DIR)/etc/modules.d/20-isp; \
		fi \
	fi

	if [ "$(BR2_THINGINO_DEV_CAMERA)" = "y" ]; then \
		if [ "$(SOC_FAMILY)" = "t31" ] || [ "$(SOC_FAMILY)" = "c100" ] || [ "$(SOC_FAMILY)" = "t40" ] || [ "$(SOC_FAMILY)" = "t41" ]; then \
			echo "avpu $(AVPU_CLK_SRC) $(AVPU_CLK)" > $(TARGET_DIR)/etc/modules.d/10-avpu; \
		fi \
	fi

	if [ "$(BR2_THINGINO_PWM_ENABLE)" = "y" ]; then \
		echo "pwm_core tcu_channels=0,1,3" >> $(TARGET_DIR)/etc/modules.d/15-pwm; \
		echo "pwm_hal" >> $(TARGET_DIR)/etc/modules.d/15-pwm; \
	fi

	if [ "$(SOC_FAMILY)" = "t40" ] || [ "$(SOC_FAMILY)" = "t41" ]; then \
		echo "mpsys-driver" >> $(TARGET_DIR)/etc/modules.d/06-mpsys; \
	fi

	if [ "$(BR2_THINGINO_NNA)" = "y" ] || [ "$(SOC_FAMILY)" = "t40" ] || [ "$(SOC_FAMILY)" = "t41" ]; then \
		echo "soc-nna" >> $(TARGET_DIR)/etc/modules.d/07-nna; \
	fi

	if [ "$(BR2_INGENIC_SDK_JZ_AES)" = "y" ]; then \
		echo "jz-aes" >> $(TARGET_DIR)/etc/modules.d/05-jz-aes; \
	fi

	if [ -n "$(SENSOR_1_MODEL)" ] && [ "$(SENSOR_1_MODEL)" != "none" ]; then \
		if [ -n "$(SENSOR_2_MODEL)" ] && [ "$(SENSOR_2_MODEL)" != "none" ]; then \
			echo "sensor_$(SENSOR_1_MODEL)_$(SOC_FAMILY) $(SENSOR_1_PARAMS)" > $(TARGET_DIR)/etc/modules.d/30-sensor_1; \
		else \
			echo "sensor_$(SENSOR_1_MODEL)_$(SOC_FAMILY) $(SENSOR_1_PARAMS)" > $(TARGET_DIR)/etc/modules.d/30-sensor; \
		fi; \
	fi

	if [ -n "$(SENSOR_2_MODEL)" ] && [ "$(SENSOR_2_MODEL)" != "none" ]; then \
		echo "sensor_$(SENSOR_2_MODEL)_$(SOC_FAMILY) $(SENSOR_2_PARAMS)" > $(TARGET_DIR)/etc/modules.d/30-sensor_2; \
	fi
endef

define INSTALL_AUDIO_SUPPORT
	gpio_speaker=$(BR2_THINGINO_AUDIO_GPIO); \
	if [ -z "$$gpio_speaker" ]; then \
		spk_gpio=-1; \
		spk_level=-1; \
	else \
		spk_gpio=$$gpio_speaker; \
		if [ "$(BR2_THINGINO_AUDIO_GPIO_LOW)" = "y" ]; then \
			spk_level=0; \
		else \
			spk_level=1; \
		fi; \
	fi; \
	echo "audio spk_gpio=$$spk_gpio spk_level=$$spk_level $(BR2_THINGINO_AUDIO_PARAMS)" > $(TARGET_DIR)/etc/modules.d/40-audio

	[ -f $(@D)/config/webrtc_profile.ini ] && $(INSTALL) -D -m 0644 $(@D)/config/webrtc_profile.ini $(TARGET_DIR)/etc/

	$(INSTALL) -D -m 0755 $(INGENIC_SDK_PKGDIR)/files/speaker-ctrl $(TARGET_DIR)/usr/sbin/speaker-ctrl
endef

# T32 on the 3.10.14 vendor tree: the SDK has no T32 sensor or IQ tree (see
# 0013-t32-3.10-build-no-sdk-modules.patch). The IQ bins (<sensor>-PRJ007-*.bin)
# are vendor files and come from the camera's user overlay.
ifeq ($(SOC_FAMILY)-$(KERNEL_VERSION),t32-3.10.14)
INGENIC_SDK_NO_SOC_TREE = y
endif

define INGENIC_SDK_INSTALL_TARGET_CMDS
	krel="$$( $(MAKE) -s --no-print-directory -C $(LINUX_DIR) kernelrelease 2>/dev/null )"; \
	if [ -z "$$krel" ]; then krel="$(LINUX_VERSION_PROBED)"; fi; \
	for root in "$(TARGET_DIR)" "$(BASE_TARGET_DIR)"; do \
		[ -n "$$root" ] || continue; \
		[ -d "$$root" ] || continue; \
		libdir="$$root/lib"; \
		if [ "$(BR2_ROOTFS_MERGED_USR)" = "y" ]; then libdir="$$root/usr/lib"; fi; \
		find "$$libdir/modules" -mindepth 1 -maxdepth 1 -type d ! -name "$$krel" -exec rm -rf {} + 2>/dev/null || true; \
		$(INSTALL) -m 0755 -d "$$libdir/modules/$$krel"; \
		touch "$$libdir/modules/$$krel/modules.builtin.modinfo"; \
	done

	if [ -n "$(SENSOR_1_MODEL)" ] && [ "$(INGENIC_SDK_NO_SOC_TREE)" = "y" ]; then \
		ln -sf /usr/share/sensor $(TARGET_DIR)/etc/sensor; \
		$(INSTALL) -d -m 0755 $(TARGET_DIR)/usr/share/sensor; \
		echo $(SENSOR_1_MODEL) > $(TARGET_DIR)/usr/share/sensor/model; \
	elif [ -n "$(SENSOR_1_MODEL)" ]; then \
		$(call INSTALL_SENSOR_BIN,$(SENSOR_1_MODEL),$(SENSOR_1_BIN_NAME),$(SENSOR_1_CONFIG_NAME),$(SENSOR_1_IQ_OVERRIDE)); \
		$(call INSTALL_SENSOR_NCU_BIN,$(SENSOR_1_MODEL),$(SENSOR_1_NCU_FILE)); \
		$(call INSTALL_SENSOR_BIN,$(SENSOR_2_MODEL),$(SENSOR_2_BIN_NAME),$(SENSOR_2_CONFIG_NAME),$(SENSOR_2_IQ_OVERRIDE)); \
	fi

	$(GENERATE_MODULE_LOADER)
	$(if $(BR2_THINGINO_AUDIO),$(INSTALL_AUDIO_SUPPORT))
endef

ifeq ($(KERNEL_VERSION),3.10.14)
INGENIC_SDK_ROOTFS_PRE_CMD_HOOKS += GENERATE_GPIO_USERKEYS_CONFIG
endif

$(eval $(kernel-module))

# open-tx-isp installs the same canonical tx-isp-<soc>.ko path. Drop the SDK's
# proprietary module after the kernel-module install so the two packages
# cannot race for that file when the final target is assembled; the open
# driver must be the one that ships.
ifeq ($(BR2_PACKAGE_OPEN_TX_ISP),y)
define INGENIC_SDK_DROP_PROPRIETARY_TX_ISP
	rm -f $(TARGET_DIR)/usr/lib/modules/*/ingenic/tx-isp-*.ko
endef
INGENIC_SDK_POST_INSTALL_TARGET_HOOKS += INGENIC_SDK_DROP_PROPRIETARY_TX_ISP
endif

$(eval $(generic-package))
