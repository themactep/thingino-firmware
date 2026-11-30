# ZRT boot-chain image assembly. Included from the top-level Makefile when
# BR2_THINGINO_BOOT_ZRT=y; runs after Makefile.utils, so it defines the
# firmware image instead of the U-Boot SFC pack.
ZRT_IMAGES     := $(OUTPUT_DIR)/images
# Bundled inputs use paths relative to the external tree; resolve them.
zrt_path = $(if $(filter /%,$(1)),$(1),$(BR2_EXTERNAL)/$(1))
ZRT_BASE_IMAGE = $(call zrt_path,$(shell sed -n 's/^BR2_PACKAGE_THINGINO_ZRT_BASE_IMAGE="\(.*\)"/\1/p' $(OUTPUT_DIR)/.config))
ZRT_LZMA_TOOL  = $(call zrt_path,$(shell sed -n 's/^BR2_PACKAGE_THINGINO_ZRT_LZMA_TOOL="\(.*\)"/\1/p' $(OUTPUT_DIR)/.config))
ZRT_LZMA_LEVEL = $(shell sed -n 's/^BR2_PACKAGE_THINGINO_ZRT_LZMA_LEVEL=\(.*\)/\1/p' $(OUTPUT_DIR)/.config)
ZRT_TAG_GENERATOR = $(call zrt_path,$(shell sed -n 's/^BR2_PACKAGE_THINGINO_ZRT_TAG_GENERATOR="\(.*\)"/\1/p' $(OUTPUT_DIR)/.config))
ZRT_TAG_BASE = $(call zrt_path,$(shell sed -n 's/^BR2_PACKAGE_THINGINO_ZRT_TAG_BASE="\(.*\)"/\1/p' $(OUTPUT_DIR)/.config))
ZRT_ATBM_STOCK = $(call zrt_path,$(shell sed -n 's/^BR2_PACKAGE_THINGINO_ZRT_ATBM_STOCK="\(.*\)"/\1/p' $(OUTPUT_DIR)/.config))
ZRT_MODVER = $(shell ls $(OUTPUT_DIR)/target/usr/lib/modules/ 2>/dev/null | head -1)
ZRT_TAG        := $(ZRT_IMAGES)/zrt-tag.bin
ZRT_ROOTFS     := $(ZRT_IMAGES)/rootfs.jzlzma
ZRT_KERNEL     := $(ZRT_IMAGES)/uImage

# the initrd container replaces the squashfs rootfs
ROOTFS_BIN := $(ZRT_ROOTFS)

$(ZRT_IMAGES)/rootfs.cpio:
	$(call thingino_run_build,$(BR2_MAKE) $(BR2_MAKE_JOBS) target-finalize)
	find $(OUTPUT_DIR)/target -name '*make\[2\]*' -exec rm -rf {} + 2>/dev/null || true
	@KVER=$$(ls $(OUTPUT_DIR)/target/usr/lib/modules/ | head -1); \
	if [ -n '$(ZRT_ATBM_STOCK)' ] && [ -n "$$KVER" ]; then \
		mkdir -p $(OUTPUT_DIR)/target/usr/lib/modules/$$KVER/extra && \
		cp -f '$(ZRT_ATBM_STOCK)' $(OUTPUT_DIR)/target/usr/lib/modules/$$KVER/extra/atbm6461_wifi_sdio.ko && \
		echo "zrt: installed stock ATBM -> $$(md5sum $(OUTPUT_DIR)/target/usr/lib/modules/$$KVER/extra/atbm6461_wifi_sdio.ko | cut -c1-8)"; fi
	@KDIR=$$(ls -d $(OUTPUT_DIR)/build/linux-*/ | head -1); KVER=$$(ls $(OUTPUT_DIR)/target/usr/lib/modules/ | head -1); \
	M=$(OUTPUT_DIR)/target/usr/lib/modules/$$KVER; \
	keep=$$(cat $$KDIR/modules.order 2>/dev/null | xargs -n1 basename 2>/dev/null | tr '\n' ' '); \
	for f in $$(find $$M -name '*.ko'); do b=$$(basename $$f); \
		case " $$keep " in *" $$b "*) ;; *) case "$$f" in *"/extra/"*) ;; *) rm -f $$f; echo "zrt: removed stale module $$b";; esac;; esac; done; \
	/sbin/depmod -b $(OUTPUT_DIR)/target -F $$KDIR/System.map $$KVER 2>&1 | tail -2 || true; \
	echo "zrt: modules synced"
	cd $(OUTPUT_DIR)/target && find . \
		\( -path './usr/lib/modules/*/ingenic' -o -name 'wpa_supplicant' -o -name 'wpa_cli' \
		   -o -name 'libnl-*.so*' -o -name 'libcurl.so*' \) -prune -o -print0 \
		| cpio --null -o -H newc --quiet > $@

$(ZRT_TAG): $(ZRT_IMAGES)/rootfs.cpio
	$(BR2_EXTERNAL)/scripts/zrt/make_zrt_tag.sh '$(ZRT_TAG_GENERATOR)' '$(ZRT_TAG_BASE)' $@

$(ZRT_ROOTFS): $(ZRT_IMAGES)/rootfs.cpio
	INGENIC_LZMA_TOOL=$(ZRT_LZMA_TOOL) ZRT_LZMA_LEVEL=$(ZRT_LZMA_LEVEL) $(BR2_EXTERNAL)/scripts/zrt/pack_zrt_cpio.sh $< $@

$(FIRMWARE_BIN_FULL): $(ZRT_BASE_IMAGE) $(ZRT_TAG) $(ZRT_KERNEL) $(ZRT_ROOTFS)
	@cd $(OUTPUT_DIR)/build/linux-* && sh ./scripts/ingenic_hardlzma/ingenic_mkinfo.sh arch/mips/boot/uImage.jzlzma && cp -f arch/mips/boot/uImage.jzlzma $(ZRT_KERNEL) && echo "zrt: kernel comp=$$(od -An -tx1 -j31 -N1 $(ZRT_KERNEL) | tr -d ' ')"
	$(BR2_EXTERNAL)/scripts/zrt/assemble_zrt_image.sh \
		$(ZRT_BASE_IMAGE) $(ZRT_TAG) $(ZRT_KERNEL) $(ZRT_ROOTFS) $@
