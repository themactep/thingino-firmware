GC6153_MOTOR_SITE_METHOD = git
GC6153_MOTOR_SITE = https://github.com/gtxaspec/gc6153-motor
GC6153_MOTOR_SITE_BRANCH = master
GC6153_MOTOR_VERSION = 728aca09ea1e266d3fcd5e45e07eb2d7a9448f7e
GC6153_MOTOR_LICENSE = GPL-2.0
GC6153_MOTOR_LICENSE_FILES = LICENSE

# motor.ko stands in for the SDK module of the same name; the daemon reads
# /sys/module/motor/parameters/{hmaxstep,vmaxstep,nolimits,debug}.
define GC6153_MOTOR_INSTALL_EXTRAS
	$(INSTALL) -D -m 0644 $(GC6153_MOTOR_PKGDIR)/files/gc6153-motor.conf \
		$(TARGET_DIR)/etc/modprobe.d/gc6153-motor.conf
endef
GC6153_MOTOR_POST_INSTALL_TARGET_HOOKS += GC6153_MOTOR_INSTALL_EXTRAS

$(eval $(kernel-module))
$(eval $(generic-package))
