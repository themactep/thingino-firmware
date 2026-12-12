################################################################################
#
# thingino-ustream-ssl
#
################################################################################

THINGINO_USTREAM_SSL_VERSION = 9dc8f4ebf3d736dbcb50d474b73f11de696e32fa
THINGINO_USTREAM_SSL_SITE = https://git.openwrt.org/project/ustream-ssl.git
THINGINO_USTREAM_SSL_SITE_METHOD = git
THINGINO_USTREAM_SSL_SITE_BRANCH = master
THINGINO_USTREAM_SSL_LICENSE = ISC
THINGINO_USTREAM_SSL_LICENSE_FILES = ustream-ssl.h
THINGINO_USTREAM_SSL_INSTALL_STAGING = YES
THINGINO_USTREAM_SSL_DEPENDENCIES = thingino-libubox

ifeq ($(BR2_PACKAGE_MBEDTLS),y)
THINGINO_USTREAM_SSL_DEPENDENCIES += mbedtls
THINGINO_USTREAM_SSL_CONF_OPTS += -DMBEDTLS=ON
else
THINGINO_USTREAM_SSL_DEPENDENCIES += openssl
endif

$(eval $(cmake-package))
