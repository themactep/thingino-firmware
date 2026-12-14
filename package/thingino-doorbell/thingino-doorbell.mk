THINGINO_DOORBELL_SITE_METHOD = local
THINGINO_DOORBELL_SITE = $(THINGINO_DOORBELL_PKGDIR)/files
THINGINO_DOORBELL_LICENSE = MIT

define THINGINO_DOORBELL_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(THINGINO_DOORBELL_PKGDIR)/files/doorbell_event \
		$(TARGET_DIR)/usr/sbin/doorbell_event
	$(INSTALL) -d -m 0755 $(TARGET_DIR)/usr/share/doorbell/press.d \
		$(TARGET_DIR)/usr/share/doorbell/event.d
endef

# The doorbell button's rules, all of them, in one place. Chimes and other
# features plug in as doorbell_event hooks instead of adding rules of their
# own. They go in at target-finalize, after thingino-button has installed its
# config, and only once however often finalize runs.
define THINGINO_DOORBELL_BUTTON_CONF
	f=$(TARGET_DIR)/etc/thingino-button.conf; \
	if [ -f $$f ] && ! grep -qx '## Doorbell (thingino-doorbell)' $$f; then \
		printf '%s\n' '' '## Doorbell (thingino-doorbell)' \
			'KEY_1 PRESS 0 doorbell_event --press button_press' \
			'KEY_1 TIMED 0.1 play /usr/share/sounds/doorbell_3.opus' \
			'KEY_1 RELEASE 0 doorbell_event button_press' >>$$f; \
	fi
endef
THINGINO_DOORBELL_TARGET_FINALIZE_HOOKS += THINGINO_DOORBELL_BUTTON_CONF

$(eval $(generic-package))
