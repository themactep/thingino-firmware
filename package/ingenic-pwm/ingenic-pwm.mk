INGENIC_PWM_SITE_METHOD = git
INGENIC_PWM_SITE = https://github.com/gtxaspec/ingenic-pwm
INGENIC_PWM_SITE_BRANCH = master
INGENIC_PWM_VERSION = 17cd93f91dfe87bcaa9ce2b5755244a4d9cda848

define INGENIC_PWM_BUILD_CMDS
	$(MAKE) CROSS_COMPILE=$(TARGET_CROSS) LDFLAGS="$(TARGET_LDFLAGS)" -C $(@D)
endef

define INGENIC_PWM_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(@D)/ingenic-pwm $(TARGET_DIR)/usr/sbin/pwm
	$(INSTALL) -D -m 0755 $(INGENIC_PWM_PKGDIR)/files/pwm-ctrl $(TARGET_DIR)/usr/sbin/pwm-ctrl
endef

$(eval $(generic-package))
