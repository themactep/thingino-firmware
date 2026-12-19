THINGINO_CORE_SITE_METHOD = local
THINGINO_CORE_SITE = $(BR2_EXTERNAL_THINGINO_PATH)/package/thingino-core

THINGINO_CORE_DEPENDENCIES = host-thingino-jct

THINGINO_CORE_OUTPUT_FILE = $(TARGET_DIR)/etc/thingino.json
THINGINO_CORE_STAGING_DIR = $(TARGET_DIR)/usr/share/thingino-defaults

define THINGINO_CORE_INSTALL_TARGET_CMDS
	# Create the base thingino.json and staging directory
	$(INSTALL) -D -m 0644 $(BR2_EXTERNAL_THINGINO_PATH)/configs/common.thingino.json \
		$(THINGINO_CORE_OUTPUT_FILE)
	$(INSTALL) -d $(THINGINO_CORE_STAGING_DIR)

	# Stage camera-specific overrides for later merge
	CAMERA_CONFIG=$(BR2_EXTERNAL_THINGINO_PATH)/$(CAMERA_SUBDIR)/$(CAMERA)/thingino.json; \
	[ -f "$$CAMERA_CONFIG" ] && \
		$(INSTALL) -m 0644 "$$CAMERA_CONFIG" $(THINGINO_CORE_STAGING_DIR)/90-camera.json || true

	printf "thingino-core: staged %s\n" $(THINGINO_CORE_OUTPUT_FILE) 1>&2
endef

# Merge all staged JSON fragments and user configs during target-finalize.
# This runs after every package has installed its staging files, so there
# is no race on thingino.json.
define THINGINO_CORE_MERGE_THINGINO_JSON
	# Merge staging files in sorted (priority) order
	for FRAGMENT in $(THINGINO_CORE_STAGING_DIR)/*.json; do \
		[ -f "$$FRAGMENT" ] && \
			$(HOST_DIR)/bin/jct "$(THINGINO_CORE_OUTPUT_FILE)" import "$$FRAGMENT" || true; \
	done

	# Report a failed user import instead of dropping it; the build goes on.
	# jct import exits 0 on a file it cannot parse, so an "Error:" on stderr
	# counts as a failure too.
	# MMC roots have no /rom to layer over, so the user layers stay part of
	# the single image file. MTD roots get /etc/thingino.user.json instead.
	if [ "$(BR2_PACKAGE_THINGINO_KOPT_MMC0_BOOT)" = "y" ]; then \
		for USER_CONFIG in $(THINGINO_USER_JSON_FILES); do \
			[ -s "$$USER_CONFIG" ] || continue; \
			JCT_ERR=$$($(HOST_DIR)/bin/jct "$(THINGINO_CORE_OUTPUT_FILE)" import "$$USER_CONFIG" 2>&1 >/dev/null); \
			if [ $$? -ne 0 ] || printf '%s' "$$JCT_ERR" | grep -q 'Error:'; then \
				printf "thingino-core: WARNING: import of %s FAILED (%s) - its settings are not in the image\n" "$$USER_CONFIG" "$$JCT_ERR" 1>&2; \
			fi; \
		done; \
	else \
		USER_DELTA="$(TARGET_DIR)/etc/thingino.user.json"; \
		rm -f "$$USER_DELTA"; \
		if [ -n "$(strip $(THINGINO_USER_JSON_FILES))" ]; then \
			TMP="$(TARGET_DIR)/etc/.thingino.user.$$$$"; \
			cp "$(THINGINO_CORE_OUTPUT_FILE)" "$$TMP"; \
			for USER_CONFIG in $(THINGINO_USER_JSON_FILES); do \
				[ -s "$$USER_CONFIG" ] || continue; \
				JCT_ERR=$$($(HOST_DIR)/bin/jct "$$TMP" import "$$USER_CONFIG" 2>&1 >/dev/null); \
				if [ $$? -ne 0 ] || printf '%s' "$$JCT_ERR" | grep -q 'Error:'; then \
					printf "thingino-core: WARNING: import of %s FAILED (%s) - its settings are not in the image\n" "$$USER_CONFIG" "$$JCT_ERR" 1>&2; \
				fi; \
			done; \
			if $(HOST_DIR)/bin/jct "$$TMP" export "$(THINGINO_CORE_OUTPUT_FILE)" >"$$USER_DELTA" 2>/dev/null && \
			   [ -s "$$USER_DELTA" ] && [ "$$(cat "$$USER_DELTA")" != "{}" ]; then \
				chmod 0644 "$$USER_DELTA"; \
			else \
				rm -f "$$USER_DELTA"; \
			fi; \
			rm -f "$$TMP"; \
		fi; \
	fi

	printf "thingino-core: finalized %s\n" $(THINGINO_CORE_OUTPUT_FILE) 1>&2
endef
THINGINO_CORE_TARGET_FINALIZE_HOOKS += THINGINO_CORE_MERGE_THINGINO_JSON

$(eval $(generic-package))
