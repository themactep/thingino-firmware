THINGINO_AGENT_SITE_METHOD = local
THINGINO_AGENT_SITE = $(THINGINO_AGENT_PKGDIR)/files
THINGINO_AGENT_LICENSE = MIT
ifeq ($(BR2_PACKAGE_MBEDTLS),y)
THINGINO_AGENT_DEPENDENCIES = thingino-core thingino-jct mbedtls mbedtls-certgen
else ifeq ($(BR2_PACKAGE_THINGINO_MBEDTLS),y)
THINGINO_AGENT_DEPENDENCIES = thingino-core thingino-jct thingino-mbedtls mbedtls-certgen
endif

define THINGINO_AGENT_BUILD_CMDS
	$(TARGET_CC) $(TARGET_CFLAGS) $(TARGET_LDFLAGS) -o $(@D)/agentd-native \
		$(@D)/agentd-native.c
	$(TARGET_CC) $(TARGET_CFLAGS) $(TARGET_LDFLAGS) -o $(@D)/agent-tls-proxy \
		$(@D)/agent-tls-proxy.c $(@D)/agent-tls-event.c \
		-lmbedtls -lmbedx509 -lmbedcrypto
endef

define THINGINO_AGENT_INSTALL_TARGET_CMDS
	# Stage defaults for later merge by thingino-core
	$(INSTALL) -D -m 0644 $(THINGINO_AGENT_PKGDIR)/files/agent.json \
		$(TARGET_DIR)/usr/share/thingino-defaults/20-agent.json

	$(INSTALL) -D -m 0755 $(@D)/S95agent \
		$(TARGET_DIR)/etc/init.d/S95agent
	# One request is about 1.5 MB of shells
	$(if $(BR2_THINGINO_LOW_MEMORY),$(SED) 's/AGENT_MAX_REQUESTS=3/AGENT_MAX_REQUESTS=1/' $(TARGET_DIR)/etc/init.d/S95agent)
	$(INSTALL) -D -m 0755 $(@D)/agentd \
		$(TARGET_DIR)/usr/sbin/agentd
	$(INSTALL) -D -m 0755 $(@D)/agentd-native \
		$(TARGET_DIR)/usr/libexec/agent/listener
	$(INSTALL) -D -m 0755 $(@D)/agent-tls-proxy \
		$(TARGET_DIR)/usr/libexec/agent/tls-proxy
	$(INSTALL) -D -m 0755 $(@D)/agentctl \
		$(TARGET_DIR)/usr/sbin/agentctl
	$(INSTALL) -D -m 0755 $(@D)/thingino-camera-id \
		$(TARGET_DIR)/usr/sbin/thingino-camera-id
	$(INSTALL) -D -m 0755 $(@D)/thingino-agent-bootstrap \
		$(TARGET_DIR)/usr/sbin/thingino-agent-bootstrap
	$(INSTALL) -D -m 0644 $(@D)/agent-lib \
		$(TARGET_DIR)/usr/libexec/agent/lib.sh
	# Install the null adapter as the build-time fallback. The chosen streamer
	# package (prudynt-t or thingino-raptor) overwrites it at this fixed path.
	$(INSTALL) -D -m 0644 $(@D)/agent-adapter-null \
		$(TARGET_DIR)/usr/libexec/agent/adapter.sh
endef

$(eval $(generic-package))
