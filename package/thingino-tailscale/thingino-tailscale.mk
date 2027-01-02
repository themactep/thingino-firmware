TAILSCALE_GO_ENV += GOARCH=mipsle CGO_ENABLED=0

ifeq ($(BR2_PACKAGE_THINGINO_TAILSCALE),y)
# The default build does not fit 16 MB of flash. Build one binary that is both
# daemon and CLI, and leave out features a camera does not use. The names are
# listed in feature/featuretags/featuretags.go in the Tailscale source.
THINGINO_TAILSCALE_OMIT = \
	ace acme advertiseexitnode advertiseroutes androidbin androiddns \
	appconnectors aws bird c2n cachenetmap captiveportal capture \
	cliconndiag clientmetrics cloud colorable completion \
	completion_scripts conn25 connreject dbus debug debugeventbus \
	debugportmapper desktop_sessions dns dnsresolvecache doctor drive \
	favorites flashappliance gro health hujsonconf identityfederation \
	kube linkspeed linuxdnsfight listenrawdisco logtail netlog \
	networkmanager oauthkey outboundproxy peerapiclient peerapiserver \
	portlist posture qrcodes relayserver remoteconfig resolved \
	routecheck runtimemetrics sdnotify serve serviceclientprefs ssh \
	synology syslog syspolicy systray taildrop tap tpm tundevstats \
	useexitnode useproxy usermetrics useroutes wakeonlan webbrowser \
	webclient

TAILSCALE_BUILD_TARGETS = cmd/tailscaled
TAILSCALE_TAGS += ts_include_cli $(addprefix ts_omit_,$(THINGINO_TAILSCALE_OMIT))
TAILSCALE_LDFLAGS += -s -w

define THINGINO_TAILSCALE_LINK_CLI
	ln -sf tailscaled $(TARGET_DIR)/usr/bin/tailscale
endef
TAILSCALE_POST_INSTALL_TARGET_HOOKS += THINGINO_TAILSCALE_LINK_CLI
endif

define THINGINO_TAILSCALE_LINUX_CONFIG_FIXUPS
	$(call KCONFIG_SET_OPT,CONFIG_TUN,m)
endef

ifeq ($(BR2_PACKAGE_THINGINO_WEBUI),y)
THINGINO_TAILSCALE_DEPENDENCIES += thingino-webui

define THINGINO_TAILSCALE_INSTALL_WWW_CMDS
	$(INSTALL) -D -m 0644 $(THINGINO_TAILSCALE_PKGDIR)/files/www/config-tailscale.html \
		$(TARGET_DIR)/var/www/config-tailscale.html
	$(INSTALL) -D -m 0644 $(THINGINO_TAILSCALE_PKGDIR)/files/www/a/config-tailscale.js \
		$(TARGET_DIR)/var/www/a/config-tailscale.js
	$(INSTALL) -D -m 0644 $(THINGINO_TAILSCALE_PKGDIR)/files/www/a/tailscale.svg \
		$(TARGET_DIR)/var/www/a/tailscale.svg
	$(INSTALL) -D -m 0755 $(THINGINO_TAILSCALE_PKGDIR)/files/www/x/json-config-tailscale.cgi \
		$(TARGET_DIR)/var/www/x/json-config-tailscale.cgi
	$(INSTALL) -D -m 0644 $(THINGINO_TAILSCALE_PKGDIR)/files/tailscale.webui.json \
		$(TARGET_DIR)/var/www/a/plugins/tailscale.webui.json
endef
endif

define THINGINO_TAILSCALE_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(THINGINO_TAILSCALE_PKGDIR)/files/S93tailscale \
		$(TARGET_DIR)/etc/init.d/S93tailscale
	$(INSTALL) -D -m 0644 $(THINGINO_TAILSCALE_PKGDIR)/files/tailscale.json \
		$(TARGET_DIR)/etc/tailscale.json
	$(THINGINO_TAILSCALE_INSTALL_WWW_CMDS)
endef

ifeq ($(BR2_PACKAGE_THINGINO_TAILSCALE),y)
# Keep settings and login across upgrades, only in images that have Tailscale.
define THINGINO_TAILSCALE_CFG_BACKUP
	f=$(TARGET_DIR)/etc/cfg-backup.list; \
	if [ -f $$f ]; then \
		grep -q '^# Tailscale login and settings' $$f || printf '\n# Tailscale login and settings\n' >>$$f; \
		grep -qx '/etc/tailscale.json' $$f || echo '/etc/tailscale.json' >>$$f; \
		grep -qx '/etc/tailscale/tailscaled.state' $$f || echo '/etc/tailscale/tailscaled.state' >>$$f; \
	fi
endef
ROOTFS_PRE_CMD_HOOKS += THINGINO_TAILSCALE_CFG_BACKUP
endif

$(eval $(generic-package))
