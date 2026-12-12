################################################################################
#
# thingino-libwebsockets - virtual package that selects the custom libwebsockets build
#
################################################################################

# The libwebsockets dependency fix lives here rather than in an *-override.mk
# fragment: buildroot's libwebsockets.mk assigns LIBWEBSOCKETS_DEPENDENCIES
# with a plain '=' and appends the TLS backend conditionally afterwards, so the
# variable can only be post-processed once that file has been read. A fragment
# included through BR2_PACKAGE_OVERRIDE_FILE runs before it, and using the
# override directive there would instead discard buildroot's own conditional
# dependencies (openssl, wolfssl, host-pkgconf).
#
# Depend on the real zlib provider instead of the virtual package, and keep
# mbedTLS as the TLS backend.
LIBWEBSOCKETS_DEPENDENCIES := $(filter-out zlib,$(LIBWEBSOCKETS_DEPENDENCIES)) libzlib mbedtls

THINGINO_LIBWEBSOCKETS_DEPENDENCIES = libwebsockets

$(eval $(virtual-package))
