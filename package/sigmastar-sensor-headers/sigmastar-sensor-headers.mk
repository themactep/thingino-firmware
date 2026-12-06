################################################################################
#
# sigmastar-sensor-headers
#
# The six Infinity6C sensor-framework headers sigmastar-sdk's sensor-src builds
# against. These are OUR clean-room declarations of the kernel sensor-driver
# interface: the ms_cus_sensor handle, the i2c/spi call tables, the CUS_* enums
# and the SENSOR_DRV_ENTRY_IMPL_* registration macros. Reconstructed from the
# 1230 drop's mi.ko ABI -- validated offset-for-offset against the binary -- and
# from our own drivers' usage, they are a byte-identical drop-in: every driver
# in sensor-src compiles to identical code against them. No SigmaStar SDK header
# text is carried.
#
# These previously came from openipc/sensors (headers marked confidential by
# SigmaStar, with no redistribution licence); the clean-room set replaces that
# fetch, so the sensor-driver build needs no vendor-confidential header text.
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
