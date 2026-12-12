################################################################################
#
# sigmastar-sensor-headers
#
# The six Infinity6C sensor-framework headers sigmastar-sdk's sensor-src builds
# against: the ms_cus_sensor handle, the I2C and SPI types and call tables, the
# enumerations and constants the drivers use, the module's registration
# functions and the SENSOR_DRV_ENTRY_IMPL_* registration macros.
#
# Written from a specification of facts only: the handle layout and offsets
# measured on the 1230 drop's mi.ko, the values and names the drivers in
# sensor-src use, and the registration sequence. Every layout is checked at
# compile time (_Static_assert). Names a driver does not use are this
# package's own; the macros and messages are its own code.
#
################################################################################

SIGMASTAR_SENSOR_HEADERS_VERSION = 1.0
SIGMASTAR_SENSOR_HEADERS_SITE = $(SIGMASTAR_SENSOR_HEADERS_PKGDIR)/files
SIGMASTAR_SENSOR_HEADERS_SITE_METHOD = local
SIGMASTAR_SENSOR_HEADERS_LICENSE = MIT
SIGMASTAR_SENSOR_HEADERS_LICENSE_FILES = LICENSE

SIGMASTAR_SENSOR_HEADERS_INSTALL_STAGING = YES
SIGMASTAR_SENSOR_HEADERS_INSTALL_TARGET = NO

# Staged where sigmastar-sdk's pre-configure hook copies them from; nothing is
# compiled here.
define SIGMASTAR_SENSOR_HEADERS_INSTALL_STAGING_CMDS
	$(INSTALL) -d -m 0755 $(STAGING_DIR)/usr/share/sigmastar-sensor-headers/infinity6c
	$(INSTALL) -m 0644 -t $(STAGING_DIR)/usr/share/sigmastar-sensor-headers/infinity6c \
		$(@D)/infinity6c/*.h
endef

$(eval $(generic-package))
