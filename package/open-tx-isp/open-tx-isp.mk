################################################################################
#
# open-tx-isp
#
################################################################################

OPEN_TX_ISP_SITE_METHOD = git
OPEN_TX_ISP_SITE = https://github.com/Lu-Fi/open-tx-isp
# Release candidate v2026.11.07-rc3.1 for the vendor kernels. The 7.x support
# is on the next branch only.
ifeq ($(KERNEL_VERSION_7),y)
OPEN_TX_ISP_VERSION = 18601ae44c0a06dbc2e04005d2d1ad3bdcd41ba2
else
OPEN_TX_ISP_VERSION = v2026.11.07-rc3.1
endif

# Upstream identifies the project as GPLv3 but does not currently ship a
# top-level license file for legal-info to collect.
OPEN_TX_ISP_LICENSE = GPL-3.0

OPEN_TX_ISP_DEPENDENCIES = ingenic-sdk linux

# Build as out-of-tree kernel module
OPEN_TX_ISP_MODULE_SUBDIRS = driver/$(SOC_FAMILY)

OPEN_TX_ISP_MODULE_MAKE_OPTS = \
	KDIR=$(LINUX_DIR) \
	INSTALL_MOD_PATH=$(TARGET_DIR) \
	INSTALL_MOD_DIR=ingenic \
	DIR=.

ifeq ($(KERNEL_VERSION_7)-$(SOC_FAMILY),y-t20)
# Mainline 7.x on the T20: the driver takes its sensor from the mainline V4L2
# driver bound in the device tree (t20-7.x/0001), so no sensor module is
# built here; the kernel gets that driver and the device tree that describes
# the sensor. The driver compiles the SDK's 3.10 T20 sources: they are copied
# from the ingenic-sdk build and adapted to 7.x (t20-7.x/sdk/).
define OPEN_TX_ISP_APPLY_T20_7X_PATCHES
	$(APPLY_PATCHES) $(@D) $(OPEN_TX_ISP_PKGDIR)/t20-7.x 0*.patch
endef
OPEN_TX_ISP_POST_PATCH_HOOKS += OPEN_TX_ISP_APPLY_T20_7X_PATCHES
OPEN_TX_ISP_T20_SDK_DIR = $(firstword $(wildcard $(BUILD_DIR)/ingenic-sdk-*))
define OPEN_TX_ISP_T20_7X_SDK_TREE
	rm -rf $(@D)/external/ingenic-sdk
	mkdir -p $(@D)/external/ingenic-sdk/3.10.14/isp
	cp -a $(OPEN_TX_ISP_T20_SDK_DIR)/include $(@D)/external/ingenic-sdk/
	cp -a $(OPEN_TX_ISP_T20_SDK_DIR)/3.10.14/isp/t20 \
		$(@D)/external/ingenic-sdk/3.10.14/isp/
	$(APPLY_PATCHES) $(@D) $(OPEN_TX_ISP_PKGDIR)/t20-7.x/sdk 0*.patch
endef
OPEN_TX_ISP_PRE_BUILD_HOOKS += OPEN_TX_ISP_T20_7X_SDK_TREE
# the sensor is built into the kernel: no sensor module to load
define OPEN_TX_ISP_T20_7X_NO_SENSOR_MODULE
	rm -f $(TARGET_DIR)/etc/modules.d/30-sensor
endef
TARGET_FINALIZE_HOOKS += OPEN_TX_ISP_T20_7X_NO_SENSOR_MODULE
OPEN_TX_ISP_SENSOR_1_CONFIG = CONFIG_VIDEO_$(call UPPERCASE,$(SENSOR_1_MODEL))
define OPEN_TX_ISP_LINUX_CONFIG_FIXUPS
	$(call KCONFIG_ENABLE_OPT,CONFIG_VIDEO_CAMERA_SENSOR)
	$(call KCONFIG_ENABLE_OPT,$(OPEN_TX_ISP_SENSOR_1_CONFIG))
	$(call KCONFIG_SET_OPT,CONFIG_BUILTIN_DTB_NAME,"ingenic/thingino-t20-$(SENSOR_1_MODEL)")
