################################################################################
#
# open-tx-isp
#
################################################################################

OPEN_TX_ISP_SITE_METHOD = git
OPEN_TX_ISP_SITE = https://github.com/Lu-Fi/open-tx-isp
# Lu-Fi open-stack fork: aperto follows the newest Lu-Fi state, so this is the
# HEAD of Lu-Fi/open-tx-isp next (2026-12-07, T41 driver de-lift after the
# T41 OIMP Plus AWB modes), not a release tag.
#
# Building from a local checkout instead of the pinned commit: put
#   OPEN_TX_ISP_OVERRIDE_SRCDIR = /path/to/open-tx-isp
# into local.mk (repo root, or common/camera/device local.mk under
# THINGINO_USER_DIR) and
# run `make rebuild-open-tx-isp`. Buildroot then rsyncs that tree, skips the
# download/hash check, and the .hash entry below is not used. With a git
# checkout set OTX_BUILD_ID yourself if the module should print its describe.
OPEN_TX_ISP_VERSION = 5a995b1a4dda25ed28cd0f19d96d5f1099ffd56a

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

# The download has no .git, so the driver's build id (printed when the
# module probes, otherwise "unknown") is taken from the package version.
OPEN_TX_ISP_MODULE_MAKE_OPTS += OTX_BUILD_ID=$(OPEN_TX_ISP_VERSION)

# Add XBurst platform include paths for soc headers
OPEN_TX_ISP_MODULE_MAKE_OPTS += \
	EXTRA_CFLAGS="-I$(LINUX_DIR)/arch/mips/xburst/soc-$(SOC_FAMILY)/include \
	-I$(LINUX_DIR)/arch/mips/xburst/core/include \
	-I$(LINUX_DIR)/arch/mips/xburst/common/include"

# The T20/T10 drivers were written against the pre-refactor ingenic-sdk
# layout: they include external/ingenic-sdk/{include,3.10.14/isp/<soc>,
# 3.10.14/sensor-src/include}. Thingino's SDK override merged those trees under
# common/, so recreate the old paths as symlinks. The T10 driver is a thin
# wrapper over the T20 SDK sources (driver/t20/sdk) but compiles them against
# its own headers, so it needs both isp/t10 and isp/t20. Other families are
# self-contained and do not reference external/.
ifneq ($(filter t10 t20,$(SOC_FAMILY)),)
OPEN_TX_ISP_SDK_DIR = $(firstword $(wildcard $(BUILD_DIR)/ingenic-sdk-*))
define OPEN_TX_ISP_SDK_COMPAT_TREE
	mkdir -p $(@D)/external/ingenic-sdk/3.10.14/isp \
		$(@D)/external/ingenic-sdk/3.10.14/sensor-src
	ln -sfn $(OPEN_TX_ISP_SDK_DIR)/include \
		$(@D)/external/ingenic-sdk/include
	ln -sfn $(OPEN_TX_ISP_SDK_DIR)/common/isp/$(SOC_FAMILY) \
		$(@D)/external/ingenic-sdk/3.10.14/isp/$(SOC_FAMILY)
	ln -sfn $(OPEN_TX_ISP_SDK_DIR)/common/isp/t20 \
		$(@D)/external/ingenic-sdk/3.10.14/isp/t20
	ln -sfn $(OPEN_TX_ISP_SDK_DIR)/common/sensor/include \
		$(@D)/external/ingenic-sdk/3.10.14/sensor-src/include
endef
OPEN_TX_ISP_PRE_BUILD_HOOKS += OPEN_TX_ISP_SDK_COMPAT_TREE
endif

$(eval $(kernel-module))
$(eval $(generic-package))
