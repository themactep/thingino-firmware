THINGINO_UHTTPD_VERSION = 93b05e0b65d91c23c5aa8fdde378df1f174ec71d
THINGINO_UHTTPD_SITE = https://git.openwrt.org/project/uhttpd.git
THINGINO_UHTTPD_SITE_METHOD = git
THINGINO_UHTTPD_SITE_BRANCH = master
THINGINO_UHTTPD_LICENSE = ISC
THINGINO_UHTTPD_LICENSE_FILES = uhttpd.h
THINGINO_UHTTPD_DEPENDENCIES = thingino-libubox thingino-jct
THINGINO_UHTTPD_CONF_OPTS += -DCMAKE_BUILD_TYPE=Debug

ifeq ($(BR2_PACKAGE_LIBXCRYPT),y)
THINGINO_UHTTPD_DEPENDENCIES += libxcrypt
endif

# TLS support with different backends
ifeq ($(BR2_PACKAGE_THINGINO_UHTTPD_TLS),y)
THINGINO_UHTTPD_CONF_OPTS += -DTLS_SUPPORT=ON

# mbedTLS backend
ifeq ($(BR2_PACKAGE_THINGINO_UHTTPD_TLS_MBEDTLS),y)
THINGINO_UHTTPD_DEPENDENCIES += thingino-ustream-ssl mbedtls
endif

# mbedTLS backend
ifeq ($(BR2_PACKAGE_THINGINO_UHTTPD_TLS_OPENSSL),y)
THINGINO_UHTTPD_DEPENDENCIES += thingino-ustream-ssl openssl
endif

# wolfSSL backend
ifeq ($(BR2_PACKAGE_THINGINO_UHTTPD_TLS_WOLFSSL),y)
THINGINO_UHTTPD_DEPENDENCIES += thingino-ustream-ssl thingino-wolfssl
endif

# Ensure at least one SSL backend is selected when TLS is enabled
ifeq ($(BR2_PACKAGE_THINGINO_UHTTPD_TLS_MBEDTLS)$(BR2_PACKAGE_THINGINO_UHTTPD_TLS_OPENSSL)$(BR2_PACKAGE_THINGINO_UHTTPD_TLS_WOLFSSL),)
$(warning TLS is enabled but no SSL backend is available. Disabling TLS support.)
THINGINO_UHTTPD_CONF_OPTS := $(filter-out -DTLS_SUPPORT=ON,$(THINGINO_UHTTPD_CONF_OPTS))
THINGINO_UHTTPD_CONF_OPTS += -DTLS_SUPPORT=OFF
endif

else
THINGINO_UHTTPD_CONF_OPTS += -DTLS_SUPPORT=OFF
endif

# ubus support
ifeq ($(BR2_PACKAGE_THINGINO_UHTTPD_UBUS),y)
THINGINO_UHTTPD_DEPENDENCIES += thingino-ubus
THINGINO_UHTTPD_CONF_OPTS += -DUBUS_SUPPORT=ON
else
THINGINO_UHTTPD_CONF_OPTS += -DUBUS_SUPPORT=OFF
endif

# Lua support
ifeq ($(BR2_PACKAGE_THINGINO_UHTTPD_LUA),y)
THINGINO_UHTTPD_DEPENDENCIES += lua
THINGINO_UHTTPD_CONF_OPTS += -DLUA_SUPPORT=ON
else
THINGINO_UHTTPD_CONF_OPTS += -DLUA_SUPPORT=OFF
endif

# wake-notify webhold shares ports 80/443 with uhttpd (patch 0010)
ifeq ($(BR2_PACKAGE_WAKE_NOTIFY_WEB_HOLD),y)
THINGINO_UHTTPD_CONF_OPTS += -DCMAKE_C_FLAGS="$(TARGET_CFLAGS) -DUHTTPD_REUSEPORT"
endif

# Thingino-specific configuration
THINGINO_UHTTPD_CONF_OPTS += \
	-DCMAKE_BUILD_TYPE=Release \
	-DCMAKE_INSTALL_PREFIX=/usr \
	-DUCODE_SUPPORT=OFF

# Install basic web directory structure and certificate generation script
define THINGINO_UHTTPD_INSTALL_CONFIG
	# Create basic web directory structure
	mkdir -p $(TARGET_DIR)/var/www
	mkdir -p $(TARGET_DIR)/etc/ssl/certs $(TARGET_DIR)/etc/ssl/private
	# Note: Complete web interface provided by thingino-webui package

	# Install SSL certificate generation script (runs early at boot)
	$(INSTALL) -D -m 0755 $(THINGINO_UHTTPD_PKGDIR)/files/S02ssl \
		$(TARGET_DIR)/etc/init.d/S02ssl
	# Install startup script for uhttpd
	$(INSTALL) -D -m 0755 $(THINGINO_UHTTPD_PKGDIR)/files/S60uhttpd \
		$(TARGET_DIR)/etc/init.d/S60uhttpd
	$(INSTALL) -D -m 0644 $(THINGINO_UHTTPD_PKGDIR)/files/uhttpd \
		$(TARGET_DIR)/etc/default/uhttpd
	if [ "$(BR2_PACKAGE_THINGINO_UHTTPD_HTTP_REDIRECT)" = "y" ]; then \
		$(SED) 's|^UHTTPD_TLS_REDIRECT=.*|UHTTPD_TLS_REDIRECT="1"|' \
			$(TARGET_DIR)/etc/default/uhttpd; \
	fi
endef

THINGINO_UHTTPD_POST_INSTALL_TARGET_HOOKS += THINGINO_UHTTPD_INSTALL_CONFIG

# Note: uhttpd loads ustream-ssl dynamically via dlopen, no static linking needed

$(eval $(cmake-package))
