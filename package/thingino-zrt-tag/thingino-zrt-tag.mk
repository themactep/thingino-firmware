zrt_path = $(if $(filter /%,$(1)),$(1),$(BR2_EXTERNAL)/$(1))

ifeq ($(BR2_PACKAGE_THINGINO_ZRT_TAG),y)
define THINGINO_ZRT_TAG_GENERATE
	$(BR2_EXTERNAL_THINGINO_PATH)/scripts/zrt/make_zrt_tag.sh \
		$(call zrt_path,$(call qstrip,$(BR2_PACKAGE_THINGINO_ZRT_TAG_GENERATOR))) \
		$(call zrt_path,$(call qstrip,$(BR2_PACKAGE_THINGINO_ZRT_TAG_BASE))) \
		$(BINARIES_DIR)/zrt-tag.bin
endef
TARGET_FINALIZE_HOOKS += THINGINO_ZRT_TAG_GENERATE
endif
