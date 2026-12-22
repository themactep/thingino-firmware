################################################################################
#
# sigmastar-light
#
# One light tool for the SigmaStar boards with a PWM-dimmed LED bank; the
# board's channels come from its thingino.json and land in /etc/default/light.
# A board that names none gets nothing from here.
#
################################################################################

SIGMASTAR_LIGHT_VERSION = 1.1
SIGMASTAR_LIGHT_SITE_METHOD = local
SIGMASTAR_LIGHT_SITE = $(SIGMASTAR_LIGHT_PKGDIR)/files
SIGMASTAR_LIGHT_LICENSE = MIT

# The camera's own json, read at build as ingenic-sdk reads it: while a
# package installs, $(TARGET_DIR)/etc/thingino.json holds only the common
# file. gpio.ir850.pwm_channel and gpio.white.pwm_channel are the keys
# thingino's GPIO page writes for a PWM-dimmed bank. A camera keeps its own
# saved thingino.json across an update, so the tool does not read the
# channels from there: /etc/default/light always comes from the image.
SIGMASTAR_LIGHT_DEPENDENCIES = host-thingino-jct
SIGMASTAR_LIGHT_JCT = $(HOST_DIR)/bin/jct
SIGMASTAR_LIGHT_CAMERA_JSON = $(BR2_EXTERNAL_THINGINO_PATH)/$(CAMERA_SUBDIR)/$(CAMERA)/thingino.json

# 50000 ns (20 kHz) is what the OEM firmware of the Infinity6C boards uses.
# The brightness is what a plain "on" uses until one is saved; ric's
# automatic night picks its own levels ([ircut] ir_levels).
SIGMASTAR_LIGHT_PERIOD_NS = 50000
SIGMASTAR_LIGHT_IR_BRIGHTNESS = 40
SIGMASTAR_LIGHT_WHITE_BRIGHTNESS = 100

define SIGMASTAR_LIGHT_INSTALL_TARGET_CMDS
	ir=-1; white=-1; \
	if [ -r $(SIGMASTAR_LIGHT_CAMERA_JSON) ]; then \
		if [ ! -x $(SIGMASTAR_LIGHT_JCT) ]; then \
			echo "ERROR: host jct tool missing: $(SIGMASTAR_LIGHT_JCT)"; exit 1; \
		fi; \
		v=$$($(SIGMASTAR_LIGHT_JCT) $(SIGMASTAR_LIGHT_CAMERA_JSON) get gpio.ir850.pwm_channel 2>/dev/null); \
		case "$$v" in "" | *[!0-9]*) ;; *) ir=$$v ;; esac; \
		v=$$($(SIGMASTAR_LIGHT_JCT) $(SIGMASTAR_LIGHT_CAMERA_JSON) get gpio.white.pwm_channel 2>/dev/null); \
		case "$$v" in "" | *[!0-9]*) ;; *) white=$$v ;; esac; \
	fi; \
	if [ "$$ir$$white" = "-1-1" ]; then \
		rm -f $(@D)/default.light; exit 0; \
	fi; \
	$(INSTALL) -D -m 0755 $(@D)/S30light $(TARGET_DIR)/etc/init.d/S30light && \
	printf '%s\n' \
		'# The LED banks, from the camera thingino.json (gpio.<bank>.pwm_channel).' \
		'# PWM channel per bank (-1: none), period in ns, default brightness in %.' \
		"IR_CH=$$ir" \
		"WHITE_CH=$$white" \
		'PERIOD=$(SIGMASTAR_LIGHT_PERIOD_NS)' \
		'IR_BRIGHTNESS=$(SIGMASTAR_LIGHT_IR_BRIGHTNESS)' \
		'WHITE_BRIGHTNESS=$(SIGMASTAR_LIGHT_WHITE_BRIGHTNESS)' \
		>$(@D)/default.light && \
	$(INSTALL) -D -m 0644 $(@D)/default.light $(TARGET_DIR)/etc/default/light
endef

# /usr/sbin/light goes in at target-finalize, after the per-package targets are
# merged: thingino-raptor installs its GPIO light script at the same path when
# ric is on, and the merge copies duplicates in package-name order, not
# dependency order. The overlays come after this hook, so a camera overlay can
# still replace it.
# A board with no PWM bank keeps the streamer's light tool, which drives
# LEDs on GPIOs. The merge deletes nothing, so what an earlier build of the
# same output folder left is removed here.
define SIGMASTAR_LIGHT_INSTALL_TOOL
	if [ -f $(SIGMASTAR_LIGHT_DIR)/default.light ]; then \
		$(INSTALL) -D -m 0755 $(SIGMASTAR_LIGHT_PKGDIR)/files/light \
			$(TARGET_DIR)/usr/sbin/light; \
	else \
		rm -f $(TARGET_DIR)/etc/default/light $(TARGET_DIR)/etc/init.d/S30light; \
	fi
endef
SIGMASTAR_LIGHT_TARGET_FINALIZE_HOOKS += SIGMASTAR_LIGHT_INSTALL_TOOL

$(eval $(generic-package))
