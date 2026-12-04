################################################################################
#
# scriba - flash chip programmer CLI for CH341A and EZP programmers (host tool)
#
################################################################################

SCRIBA_VERSION = 1.1.0
SCRIBA_LICENSE = GPL-2.0
SCRIBA_LICENSE_FILES = LICENSE

# Upstream publishes prebuilt binaries, so unpack the artifact matching the
# architecture this build runs on instead of compiling from source.
SCRIBA_SOURCE = scriba-$(SCRIBA_VERSION)-linux-$(HOSTARCH).tar.gz
SCRIBA_SITE = https://github.com/themactep/scriba/releases/download/v$(SCRIBA_VERSION)

define HOST_SCRIBA_INSTALL_CMDS
	$(INSTALL) -D -m 0755 $(@D)/scriba $(HOST_DIR)/bin/scriba
endef

$(eval $(host-generic-package))
