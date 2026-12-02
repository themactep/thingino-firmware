zrt_path = $(if $(filter /%,$(1)),$(1),$(BR2_EXTERNAL)/$(1))

ifeq ($(BR2_PACKAGE_THINGINO_ZRT_SPL),y)
define THINGINO_ZRT_SPL_INSTALL
	install -D -m 0644 $(call zrt_path,$(call qstrip,$(BR2_PACKAGE_THINGINO_ZRT_SPL_FILE))) $(BINARIES_DIR)/zrt-spl.bin
	@sz=$$(stat -c%s $(BINARIES_DIR)/zrt-spl.bin); \
		[ "$$sz" = "262144" ] || { echo "zrt-spl: expected 262144 bytes, got $$sz" >&2; exit 1; }
endef
TARGET_FINALIZE_HOOKS += THINGINO_ZRT_SPL_INSTALL
endif
