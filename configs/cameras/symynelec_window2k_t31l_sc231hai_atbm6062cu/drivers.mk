# Keep the standard Thingino overrides when adding these camera-only hooks.
include $(patsubst "%",%,$(BR2_EXTERNAL_THINGINO_PATH))/package/thingino-overrides.mk

SYMYNELEC_VENDOR = $(THINGINO_OVERRIDE_DIR)/configs/cameras/symynelec_window2k_t31l_sc231hai_atbm6062cu/vendor

# The pinned SDK lacks the T31 driver. Keep the normal sensor loader and IQ
# installation, and skip only the SDK sensor compilation for this profile.
define SYMYNELEC_USE_FACTORY_SENSOR
	test -s $(SYMYNELEC_VENDOR)/sensor_sc231hai_t31.ko || { echo "Run the camera profile prepare.sh with your stock dump first"; exit 1; }
	$(SED) '/^override SENSOR_1_MODEL :=/d' $(@D)/3.10.14/sensor-src/Kbuild
	$(SED) '1i override SENSOR_1_MODEL :=' $(@D)/3.10.14/sensor-src/Kbuild
endef
INGENIC_SDK_PRE_BUILD_HOOKS += SYMYNELEC_USE_FACTORY_SENSOR

define SYMYNELEC_INSTALL_SENSOR
	$(INSTALL) -D -m 0644 $(SYMYNELEC_VENDOR)/sensor_sc231hai_t31.ko $(TARGET_DIR)/usr/lib/modules/$(LINUX_VERSION_PROBED)/ingenic/sensor_sc231hai_t31.ko
	$(INSTALL) -D -m 0644 $(SYMYNELEC_VENDOR)/sc231hai-cust-t31.bin $(TARGET_DIR)/usr/share/sensor/sc231hai-cust-t31.bin
endef
INGENIC_SDK_POST_INSTALL_TARGET_HOOKS += SYMYNELEC_INSTALL_SENSOR

# The stock T31 module matches the kernel ABI. Keep Thingino's module name,
# USB kernel configuration and normal S36wireless startup sequence.
define SYMYNELEC_USE_FACTORY_WIFI
	$(INSTALL) -m 0644 $(SYMYNELEC_VENDOR)/ATBM6062C_wifi_usb.ko $(@D)/atbm6062cu.ko
endef
WIFI_ATBM6062CU_PRE_INSTALL_TARGET_HOOKS += SYMYNELEC_USE_FACTORY_WIFI
