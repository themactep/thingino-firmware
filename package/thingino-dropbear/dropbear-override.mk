################################################################################
#
# dropbear override for Thingino
#
################################################################################

# Buildroot pins Dropbear 2026.94. Bump to the release that fixes the
# ECDSA signing timing leak (CVE-2026-146431) and the other 2026.95
# server-side fixes. Thingino builds with the bundled libtomcrypt
# (BR2_PACKAGE_DROPBEAR_SMALL), so no external libtomcrypt update is needed.

ifeq ($(BR2_PACKAGE_DROPBEAR),y)

override DROPBEAR_VERSION = 2026.95

# Use the Thingino-maintained hash file, since the version moved away from
# the one Buildroot ships a hash for.
override DROPBEAR_HASH_FILES = \
	$(BR2_EXTERNAL_THINGINO_PATH)/package/all-patches/dropbear/2026.95/dropbear.hash

endif
