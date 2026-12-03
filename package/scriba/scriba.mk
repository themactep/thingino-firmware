################################################################################
#
# scriba - flash chip programmer CLI for CH341A and EZP programmers (host tool)
#
################################################################################

SCRIBA_VERSION = 1.0.0
SCRIBA_SITE = $(call github,themactep,scriba,v$(SCRIBA_VERSION))

SCRIBA_LICENSE = GPL-2.0
SCRIBA_LICENSE_FILES = LICENSE

HOST_SCRIBA_DEPENDENCIES = host-libusb

HOST_SCRIBA_CFLAGS = \
	-I$(@D)/src \
	-I$(@D)/src/core \
	-I$(@D)/src/hal \
	-I$(@D)/src/hal/ch341a \
	-I$(@D)/src/hal/ch347 \
	-I$(@D)/src/hal/ezp2019 \
	-I$(@D)/src/hal/usb \
	-I$(@D)/src/hal/serprog \
	-I$(@D)/src/protocol/nor \
	-I$(@D)/src/protocol/nand \
	-I$(@D)/src/protocol/eeprom \
	-I$(@D)/src/ui/cli

define HOST_SCRIBA_BUILD_CMDS
	$(HOSTCC) $(HOST_CFLAGS) \
		-std=gnu99 -Wall -O2 -D_FILE_OFFSET_BITS=64 \
		-DGIT_COMMIT_DATE=\"$(SCRIBA_VERSION)\" \
		-DGIT_COMMIT_HASH=\"$(SCRIBA_VERSION)\" \
		-DSCRIBA_VERSION=\"$(SCRIBA_VERSION)\" \
		-DEEPROM_SUPPORT $(HOST_SCRIBA_CFLAGS) \
		$(@D)/src/core/flash_layout.c \
		$(@D)/src/core/flashcmd_api.c \
		$(@D)/src/core/operations.c \
		$(@D)/src/core/validation.c \
		$(@D)/src/hal/spi_controller.c \
		$(@D)/src/protocol/nand/spi_nand_flash.c \
		$(@D)/src/protocol/nand/spi_nand_flash_protocol.c \
		$(@D)/src/protocol/nand/spi_nand_flash_tables.c \
		$(@D)/src/protocol/nor/spi_nor_flash.c \
		$(@D)/src/protocol/nor/spi_nor_flash_tables.c \
		$(@D)/src/hal/ch341a/ch341a_spi.c \
		$(@D)/src/hal/ch347/ch347_spi.c \
		$(@D)/src/hal/ezp2019/ezp2019_spi.c \
		$(@D)/src/hal/usb/libusb.c \
		$(@D)/src/core/scriba.c \
		$(@D)/src/timer.c \
		$(@D)/src/ui/cli/main.c \
		$(@D)/src/hal/serprog/serprog_spi.c \
		$(@D)/src/hal/ch341a/ch341a_i2c.c \
		$(@D)/src/protocol/eeprom/i2c_eeprom.c \
		$(@D)/src/protocol/eeprom/spi_eeprom.c \
		$(@D)/src/hal/ch341a/bitbang_microwire.c \
		$(@D)/src/protocol/eeprom/mw_eeprom.c \
		$(@D)/src/hal/ch341a/ch341a_gpio.c \
		$(HOST_LDFLAGS) -lusb-1.0 -lpthread \
		-o $(@D)/scriba
endef

define HOST_SCRIBA_INSTALL_CMDS
	$(INSTALL) -D -m 0755 $(@D)/scriba $(HOST_DIR)/bin/scriba
endef

$(eval $(host-generic-package))
