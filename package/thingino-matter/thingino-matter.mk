################################################################################
#
# thingino-matter: Matter camera daemon (rmtd)
#
################################################################################

THINGINO_MATTER_SITE_METHOD = git
THINGINO_MATTER_SITE = https://github.com/Small6oy/thingino-matter
# v0.1.1
THINGINO_MATTER_VERSION = c64cb603d8b0cb27633beec60386ab368ad45d3a
THINGINO_MATTER_LICENSE = GPL-3.0 (thingino-matter, raptor-ipc), Apache-2.0 (rmtd sources, rs-matter-derived code, mbedTLS), MIT (qrcode.js, str0m-derived WebRTC code)
# The extra downloads are unpacked into deps/ at extract time (below), so their licenses reach legal-info.
THINGINO_MATTER_LICENSE_FILES = LICENSE NOTICE licenses/rs-matter-Apache-2.0.txt licenses/qrcode-MIT.txt \
	licenses/str0m-MIT.txt deps/mbedtls/LICENSE deps/raptor-ipc/LICENSE

# Third-party sources, at the versions thingino-matter's deps.sh pins. They are hash-checked
# (thingino-matter.hash); the main git tarball is exempt, as for thingino-rhkd.
THINGINO_MATTER_MBEDTLS_VERSION = 2.28.10
THINGINO_MATTER_RIPC_COMMIT = 00810bb7b91c3e21210b5a76d43748a23758f36a
THINGINO_MATTER_EXTRA_DOWNLOADS = \
	https://github.com/Mbed-TLS/mbedtls/archive/refs/tags/v$(THINGINO_MATTER_MBEDTLS_VERSION).tar.gz \
	https://github.com/gtxaspec/raptor-ipc/archive/$(THINGINO_MATTER_RIPC_COMMIT).tar.gz

BR_NO_CHECK_HASH_FOR += $(THINGINO_MATTER_SOURCE)

# Unpack each extra download into deps/<name> unless it is already there (an override source dir may
# bring its own). Runs right after extract (or rsync, for overrides), so legal-info finds the licenses.
define THINGINO_MATTER_UNPACK_DEP
	if [ ! -e $(@D)/deps/$(1)/LICENSE ]; then \
		mkdir -p $(@D)/deps/$(1) && \
		tar -xzf $(THINGINO_MATTER_DL_DIR)/$(2) --strip-components=1 -C $(@D)/deps/$(1) || exit 1; \
	fi
endef

define THINGINO_MATTER_FETCH_DEPS
	$(call THINGINO_MATTER_UNPACK_DEP,mbedtls,v$(THINGINO_MATTER_MBEDTLS_VERSION).tar.gz)
	$(call THINGINO_MATTER_UNPACK_DEP,raptor-ipc,$(THINGINO_MATTER_RIPC_COMMIT).tar.gz)
endef
THINGINO_MATTER_POST_EXTRACT_HOOKS += THINGINO_MATTER_FETCH_DEPS
THINGINO_MATTER_POST_RSYNC_HOOKS += THINGINO_MATTER_FETCH_DEPS

# 64-bit atomics (ring sequence numbers) need libatomic on MIPS32.
THINGINO_MATTER_MAKE_OPTS = \
	CROSS="$(TARGET_CROSS)" \
	ARCHFLAGS="" \
	EXTRA_CFLAGS="$(TARGET_CFLAGS)" \
	EXTRA_LDFLAGS="$(TARGET_LDFLAGS)" \
	STATIC="" \
	LDSTRIP="" \
	LDLIBS="$(if $(BR2_TOOLCHAIN_HAS_LIBATOMIC),-latomic)" \
	OUT=out

define THINGINO_MATTER_BUILD_CMDS
	$(TARGET_MAKE_ENV) $(MAKE) -C $(@D) $(THINGINO_MATTER_MAKE_OPTS) out/rmtd
endef

# The service is off by default: /etc/default/rmtd has RMTD_ENABLED=false until the web UI or
# "rmtd-setup enable" turns it on.
define THINGINO_MATTER_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(@D)/out/rmtd $(TARGET_DIR)/usr/bin/rmtd
	$(INSTALL) -D -m 0755 $(@D)/files/usr/sbin/rmtd-setup $(TARGET_DIR)/usr/sbin/rmtd-setup
	$(INSTALL) -D -m 0755 $(@D)/files/etc/init.d/S97rmtd $(TARGET_DIR)/etc/init.d/S97rmtd
	$(INSTALL) -D -m 0644 $(@D)/files/etc/default/rmtd $(TARGET_DIR)/etc/default/rmtd
endef

# The page and the CGI plug into the web UI (json-matter.cgi sources /var/www/x/auth.sh), so they go in
# only when it is enabled. Depending on thingino-webui installs them after it, so its plugin assembly hook
# finds the manifest. qrcode.js is the same file thingino-rhkd installs; only one of them installs it.
ifeq ($(BR2_PACKAGE_THINGINO_WEBUI),y)
THINGINO_MATTER_DEPENDENCIES += thingino-webui

define THINGINO_MATTER_INSTALL_WWW_CMDS
	$(INSTALL) -D -m 0644 $(@D)/files/var/www/config-matter.html $(TARGET_DIR)/var/www/config-matter.html
	$(INSTALL) -D -m 0644 $(@D)/files/var/www/a/config-matter.js $(TARGET_DIR)/var/www/a/config-matter.js
	$(if $(BR2_PACKAGE_THINGINO_RHKD),,$(INSTALL) -D -m 0644 $(@D)/files/var/www/a/vendor/qrcode.js \
		$(TARGET_DIR)/var/www/a/vendor/qrcode.js)
	$(INSTALL) -D -m 0755 $(@D)/files/var/www/x/json-matter.cgi $(TARGET_DIR)/var/www/x/json-matter.cgi
	$(INSTALL) -D -m 0644 $(THINGINO_MATTER_PKGDIR)/files/matter.webui.json \
		$(TARGET_DIR)/var/www/a/plugins/matter.webui.json
endef
# += puts a space before the block, so the newline goes first: the block must
# start its own line, not continue the last install command.
THINGINO_MATTER_INSTALL_TARGET_CMDS += $(sep)$(THINGINO_MATTER_INSTALL_WWW_CMDS)
endif

# Keep pairing across firmware upgrades: sysupgrade -B saves the paths in /etc/cfg-backup.list to the
# backup partition, and S37cfg-autorestore restores them on first boot. A ROOTFS_PRE_CMD_HOOK, as in
# thingino-rhkd: cfg-backup.list comes from the rootfs overlay, copied in after target-finalize hooks.
define THINGINO_MATTER_CFG_BACKUP
	f=$(TARGET_DIR)/etc/cfg-backup.list; \
	if [ -f $$f ] && { ! grep -qx '/etc/matter' $$f || ! grep -qx '/etc/default/rmtd' $$f; }; then \
		grep -q '^# Matter (rmtd)' $$f || printf '\n# Matter (rmtd): pairing store, setup code, settings\n' >>$$f; \
		grep -qx '/etc/matter' $$f || echo '/etc/matter' >>$$f; \
		grep -qx '/etc/default/rmtd' $$f || echo '/etc/default/rmtd' >>$$f; \
	fi
endef
ROOTFS_PRE_CMD_HOOKS += THINGINO_MATTER_CFG_BACKUP

$(eval $(generic-package))
