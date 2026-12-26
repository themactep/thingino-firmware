THINGINO_RAPTOR_HAL_VERSION = d066b9c10a41db8a0dfbfb056af06b87d5ede467
THINGINO_RAPTOR_HAL_SITE = https://github.com/gtxaspec/raptor-hal
THINGINO_RAPTOR_HAL_SITE_METHOD = git
THINGINO_RAPTOR_HAL_GIT_SUBMODULES = YES
THINGINO_RAPTOR_HAL_INSTALL_STAGING = YES
THINGINO_RAPTOR_HAL_INSTALL_TARGET = NO

# One block per vendor, matching the backend symbols in Config.in. A vendor
# whose backend links no library adds no block here, which also leaves
# INGENIC_HEADERS below inert rather than needing a guard of its own.
ifeq ($(BR2_SOC_VENDOR_INGENIC),y)
THINGINO_RAPTOR_HAL_DEPENDENCIES = ingenic-lib
endif
ifeq ($(BR2_SOC_VENDOR_NOVATEK),y)
THINGINO_RAPTOR_HAL_DEPENDENCIES = novatek-lib
THINGINO_RAPTOR_HAL_MAKE_OPTS += HDAL_INCLUDE=$(STAGING_DIR)/usr/include/hdal
endif

THINGINO_RAPTOR_HAL_PLATFORM = $(shell echo $(SOC_FAMILY) | tr a-z A-Z)

ifeq ($(BR2_PACKAGE_OPENIMP_USE_V4L2),y)
THINGINO_RAPTOR_HAL_MAKE_OPTS += V4L2_OPENIMP=1
endif

define THINGINO_RAPTOR_HAL_BUILD_CMDS
	$(MAKE) -C $(@D) \
		PLATFORM=$(THINGINO_RAPTOR_HAL_PLATFORM) \
		CROSS_COMPILE=$(TARGET_CROSS) \
		INGENIC_HEADERS=$(@D)/ingenic-headers \
		$(THINGINO_RAPTOR_HAL_MAKE_OPTS) \
		$(if $(BR2_PACKAGE_THINGINO_RAPTOR_IVS_OJZDL),OJZDL=1,\
			$(if $(BR2_PACKAGE_THINGINO_RAPTOR_IVS_DETECT),\
				CXX=$(TARGET_CROSS)g++ \
				JZDL_INCLUDE=$(@D)/ingenic-headers/Txx/jzdl,)) \
		$(if $(BR2_PACKAGE_THINGINO_RAPTOR_IVS_PERSONDET),PERSONDET=1,) \
		$(if $(BR2_PACKAGE_THINGINO_RAPTOR_DEBUG),DEBUG=1,)
endef

define THINGINO_RAPTOR_HAL_INSTALL_STAGING_CMDS
	$(INSTALL) -D -m 0644 $(@D)/libraptor_hal_video.a \
		$(STAGING_DIR)/usr/lib/libraptor_hal_video.a
	$(INSTALL) -D -m 0644 $(@D)/libraptor_hal_audio.a \
		$(STAGING_DIR)/usr/lib/libraptor_hal_audio.a
	$(INSTALL) -D -m 0644 $(@D)/include/raptor_hal.h \
		$(STAGING_DIR)/usr/include/raptor_hal.h
endef

$(eval $(generic-package))
