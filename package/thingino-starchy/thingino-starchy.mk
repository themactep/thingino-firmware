THINGINO_STARCHY_VERSION = 3a27a03847a6275b2845b7f9f651d2220ff8d880
THINGINO_STARCHY_SITE = $(call github,thingino,starchy,$(THINGINO_STARCHY_VERSION))

THINGINO_STARCHY_LICENSE = Apache-2.0, BSD-2-Clause (CMUdict)
THINGINO_STARCHY_LICENSE_FILES = LICENSE NOTICE

# The SIMD kernels need the MXU support in thingino's GCC 16; anything else
# gets the portable C.
THINGINO_STARCHY_TARGET = host
ifeq ($(BR2_mipsel)$(BR2_TOOLCHAIN_GCC_AT_LEAST_16),yy)
ifneq ($(filter t10 t20 t30 t31 t32 t33,$(SOC_FAMILY)),)
THINGINO_STARCHY_TARGET = t31
else ifneq ($(filter t21 t23,$(SOC_FAMILY)),)
THINGINO_STARCHY_TARGET = mips
else ifneq ($(filter t40 t41 a1,$(SOC_FAMILY)),)
THINGINO_STARCHY_TARGET = xburst2
endif
endif

ifeq ($(BR2_PACKAGE_THINGINO_STARCHY_KANTI),y)
THINGINO_STARCHY_LICENSE_FILES += engine/kanti/NOTICE engine/kanti/CMUDICT-LICENSE
THINGINO_STARCHY_CMUDICT = engine/kanti/CMUDICT-LICENSE
else
THINGINO_STARCHY_LICENSE_FILES += data/LICENSE.cmudict data/LICENSE.homograph-data
THINGINO_STARCHY_CMUDICT = data/LICENSE.cmudict
define THINGINO_STARCHY_INSTALL_VOICE
	$(INSTALL) -m 0644 -t $(TARGET_DIR)/usr/share/starchy \
		$(@D)/data/starchy.tvq $(@D)/data/phonemizer.bin \
		$(@D)/data/LICENSE.homograph-data
endef
endif

define THINGINO_STARCHY_BUILD_CMDS
	cd $(@D) && $(TARGET_MAKE_ENV) CC="$(TARGET_CC)" TC="$(HOST_DIR)/bin" \
		KANTI=$(BR2_PACKAGE_THINGINO_STARCHY_KANTI) \
		starchy/build.sh $(THINGINO_STARCHY_TARGET) $(@D)/starchy.bin
endef

# The CMUdict license has to accompany its data, which is in both voices.
define THINGINO_STARCHY_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(@D)/starchy.bin $(TARGET_DIR)/usr/bin/starchy
	rm -rf $(TARGET_DIR)/usr/share/starchy
	$(INSTALL) -D -m 0644 $(@D)/$(THINGINO_STARCHY_CMUDICT) \
		$(TARGET_DIR)/usr/share/starchy/LICENSE.cmudict
	$(THINGINO_STARCHY_INSTALL_VOICE)
endef

$(eval $(generic-package))
