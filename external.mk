ifneq ($(BR2_SOC_INGENIC_DUMMY),y)
# Include makefiles from packages. The *-override.mk fragments are pulled in
# through BR2_PACKAGE_OVERRIDE_FILE (thingino-overrides.mk); excluding them
# here keeps them from being applied twice.
include $(filter-out %-override.mk,$(sort $(wildcard $(BR2_EXTERNAL)/package/*/*.mk)))

# One override has to run again here: mosquitto-override.mk appends to
# MOSQUITTO_CONF_OPTS, and mosquitto.mk assigns that variable with a plain '='
# after the early include through BR2_PACKAGE_OVERRIDE_FILE, which discards the
# append. This file is the only one written for that ordering (plain +=, no
# 'override'), and re-applying it is safe: the flags are duplicated (CMake
# honours the last value), the dependency list is deduplicated by the infra,
# and its hook/define overrides are idempotent.
include $(BR2_EXTERNAL)/package/thingino-mosquitto-212/mosquitto-override.mk

# The pinned buildroot lacks BUSYBOX_KCONFIG_DEPENDENCIES += toolchain, so
# busybox's kconfig step can race the toolchain under -j. GNU make merges
# prerequisites across rules, so this adds the same order-only dependency
# without patching the submodule.
$(BUSYBOX_DIR)/.stamp_dotconfig: | toolchain
endif