endef
else ifeq ($(KERNEL_VERSION_7),y)
# Mainline 7.x: the SDK's 7.x sensor modules are built for its firmware
# adapter, so the sensor is built here, against this driver, from the SDK's
# vendor source (the driver's own sensor-src copies carry workarounds for
# other kernel ports). The two i2c callbacks get their 7.x signatures, the
# driver registers with its i2c address (the streamer reads it from the ISP's
# sensor registry before the sensor is bound) and the SDK's header name is
# aliased to the driver's.
OPEN_TX_ISP_MODULE_SUBDIRS += sensor-src/$(SOC_FAMILY)
OPEN_TX_ISP_SENSOR_MODELS = $(filter-out none,$(SENSOR_1_MODEL) $(SENSOR_2_MODEL))
OPEN_TX_ISP_SENSOR_SRC = $(INGENIC_SDK_DIR)/3.10.14/sensor-src/$(SOC_FAMILY)
define OPEN_TX_ISP_SDK_SENSORS
	$(SED) '/^sensor_.*-objs/d; /^obj-m += sensor_/d' $(@D)/sensor-src/$(SOC_FAMILY)/Kbuild
	rm -f $(@D)/sensor-src/$(SOC_FAMILY)/*.c
	ln -sf tx_isp_common.h $(@D)/driver/$(SOC_FAMILY)/include/tx-isp-common.h
	for m in $(OPEN_TX_ISP_SENSOR_MODELS); do \
		sed -e 's/^static int sensor_probe(struct i2c_client \*client, const struct i2c_device_id \*id)/static int sensor_probe(struct i2c_client *client)/' \
		    -e 's/^static int sensor_remove(struct i2c_client \*client)/static void sensor_remove(struct i2c_client *client)/' \
		    -e '/^static void sensor_remove/,/^}/{/^\treturn 0;$$/d}' \
		    -e 's/private_i2c_add_driver(&sensor_driver)/private_i2c_add_driver_addr(\&sensor_driver, SENSOR_I2C_ADDRESS)/' \
			$(OPEN_TX_ISP_SENSOR_SRC)/$$m.c > $(@D)/sensor-src/$(SOC_FAMILY)/$$m.c || exit 1; \
		grep -q '^static int sensor_probe(struct i2c_client \*client)' $(@D)/sensor-src/$(SOC_FAMILY)/$$m.c || \
			{ echo "open-tx-isp: $$m.c: sensor_probe not converted"; exit 1; }; \
		printf 'sensor_%s_$(SOC_FAMILY)-objs := %s.o\nobj-m += sensor_%s_$(SOC_FAMILY).o\n' $$m $$m $$m \
			>> $(@D)/sensor-src/$(SOC_FAMILY)/Kbuild; \
	done
endef
OPEN_TX_ISP_PRE_BUILD_HOOKS += OPEN_TX_ISP_SDK_SENSORS
else
# Add XBurst platform include paths for soc headers
OPEN_TX_ISP_MODULE_MAKE_OPTS += \
	EXTRA_CFLAGS="-I$(LINUX_DIR)/arch/mips/xburst/soc-$(SOC_FAMILY)/include \
	-I$(LINUX_DIR)/arch/mips/xburst/core/include \
	-I$(LINUX_DIR)/arch/mips/xburst/common/include"
endif

ifeq ($(BR2_PACKAGE_OPENIMP_USE_V4L2),y)
ifeq ($(SOC_FAMILY),t31)
OPEN_TX_ISP_MODULE_MAKE_OPTS += CONFIG_TX_ISP_T31_V4L2=y
else ifeq ($(SOC_FAMILY),t40)
OPEN_TX_ISP_MODULE_MAKE_OPTS += CONFIG_TX_ISP_T40_V4L2=y
else ifeq ($(SOC_FAMILY),t41)
OPEN_TX_ISP_MODULE_MAKE_OPTS += CONFIG_TX_ISP_T41_V4L2=y
endif

ifeq ($(KERNEL_VERSION_3),y)
define OPEN_TX_ISP_LINUX_CONFIG_FIXUPS
	$(call KCONFIG_ENABLE_OPT,CONFIG_MEDIA_SUPPORT)
	$(call KCONFIG_ENABLE_OPT,CONFIG_MEDIA_CAMERA_SUPPORT)
	$(call KCONFIG_ENABLE_OPT,CONFIG_VIDEO_DEV)
	$(call KCONFIG_ENABLE_OPT,CONFIG_VIDEO_V4L2)
	$(call KCONFIG_ENABLE_OPT,CONFIG_STAGING)
	$(call KCONFIG_ENABLE_OPT,CONFIG_ANDROID)
	$(call KCONFIG_ENABLE_OPT,CONFIG_ION)
endef
else
define OPEN_TX_ISP_LINUX_CONFIG_FIXUPS
	$(call KCONFIG_ENABLE_OPT,CONFIG_MEDIA_SUPPORT)
	$(call KCONFIG_ENABLE_OPT,CONFIG_MEDIA_CAMERA_SUPPORT)
	$(call KCONFIG_ENABLE_OPT,CONFIG_VIDEO_DEV)
	$(call KCONFIG_ENABLE_OPT,CONFIG_VIDEO_V4L2)
	$(call KCONFIG_ENABLE_OPT,CONFIG_VIDEOBUF2_CORE)
	$(call KCONFIG_ENABLE_OPT,CONFIG_VIDEOBUF2_V4L2)
	$(call KCONFIG_ENABLE_OPT,CONFIG_VIDEOBUF2_MEMOPS)
	$(call KCONFIG_ENABLE_OPT,CONFIG_VIDEOBUF2_DMA_CONTIG)
	$(call KCONFIG_ENABLE_OPT,CONFIG_DMA_SHARED_BUFFER)
endef
endif
endif

# The T10/T20 drivers include the ingenic-sdk headers through
# external/ingenic-sdk/{include,3.10.14/isp/<soc>,3.10.14/sensor-src/include}
# (a git submodule that the buildroot download does not fetch). Point those
# paths at the ingenic-sdk package build. The T10 driver compiles the T20 SDK
# sources against its own headers, so it needs both isp/t10 and isp/t20.
# Both SDK layouts are handled: per-kernel 3.10.14/ trees and the merged
# common/ tree. Other families are self-contained.
ifneq ($(filter t10 t20,$(SOC_FAMILY)),)
ifneq ($(KERNEL_VERSION_7)-$(SOC_FAMILY),y-t20)
OPEN_TX_ISP_SDK_DIR = $(firstword $(wildcard $(BUILD_DIR)/ingenic-sdk-*))
define OPEN_TX_ISP_SDK_COMPAT_TREE
	mkdir -p $(@D)/external/ingenic-sdk/3.10.14/isp \
		$(@D)/external/ingenic-sdk/3.10.14/sensor-src
	ln -sfn $(OPEN_TX_ISP_SDK_DIR)/include \
		$(@D)/external/ingenic-sdk/include
	if [ -d $(OPEN_TX_ISP_SDK_DIR)/3.10.14/isp ]; then \
		isp=$(OPEN_TX_ISP_SDK_DIR)/3.10.14/isp; \
		sinc=$(OPEN_TX_ISP_SDK_DIR)/3.10.14/sensor-src/include; \
	else \
		isp=$(OPEN_TX_ISP_SDK_DIR)/common/isp; \
		sinc=$(OPEN_TX_ISP_SDK_DIR)/common/sensor/include; \
	fi; \
	ln -sfn $$isp/$(SOC_FAMILY) \
		$(@D)/external/ingenic-sdk/3.10.14/isp/$(SOC_FAMILY) && \
	ln -sfn $$isp/t20 $(@D)/external/ingenic-sdk/3.10.14/isp/t20 && \
	ln -sfn $$sinc $(@D)/external/ingenic-sdk/3.10.14/sensor-src/include
endef
OPEN_TX_ISP_PRE_BUILD_HOOKS += OPEN_TX_ISP_SDK_COMPAT_TREE
endif
endif

$(eval $(kernel-module))
$(eval $(generic-package))
