# This is a configuration-only package that doesn't download source
THINGINO_KOPT_SOURCE =

################ JZ_MAC #########################
ifeq ($(BR2_PACKAGE_THINGINO_KOPT_JZ_MAC_V12),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_JZ_MAC_V12
	$(call KCONFIG_ENABLE_OPT,CONFIG_JZ_MAC)
	$(call KCONFIG_ENABLE_OPT,CONFIG_JZ_MAC_V12)
	$(call KCONFIG_ENABLE_OPT,CONFIG_JZ_MAC_MODE)
	$(call KCONFIG_ENABLE_OPT,CONFIG_JZ_MAC_RMII)
endef
endif

ifeq ($(BR2_PACKAGE_THINGINO_KOPT_JZ_MAC_V13),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_JZ_MAC_V13
	$(call KCONFIG_ENABLE_OPT,CONFIG_JZ_MAC)
	$(call KCONFIG_ENABLE_OPT,CONFIG_JZ_MAC_V13)
	$(call KCONFIG_ENABLE_OPT,CONFIG_JZ_MAC_MODE)
	$(call KCONFIG_ENABLE_OPT,CONFIG_JZ_MAC_RMII)
endef
endif

ifeq ($(BR2_PACKAGE_THINGINO_KOPT_JZ_MAC_CLK_25MHZ),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_JZ_MAC_CLK
	$(call KCONFIG_ENABLE_OPT,CONFIG_JZ_MAC_CLK_25MHZ)
endef
endif

ifeq ($(BR2_PACKAGE_THINGINO_KOPT_JZ_MAC_CLK_50MHZ),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_JZ_MAC_CLK
	$(call KCONFIG_ENABLE_OPT,CONFIG_JZ_MAC_CLK_50MHZ)
endef
endif

ifeq ($(BR2_PACKAGE_THINGINO_KOPT_JZ_MAC_INTERNAL_PHY),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_JZ_MAC_INTERNAL_PHY
	$(call KCONFIG_ENABLE_OPT,CONFIG_JZ_INTERNAL_MAC_PHY_LED_SOFTWARE_CTRL)
	$(call KCONFIG_ENABLE_OPT,CONFIG_JZ_INTERNAL_MAC_PHY)
	$(call KCONFIG_ENABLE_OPT,CONFIG_JZ_MAC_SPEED_LED_SOFTWARE_CTRL)
endef
endif

# 4.4 kernels name the MAC driver differently and take its pins, clock and PHY
# from the device tree, so the options above do nothing there. The 4.4 base
# configs leave the MAC out; this turns it back on as they used to carry it.
ifeq ($(BR2_PACKAGE_THINGINO_KOPT_JZ_MAC),y)
ifeq ($(KERNEL_VERSION_4),y)
ifeq ($(SOC_FAMILY),a1)
# A1 uses stmmac. DWMAC_GENERIC defaults on with the platform glue, and the
# base config never had it.
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_MAC_4_4
	$(call KCONFIG_ENABLE_OPT,CONFIG_STMMAC_ETH)
	$(call KCONFIG_ENABLE_OPT,CONFIG_STMMAC_PLATFORM)
	$(call KCONFIG_ENABLE_OPT,CONFIG_DWMAC_INGENIC)
	$(call KCONFIG_DISABLE_OPT,CONFIG_DWMAC_GENERIC)
	$(call KCONFIG_ENABLE_OPT,CONFIG_PTP_1588_CLOCK)
	$(call KCONFIG_ENABLE_OPT,CONFIG_PHYLIB)
	$(call KCONFIG_ENABLE_OPT,CONFIG_NETWORK_PHY_TIMESTAMPING)
endef
else
# The driver picks its DMA setup from the bus option (T40 sits on AHB, the
# others on AXI) and calls into phylib without selecting it.
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_MAC_4_4
	$(call KCONFIG_ENABLE_OPT,CONFIG_INGENIC_MAC)
	$(call KCONFIG_ENABLE_OPT,CONFIG_INGENIC_MAC_DMA_INTERFACES)
	$(call KCONFIG_ENABLE_OPT,CONFIG_INGENIC_MAC_$(if $(filter t40,$(SOC_FAMILY)),AHB,AXI)_BUS)
	$(call KCONFIG_ENABLE_OPT,CONFIG_PHYLIB)
	$(call KCONFIG_ENABLE_OPT,CONFIG_NETWORK_PHY_TIMESTAMPING)
endef
endif
endif
endif

################ MMC #########################
# 7.4 builds the host into the image from its generic config; nothing to set.
ifneq ($(KERNEL_VERSION_7),y)
ifeq ($(BR2_PACKAGE_THINGINO_KOPT_MMC),y)

# Which MSC driver this SoC and kernel pair uses:
#   jzmmc         XBurst1 on 3.10/4.4, everything except t32
#   sdhci-jz      t32 (PRJ007) on 3.10 - jzmmc_v12 does not list SOC_PRJ007 in
#                 its depends, so JZMMC_V12* values are dropped by kconfig there
#   sdhci-ingenic XBurst2 always, and t32 on 4.4 - device-tree driven, so the
#                 per-controller and pin fixups below do not apply at all
#
# KERNEL_VERSION_4 is a tristate-style "y"/"n" string, never empty, so it has to
# be compared rather than concatenated.
ifneq ($(filter t32 t33,$(SOC_FAMILY)),)
ifeq ($(KERNEL_VERSION_4),y)
KOPT_MMC_DRIVER = sdhci-ingenic
else
KOPT_MMC_DRIVER = sdhci-jz
endif
else ifeq ($(BR2_mips_xburst2),y)
KOPT_MMC_DRIVER = sdhci-ingenic
else
KOPT_MMC_DRIVER = jzmmc
endif

ifeq ($(KOPT_MMC_DRIVER),sdhci-jz)
KOPT_MMC_SYM = MMC_SDHCI
else
KOPT_MMC_SYM = JZMMC_V12
endif

ifeq ($(KOPT_MMC_DRIVER),sdhci-ingenic)
# XBurst2 drives its MSC through sdhci-ingenic, which binds the "ingenic,sdhci"
# nodes the device tree declares. The jzmmc driver below does not exist here.
#
# Built as modules: root lives on SFC NOR/NAND, so nothing needs MMC before
# userspace. S09mmc loads the host driver, which runs before S36wireless, so an
# SDIO wifi part still finds its bus. Keeping this out of the kernel image is
# what lets the 4.4 XBurst2 kernel fit the 1600 KiB partition.
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_MMC_HOST
	$(call KCONFIG_SET_OPT,CONFIG_MMC,m)
	$(call KCONFIG_SET_OPT,CONFIG_MMC_BLOCK,m)
	$(call KCONFIG_SET_OPT,CONFIG_MMC_SDHCI,m)
	$(call KCONFIG_SET_OPT,CONFIG_MMC_SDHCI_INGENIC,m)
endef
# A card slot is expected to mount FAT32; exfat comes from exfat-nofuse.
# Modular like the rest of the MMC stack - S09mmc loads vfat next to
# mmc_block, before any card can be automounted. Keeps ~19 KiB out of the
# kernel image, which the 4.4 XBurst2 kernel cannot spare on a NOR part.
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_MMC_FS
	$(call KCONFIG_SET_OPT,CONFIG_FAT_FS,m)
	$(call KCONFIG_SET_OPT,CONFIG_VFAT_FS,m)
	$(call KCONFIG_SET_OPT,CONFIG_FAT_DEFAULT_CODEPAGE,437)
	$(call KCONFIG_SET_OPT,CONFIG_FAT_DEFAULT_IOCHARSET,"iso8859-1")
endef
else ifeq ($(KOPT_MMC_DRIVER),sdhci-jz)
# t32 on 3.10: sdhci-jz, built as ingenic_sdhci_sdio.ko - the same module name XBurst2 uses,
# so thingino-mmc patches S09mmc the same way. Modular for the same reason:
# root is on SFC NOR, nothing needs a card before userspace, and the t32 kernel
# has very little room left in its 1600 KiB partition. The board file still
# registers the platform devices, guarded by the MMC_SDHCI_MMC[01] bools, so
# the driver binds when the module loads.
# Only the host driver is modular here, exactly as the jzmmc arm below does
# it. The 3.10 MMC core cannot be built as a module: mmc_core.ko then has
# undefined __tracepoint_mmc_blk_{rw,erase}_{start,end}, which are only
# defined when the core is built in.
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_MMC_HOST
	$(call KCONFIG_ENABLE_OPT,CONFIG_MMC)
	$(call KCONFIG_ENABLE_OPT,CONFIG_MMC_BLOCK)
	$(call KCONFIG_SET_OPT,CONFIG_MMC_SDHCI,m)
	$(if $(BR2_PACKAGE_THINGINO_KOPT_MMC0_BOOT), \
		$(call KCONFIG_ENABLE_OPT,CONFIG_MMC_SDHCI_JZ), \
		$(call KCONFIG_SET_OPT,CONFIG_MMC_SDHCI_JZ,m))
endef
else
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_MMC_HOST
	$(call KCONFIG_ENABLE_OPT,CONFIG_MMC)
	$(call KCONFIG_ENABLE_OPT,CONFIG_MMC_BLOCK)
	$(if $(filter y,$(BR2_PACKAGE_THINGINO_KOPT_MMC0_BOOT) $(BR2_PACKAGE_THINGINO_KOPT_MMC_BUILTIN)), \
		$(call KCONFIG_ENABLE_OPT,CONFIG_JZMMC_V12), \
		$(call KCONFIG_SET_OPT,CONFIG_JZMMC_V12,m))
	$(call KCONFIG_ENABLE_OPT,CONFIG_JZMMC_V12_SDMA)
endef
# Built-in VFAT flags a card as corrupt the moment it is sensed, so the
# 3.10.14 base configs dropped it. Load it as a module via S09mmc, before
# any card can be automounted. NLS is modular for the same reason: vfat.ko
# pulls the charsets in through its module dependencies.
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_MMC_FS
	$(call KCONFIG_SET_OPT,CONFIG_FAT_FS,m)
	$(call KCONFIG_SET_OPT,CONFIG_VFAT_FS,m)
	$(call KCONFIG_SET_OPT,CONFIG_FAT_DEFAULT_CODEPAGE,437)
	$(call KCONFIG_SET_OPT,CONFIG_FAT_DEFAULT_IOCHARSET,"iso8859-1")
	$(call KCONFIG_SET_OPT,CONFIG_NLS,m)
	$(call KCONFIG_SET_OPT,CONFIG_NLS_CODEPAGE_437,m)
	$(call KCONFIG_SET_OPT,CONFIG_NLS_ASCII,m)
	$(call KCONFIG_SET_OPT,CONFIG_NLS_ISO8859_1,m)
	$(call KCONFIG_SET_OPT,CONFIG_NLS_UTF8,m)
endef
endif

define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_MMC
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_MMC_HOST)
	$(call KCONFIG_SET_OPT,CONFIG_MMC_BLOCK_MINORS,8)
	$(call KCONFIG_ENABLE_OPT,CONFIG_MMC_BLOCK_BOUNCE)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_MMC_FS)
endef
endif
ifeq ($(BR2_PACKAGE_THINGINO_KOPT_MMC0),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_MMC0
	$(call KCONFIG_ENABLE_OPT,CONFIG_$(KOPT_MMC_SYM)_MMC0)
	$(call KCONFIG_SET_OPT,CONFIG_MMC0_MAX_FREQ,48000000)
endef
endif
ifeq ($(BR2_PACKAGE_THINGINO_KOPT_MMC0_1BIT),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_MMC0_1BIT
	# 1bit needs the pb_4bit...
	$(call KCONFIG_ENABLE_OPT,CONFIG_$(KOPT_MMC_SYM)_MMC0_1BIT)
#	$(call KCONFIG_ENABLE_OPT,CONFIG_$(KOPT_MMC_SYM)_MMC0_PB_4BIT)
endef
endif
ifeq ($(BR2_PACKAGE_THINGINO_KOPT_MMC0_PB_4BIT),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_MMC0_PB_4BIT
	$(call KCONFIG_ENABLE_OPT,CONFIG_$(KOPT_MMC_SYM)_MMC0_PB_4BIT)
endef
endif
ifeq ($(BR2_PACKAGE_THINGINO_KOPT_MMC0_PB_8BIT),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_MMC0_PB_8BIT
	$(call KCONFIG_ENABLE_OPT,CONFIG_$(KOPT_MMC_SYM)_MMC0_PB_8BIT)
endef
endif
ifeq ($(BR2_PACKAGE_THINGINO_KOPT_MMC1),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_MMC1
	$(call KCONFIG_ENABLE_OPT,CONFIG_$(KOPT_MMC_SYM)_MMC1)
	$(call KCONFIG_SET_OPT,CONFIG_MMC1_MAX_FREQ,24000000)
endef
endif
ifeq ($(BR2_PACKAGE_THINGINO_KOPT_MMC1_PA_4BIT),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_MMC1_PA_4BIT
	$(call KCONFIG_ENABLE_OPT,CONFIG_$(KOPT_MMC_SYM)_MMC1_PA_4BIT)
endef
endif
ifeq ($(BR2_PACKAGE_THINGINO_KOPT_MMC1_PB_4BIT),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_MMC1_PB_4BIT
	$(call KCONFIG_ENABLE_OPT,CONFIG_$(KOPT_MMC_SYM)_MMC1_PB_4BIT)
endef
endif
ifeq ($(BR2_PACKAGE_THINGINO_KOPT_MMC1_PB_8BIT),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_MMC1_PB_8BIT
	$(call KCONFIG_ENABLE_OPT,CONFIG_$(KOPT_MMC_SYM)_MMC1_PB_8BIT)
endef
endif
ifeq ($(BR2_PACKAGE_THINGINO_KOPT_MMC1_PC_4BIT),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_MMC1_PC_4BIT
	$(call KCONFIG_ENABLE_OPT,CONFIG_$(KOPT_MMC_SYM)_MMC1_PC_4BIT)
endef
endif
ifeq ($(BR2_PACKAGE_THINGINO_KOPT_MMC1_PD_4BIT),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_MMC1_PD_4BIT
	$(call KCONFIG_ENABLE_OPT,CONFIG_$(KOPT_MMC_SYM)_MMC1_PD_4BIT)
endef
endif
ifeq ($(BR2_PACKAGE_THINGINO_KOPT_MMC0_BOOT),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_MMC_BOOT
	$(call KCONFIG_ENABLE_OPT,CONFIG_EXT4_FS)
	$(call KCONFIG_ENABLE_OPT,CONFIG_EXT4_USE_FOR_EXT23)
	$(call KCONFIG_ENABLE_OPT,CONFIG_LBDAF)
endef
endif
endif
################ DWC2 #########################
ifeq ($(BR2_PACKAGE_THINGINO_KOPT_DWC2),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_DWC2
	$(call KCONFIG_DISABLE_OPT,CONFIG_HID_GENERIC)
	$(call KCONFIG_DISABLE_OPT,CONFIG_USB_HID)
	$(call KCONFIG_ENABLE_OPT,CONFIG_USB)
	$(call KCONFIG_ENABLE_OPT,CONFIG_USB_ARCH_HAS_HCD)
	$(call KCONFIG_ENABLE_OPT,CONFIG_USB_ARCH_HAS_OHCI)
	$(call KCONFIG_ENABLE_OPT,CONFIG_USB)
	$(call KCONFIG_ENABLE_OPT,CONFIG_USB_COMMON)
	$(call KCONFIG_ENABLE_OPT,CONFIG_USB_SUPPORT)
	# T32-class kernels do not bake CONFIG_USB_DWC2 into *.generic.config the
	# way T31 does, so enable the controller, its DMA buffer mode and the
	# Ingenic INNO PHY here (the PHY must come up or the root port never
	# enables). The USB mode (host / dual-role) is set by the choice below.
	$(call KCONFIG_ENABLE_OPT,CONFIG_USB_DWC2)
	$(call KCONFIG_ENABLE_OPT,CONFIG_USB_DWC2_DMA_BUFFER_MODE)
	$(call KCONFIG_ENABLE_OPT,CONFIG_INGENIC_INNOPHY)
endef
endif
# DWC2_OTG = the camera is the USB host: attach a device to it (e.g. via an
# OTG adapter) - USB-Ethernet, storage, etc. Host-only + the usbnet drivers,
# no gadget/dual-role stack. Dual-role lives in DWC2_DUAL_ROLE below.
ifeq ($(BR2_PACKAGE_THINGINO_KOPT_DWC2_OTG),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_DWC2_OTG
	$(call KCONFIG_DISABLE_OPT,CONFIG_USB_NET_AX88179_178A)
	$(call KCONFIG_DISABLE_OPT,CONFIG_USB_NET_CDC_SUBSET)
	$(call KCONFIG_DISABLE_OPT,CONFIG_USB_NET_NET1080)
	$(call KCONFIG_DISABLE_OPT,CONFIG_USB_NET_ZAURUS)
	$(call KCONFIG_DISABLE_OPT,CONFIG_USB_OTG_WHITELIST)
	$(call KCONFIG_ENABLE_OPT,CONFIG_USB)
	$(call KCONFIG_ENABLE_OPT,CONFIG_USB_DWC2_HOST_ONLY)
	$(call KCONFIG_DISABLE_OPT,CONFIG_USB_DWC2_VERBOSE_VERBOSE)
	$(call KCONFIG_ENABLE_OPT,CONFIG_USB_JZ_DWC2)
	$(call KCONFIG_ENABLE_OPT,CONFIG_USB_SUPPORT)
endef
endif
# DWC2_DUAL_ROLE = the camera itself acts as a USB device (UVC webcam or
# usb-direct NCM) - it plugs INTO a host. Dual-role + the USB gadget stack.
# This is the old DWC2_OTG behaviour, kept for those models only.
ifeq ($(BR2_PACKAGE_THINGINO_KOPT_DWC2_DUAL_ROLE),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_DWC2_DUAL_ROLE
	$(call KCONFIG_DISABLE_OPT,CONFIG_USB_NET_AX88179_178A)
	$(call KCONFIG_DISABLE_OPT,CONFIG_USB_NET_CDC_NCM)
	$(call KCONFIG_DISABLE_OPT,CONFIG_USB_NET_CDC_SUBSET)
	$(call KCONFIG_DISABLE_OPT,CONFIG_USB_NET_NET1080)
	$(call KCONFIG_DISABLE_OPT,CONFIG_USB_NET_ZAURUS)
	$(call KCONFIG_DISABLE_OPT,CONFIG_USB_OTG_WHITELIST)
	$(call KCONFIG_ENABLE_OPT,CONFIG_USB)
	$(call KCONFIG_ENABLE_OPT,CONFIG_USB_DWC2_DUAL_ROLE)
	# The 3.10 gadget code reads these debug switches outside the option's
	# ifdef, so it does not compile without it (they default to off).
	$(call KCONFIG_ENABLE_OPT,CONFIG_USB_DWC2_VERBOSE_VERBOSE)
	$(call KCONFIG_ENABLE_OPT,CONFIG_USB_GADGET)
	$(call KCONFIG_ENABLE_OPT,CONFIG_USB_JZ_DWC2)
	$(call KCONFIG_ENABLE_OPT,CONFIG_USB_OTG)
	$(call KCONFIG_ENABLE_OPT,CONFIG_USB_SUPPORT)
	$(call KCONFIG_SET_OPT,CONFIG_USB_GADGET_STORAGE_NUM_BUFFERS,2)
	$(call KCONFIG_SET_OPT,CONFIG_USB_GADGET_VBUS_DRAW,2)
endef
endif
ifeq ($(BR2_PACKAGE_THINGINO_KOPT_DWC2_WIFI_ONLY),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_DWC2_WIFI
	$(call KCONFIG_ENABLE_OPT,CONFIG_USB)
	$(call KCONFIG_ENABLE_OPT,CONFIG_USB_ARCH_HAS_HCD)
	$(call KCONFIG_ENABLE_OPT,CONFIG_USB_ARCH_HAS_OHCI)
	$(call KCONFIG_ENABLE_OPT,CONFIG_USB)
	$(call KCONFIG_ENABLE_OPT,CONFIG_USB_COMMON)
	$(call KCONFIG_ENABLE_OPT,CONFIG_USB_DWC2_HOST_ONLY)
	$(call KCONFIG_DISABLE_OPT,CONFIG_USB_DWC2_VERBOSE_VERBOSE)
	$(call KCONFIG_ENABLE_OPT,CONFIG_USB_JZ_DWC2)
	$(call KCONFIG_ENABLE_OPT,CONFIG_USB_OTG)
	$(call KCONFIG_ENABLE_OPT,CONFIG_USB_SUPPORT)
endef
endif
################ INPUT #########################
ifeq ($(BR2_PACKAGE_THINGINO_KOPT_INPUT),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_INPUT
	$(call KCONFIG_ENABLE_OPT,CONFIG_INPUT_EVDEV)
	$(call KCONFIG_ENABLE_OPT,CONFIG_INPUT_KEYBOARD)
	$(call KCONFIG_ENABLE_OPT,CONFIG_KEYBOARD_GPIO)
endef
endif
################ SFC ERASE SIZE #########################
ifeq ($(BR2_PACKAGE_THINGINO_KOPT_SFC_ERASE_64K),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_SFC_ERASE_64K
	$(call KCONFIG_DISABLE_OPT,CONFIG_ERASE_SIZE_32K)
	$(call KCONFIG_ENABLE_OPT,CONFIG_ERASE_SIZE_64K)
endef
endif
################ UART #########################
ifeq ($(BR2_PACKAGE_THINGINO_KOPT_UART_UART0),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_UART0
	$(call KCONFIG_ENABLE_OPT,CONFIG_SERIAL_JZ47XX_UART0)
endef
endif

ifeq ($(BR2_PACKAGE_THINGINO_KOPT_UART_UART2),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_UART2
	$(call KCONFIG_ENABLE_OPT,CONFIG_SERIAL_JZ47XX_UART2)
endef
endif

ifeq ($(BR2_PACKAGE_THINGINO_KOPT_SLIP),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_SLIP
	$(call KCONFIG_ENABLE_OPT,CONFIG_SLIP)
	$(call KCONFIG_ENABLE_OPT,CONFIG_SLIP_COMPRESSED)
endef
endif

################ RTC #########################
ifeq ($(BR2_PACKAGE_THINGINO_KOPT_RTC),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_RTC
	$(call KCONFIG_ENABLE_OPT,CONFIG_RTC_CLASS)
	$(call KCONFIG_ENABLE_OPT,CONFIG_RTC_INTF_SYSFS)
	$(call KCONFIG_ENABLE_OPT,CONFIG_RTC_INTF_PROC)
	$(call KCONFIG_ENABLE_OPT,CONFIG_RTC_INTF_DEV)
	$(call KCONFIG_ENABLE_OPT,$(if $(filter y,$(KERNEL_VERSION_4)),CONFIG_RTC_DRV_INGENIC,CONFIG_RTC_DRV_JZ))
endef
endif

ifeq ($(BR2_PACKAGE_THINGINO_KOPT_RTC_I2C),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_RTC_I2C
	$(call KCONFIG_ENABLE_OPT,CONFIG_RTC_DRV_PCF8563)
	$(call KCONFIG_ENABLE_OPT,CONFIG_RTC_DRV_HYM8563)
endef
endif

################ PWM #########################
ifeq ($(KERNEL_VERSION_7),y)
# 7.x has no vendor PWM modules: a profile with PWM gets the kernel's own
# drivers, the TCU one and the PWM block of the T32, T33 and T41.
ifeq ($(BR2_THINGINO_PWM_ENABLE),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_PWM
	$(call KCONFIG_ENABLE_OPT,CONFIG_PWM)
	$(call KCONFIG_ENABLE_OPT,CONFIG_PWM_JZ4740)
	$(call KCONFIG_ENABLE_OPT,CONFIG_PWM_INGENIC_T32)
endef
endif
else ifeq ($(BR2_THINGINO_PWM_ENABLE)$(SOC_FAMILY),yt41)
# The T41's PWM is a block of its own, not the TCU the SDK's PWM modules
# drive (they do not build for it): the 4.4 kernel's driver of that block,
# which takes its channels and their pads at build time. A channel for each
# light the board's thingino.json puts on a PWM pad (t41-pwm-channels.py);
# the driver switches the pad to PWM while the channel is on.
THINGINO_KOPT_T41_PWM_CMD = python3 \
	$(BR2_EXTERNAL_THINGINO_PATH)/package/thingino-kopt/t41-pwm-channels.py \
	$(BR2_EXTERNAL_THINGINO_PATH)/$(CAMERA_SUBDIR)/$(CAMERA)/thingino.json
THINGINO_KOPT_T41_PWM := $(shell $(THINGINO_KOPT_T41_PWM_CMD) 2>/dev/null)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_PWM
	$(THINGINO_KOPT_T41_PWM_CMD) >/dev/null
	$(call KCONFIG_ENABLE_OPT,CONFIG_PWM)
	$(call KCONFIG_ENABLE_OPT,CONFIG_PWM_INGENIC)
	$(foreach o,$(patsubst +%,%,$(filter +%,$(THINGINO_KOPT_T41_PWM))),$(call KCONFIG_ENABLE_OPT,$(o))$(sep))
	$(foreach o,$(patsubst -%,%,$(filter -%,$(THINGINO_KOPT_T41_PWM))),$(call KCONFIG_DISABLE_OPT,$(o))$(sep))
endef
else ifeq ($(BR2_PACKAGE_THINGINO_KOPT_PWM)$(KERNEL_VERSION_4)$(if $(filter t32 t33,$(SOC_FAMILY)),y),yyy)
# The T32's and T33's PWM block; channel 0 comes out on PB30 by default.
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_PWM
	$(call KCONFIG_ENABLE_OPT,CONFIG_PWM)
	$(call KCONFIG_ENABLE_OPT,CONFIG_PWM_INGENIC)
	$(call KCONFIG_ENABLE_OPT,CONFIG_PWM_CHANNEL0_ENABLE)
endef
else ifeq ($(BR2_PACKAGE_THINGINO_KOPT_PWM),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_PWM
	$(call KCONFIG_ENABLE_OPT,CONFIG_MFD_CORE)
	$(call KCONFIG_ENABLE_OPT,CONFIG_MFD_JZ_TCU)
	$(call KCONFIG_ENABLE_OPT,CONFIG_PWM)
endef
endif

################ SPI #########################
ifeq ($(BR2_PACKAGE_THINGINO_KOPT_SPI1_PB2),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_SPI1_PB2
	$(call KCONFIG_ENABLE_OPT,CONFIG_SPI)
	$(call KCONFIG_ENABLE_OPT,CONFIG_JZ_SPI)
	$(call KCONFIG_ENABLE_OPT,CONFIG_JZ_SPI1_PB_2)
endef
endif

################ THERMAL #########################
ifeq ($(BR2_PACKAGE_THINGINO_KOPT_THERMAL),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_THERMAL
	$(call KCONFIG_ENABLE_OPT,CONFIG_IIO)
	$(call KCONFIG_ENABLE_OPT,CONFIG_INGENIC_SADC)
	$(call KCONFIG_ENABLE_OPT,CONFIG_HWMON)
	$(call KCONFIG_ENABLE_OPT,CONFIG_THERMAL)
	$(call KCONFIG_ENABLE_OPT,CONFIG_THERMAL_OF)
	$(call KCONFIG_ENABLE_OPT,CONFIG_THERMAL_HWMON)
	$(call KCONFIG_ENABLE_OPT,CONFIG_GENERIC_ADC_THERMAL)
endef
endif

################ SADC #########################
ifeq ($(BR2_PACKAGE_THINGINO_KOPT_ADC),y)
ifeq ($(KERNEL_VERSION_7),y)
# The SADC is the ingenic-sadc IIO driver; ingenic-sdk's adc-aux module puts
# the vendor /dev/jz_adc_aux_N (ingenic_adc_aux_N) on it.
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_ADC
	$(call KCONFIG_ENABLE_OPT,CONFIG_IIO)
	$(call KCONFIG_ENABLE_OPT,CONFIG_INGENIC_SADC)
endef
else ifeq ($(KERNEL_VERSION_4),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_ADC
	$(call KCONFIG_ENABLE_OPT,CONFIG_MFD_INGENIC_SADC_V13)
	$(call KCONFIG_ENABLE_OPT,CONFIG_MFD_INGENIC_SADC_AUX)
endef
else
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_ADC
	$(call KCONFIG_ENABLE_OPT,CONFIG_MFD_JZ_SADC_V13)
	$(call KCONFIG_ENABLE_OPT,CONFIG_MFD_JZ_SADC_AUX)
endef
endif
endif

ifeq ($(BR2_PACKAGE_THINGINO_KOPT_SPI),y)
# 3.10 trees name the controller JZ_SPI and register one platform device per
# enabled SSI; 4.4 trees take both from the device tree, so only the driver
# is needed there. INGENIC_SPI0 exists on the T32 tree alone. SSI1 stays off on
# 3.10: its pins collide with DMIC and I2C1 and the SDK samples use SSI0.
ifeq ($(KERNEL_VERSION_4),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_SPI
	$(call KCONFIG_ENABLE_OPT,CONFIG_SPI)
	$(call KCONFIG_ENABLE_OPT,CONFIG_SPI_SPIDEV)
	$(call KCONFIG_ENABLE_OPT,CONFIG_INGENIC_SPI)
	$(call KCONFIG_ENABLE_OPT,CONFIG_INGENIC_SPI0)
endef
else
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_SPI
	$(call KCONFIG_ENABLE_OPT,CONFIG_SPI)
	$(call KCONFIG_ENABLE_OPT,CONFIG_SPI_SPIDEV)
	$(call KCONFIG_ENABLE_OPT,CONFIG_JZ_SPI)
	$(call KCONFIG_ENABLE_OPT,CONFIG_JZ_SPI0)
endef
endif
endif

################ WDT #########################
################ I2C #########################
ifeq ($(BR2_PACKAGE_THINGINO_KOPT_I2C_BUS1),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_I2C1
	$(call KCONFIG_ENABLE_OPT,CONFIG_I2C1_V12_JZ)
	$(call KCONFIG_SET_OPT,CONFIG_I2C1_SPEED,100)
endef
endif

ifeq ($(BR2_PACKAGE_THINGINO_KOPT_I2C_BUS1_PB25_PB26),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_I2C1_PB25_PB26
	$(call KCONFIG_ENABLE_OPT,CONFIG_I2C1_PB25_PB26)
endef
endif

ifeq ($(BR2_PACKAGE_THINGINO_KOPT_I2C_BUS1_PA16_PA17),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_I2C1_PA16_PA17
	$(call KCONFIG_ENABLE_OPT,CONFIG_I2C1_PA16_PA17)
endef
endif

ifeq ($(BR2_PACKAGE_THINGINO_KOPT_I2C_BUS2),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_I2C2
	$(call KCONFIG_ENABLE_OPT,CONFIG_I2C2_V12_JZ)
	$(call KCONFIG_SET_OPT,CONFIG_I2C2_SPEED,100)
endef
endif

ifeq ($(BR2_PACKAGE_THINGINO_KOPT_I2C_BUS2_PB20_PB21),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_I2C2_PB20_PB21
	$(call KCONFIG_ENABLE_OPT,CONFIG_I2C2_PB20_PB21)
endef
endif

ifeq ($(BR2_PACKAGE_THINGINO_KOPT_I2C_BUS2_PB27_PB28),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_I2C2_PB27_PB28
	$(call KCONFIG_ENABLE_OPT,CONFIG_I2C2_PB27_PB28)
endef
endif

################ CIFS FS #########################

ifeq ($(BR2_PACKAGE_THINGINO_KOPT_CIFS),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_CIFS
	$(call KCONFIG_ENABLE_OPT,CONFIG_CIFS)
	$(call KCONFIG_ENABLE_OPT,CONFIG_CIFS_SMB2)
endef
endif

################ COMPACTION #########################

ifeq ($(BR2_PACKAGE_THINGINO_KOPT_COMPACTION),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_COMPACTION
	$(call KCONFIG_ENABLE_OPT,CONFIG_MIGRATION)
	$(call KCONFIG_ENABLE_OPT,CONFIG_COMPACTION)
endef
endif

################ GPIO LEDS #########################

ifeq ($(BR2_PACKAGE_THINGINO_KOPT_LEDS),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_LEDS
	$(call KCONFIG_ENABLE_OPT,CONFIG_NEW_LEDS)
	$(call KCONFIG_ENABLE_OPT,CONFIG_LEDS_CLASS)
	$(call KCONFIG_ENABLE_OPT,CONFIG_LEDS_GPIO)
	$(call KCONFIG_ENABLE_OPT,CONFIG_LEDS_TRIGGERS)
	$(call KCONFIG_ENABLE_OPT,CONFIG_LEDS_TRIGGER_TIMER)
endef
endif

################ USB MASS STORAGE ##################

ifeq ($(BR2_PACKAGE_THINGINO_KOPT_USB_MASS_STORAGE),y)
ifeq ($(SOC_FAMILY),a1)
# SCSI and sd stay built in on the A1: its SATA needs them, and the vendor tree
# cannot build ATA modular at all - libata-core.c calls sata_phy_reset(), which
# ahci_ingenic.c defines, so libata.ko would need a symbol from a module that
# depends on it. Only the USB half is modular, out of /etc/modules.d/30-storage.
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_USB_MASS_STORAGE
	$(call KCONFIG_ENABLE_OPT,CONFIG_SCSI)
	$(call KCONFIG_ENABLE_OPT,CONFIG_BLK_DEV_SD)
	$(call KCONFIG_SET_OPT,CONFIG_USB_STORAGE,m)
endef
else ifeq ($(BR2_PACKAGE_THINGINO_SYSTEM_NOVATEK),y)
# The NA51055 vendor config already builds EHCI and usb-storage as modules;
# changing kernel options there breaks the prebuilt HDAL modules' ABI.
# thingino-system lists the modules to load.
else
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_USB_MASS_STORAGE
	$(call KCONFIG_ENABLE_OPT,CONFIG_SCSI)
	$(call KCONFIG_ENABLE_OPT,CONFIG_BLK_DEV_SD)
	$(call KCONFIG_ENABLE_OPT,CONFIG_USB_STORAGE)
endef
endif
endif

################ CRYPTO #########################

# Modules: the NOR kernel partition has no room for the crypto core with the
# algorithms and their test vectors built in.
ifeq ($(BR2_PACKAGE_THINGINO_KOPT_CRYPTO_HW),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_CRYPTO_HW
	$(call KCONFIG_ENABLE_OPT,CONFIG_CRYPTO)
	$(call KCONFIG_ENABLE_OPT,CONFIG_CRYPTO_HW)
	$(call KCONFIG_SET_OPT,CONFIG_CRYPTO_DEV_INGENIC_HASH,m)
	$(call KCONFIG_SET_OPT,CONFIG_CRYPTO_DEV_INGENIC_AES,m)
	$(call KCONFIG_SET_OPT,CONFIG_CRYPTO_DEV_INGENIC_DES,m)
endef
endif

# The 7.4 names; CRYPTO_MANAGER_* no longer exist and enabling them tests nothing.
ifeq ($(BR2_PACKAGE_THINGINO_KOPT_CRYPTO_SELFTESTS),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_CRYPTO_SELFTESTS
	$(call KCONFIG_ENABLE_OPT,CONFIG_EXPERT)
	$(call KCONFIG_ENABLE_OPT,CONFIG_CRYPTO_SELFTESTS)
	$(call KCONFIG_ENABLE_OPT,CONFIG_CRYPTO_SELFTESTS_FULL)
endef
endif

################ EXT2/EXT4 FS #########################

ifeq ($(BR2_PACKAGE_THINGINO_KOPT_EXTFS),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_EXTFS
	$(call KCONFIG_ENABLE_OPT,CONFIG_EXT4_FS)
	$(call KCONFIG_ENABLE_OPT,CONFIG_EXT4_USE_FOR_EXT23)
	$(call KCONFIG_ENABLE_OPT,CONFIG_EXT4_FS_POSIX_ACL)
	$(call KCONFIG_ENABLE_OPT,CONFIG_LBDAF)
endef
endif

ifeq ($(BR2_PACKAGE_THINGINO_KOPT_F2FS),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_F2FS
	$(call KCONFIG_ENABLE_OPT,CONFIG_F2FS_FS)
endef
endif

################ DEVELOPER OPTIONS #########################

ifeq ($(BR2_PACKAGE_THINGINO_KOPT_DEVELOP),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_DEVELOP
	$(call KCONFIG_ENABLE_OPT,CONFIG_SYSCTL_SYSCALL)
	$(call KCONFIG_ENABLE_OPT,CONFIG_KALLSYMS)
	$(call KCONFIG_ENABLE_OPT,CONFIG_KALLSYMS_ALL)
	$(call KCONFIG_ENABLE_OPT,CONFIG_BUG)
	$(call KCONFIG_ENABLE_OPT,CONFIG_ELF_CORE)
	$(call KCONFIG_ENABLE_OPT,CONFIG_ZRAM)
	$(call KCONFIG_ENABLE_OPT,CONFIG_ZRAM_LZ4_COMPRESS)
	$(call KCONFIG_ENABLE_OPT,CONFIG_BLK_DEV_LOOP)
	$(call KCONFIG_SET_OPT,CONFIG_BLK_DEV_LOOP_MIN_COUNT,8)
	$(call KCONFIG_ENABLE_OPT,CONFIG_BLK_DEV_RAM)
	$(call KCONFIG_SET_OPT,CONFIG_BLK_DEV_RAM_COUNT,16)
	$(call KCONFIG_SET_OPT,CONFIG_BLK_DEV_RAM_SIZE,8192)
	$(call KCONFIG_ENABLE_OPT,CONFIG_PROC_KCORE)
	$(call KCONFIG_ENABLE_OPT,CONFIG_HAVE_ARCH_KGDB)

	# Additional Config Options
	$(call KCONFIG_ENABLE_OPT,CONFIG_HAVE_FUNCTION_TRACER)
	$(call KCONFIG_ENABLE_OPT,CONFIG_HAVE_FUNCTION_GRAPH_TRACER)
	$(call KCONFIG_ENABLE_OPT,CONFIG_HAVE_FUNCTION_TRACE_MCOUNT_TEST)
	$(call KCONFIG_ENABLE_OPT,CONFIG_HAVE_DYNAMIC_FTRACE)
	$(call KCONFIG_ENABLE_OPT,CONFIG_HAVE_FTRACE_MCOUNT_RECORD)
	$(call KCONFIG_ENABLE_OPT,CONFIG_HAVE_C_RECORDMCOUNT)
	$(call KCONFIG_ENABLE_OPT,CONFIG_TRACING_SUPPORT)
	$(call KCONFIG_ENABLE_OPT,CONFIG_SWAP)
	$(call KCONFIG_ENABLE_OPT,CONFIG_DEBUG_KERNEL)
	$(call KCONFIG_ENABLE_OPT,CONFIG_DEBUG_FS)
	$(call KCONFIG_ENABLE_OPT,CONFIG_LOCKUP_DETECTOR)
	$(call KCONFIG_ENABLE_OPT,CONFIG_LOCKDEP_SUPPORT)
	$(call KCONFIG_ENABLE_OPT,CONFIG_STACKTRACE_SUPPORT)
	$(call KCONFIG_ENABLE_OPT,CONFIG_HAVE_KPROBES)
	$(call KCONFIG_ENABLE_OPT,CONFIG_HAVE_KRETPROBES)
	$(call KCONFIG_ENABLE_OPT,CONFIG_SYS_SUPPORTS_HOTPLUG_CPU)
	$(call KCONFIG_ENABLE_OPT,CONFIG_HARDWARE_WATCHPOINTS)
	$(call KCONFIG_ENABLE_OPT,CONFIG_CGROUPS)
	$(call KCONFIG_ENABLE_OPT,CONFIG_CGROUP_DEBUG)
	$(call KCONFIG_ENABLE_OPT,CONFIG_CGROUP_FREEZER)
	$(call KCONFIG_ENABLE_OPT,CONFIG_CGROUP_CPUACCT)
	$(call KCONFIG_ENABLE_OPT,CONFIG_RESOURCE_COUNTERS)
	$(call KCONFIG_ENABLE_OPT,CONFIG_CGROUP_SCHED)
	$(call KCONFIG_ENABLE_OPT,CONFIG_FAIR_GROUP_SCHED)
	$(call KCONFIG_ENABLE_OPT,CONFIG_RT_GROUP_SCHED)
	$(call KCONFIG_ENABLE_OPT,CONFIG_HAVE_PERF_EVENTS)
	$(call KCONFIG_ENABLE_OPT,CONFIG_PERF_USE_VMALLOC)
	$(call KCONFIG_ENABLE_OPT,CONFIG_FREEZER)
	$(call KCONFIG_ENABLE_OPT,CONFIG_COREDUMP)
	$(call KCONFIG_ENABLE_OPT,CONFIG_ARCH_HIBERNATION_POSSIBLE)
	$(call KCONFIG_ENABLE_OPT,CONFIG_ARCH_SUSPEND_POSSIBLE)
	$(call KCONFIG_ENABLE_OPT,CONFIG_HAVE_DEBUG_KMEMLEAK)
	$(call KCONFIG_ENABLE_OPT,CONFIG_HAVE_OPROFILE)
	$(call KCONFIG_ENABLE_OPT,CONFIG_TRACEPOINTS)
	$(call KCONFIG_ENABLE_OPT,CONFIG_HOTPLUG)
	$(call KCONFIG_ENABLE_OPT,CONFIG_HAS_WAKELOCK)
	$(call KCONFIG_ENABLE_OPT,CONFIG_WAKELOCK)
	$(call KCONFIG_ENABLE_OPT,CONFIG_BRIDGE)
	$(call KCONFIG_ENABLE_OPT,CONFIG_BRIDGE_IGMP_SNOOPING)
	$(call KCONFIG_ENABLE_OPT,CONFIG_NET_ACTIVITY_STATS)
	$(call KCONFIG_ENABLE_OPT,CONFIG_NETWORK_PHY_TIMESTAMPING)
	$(call KCONFIG_ENABLE_OPT,CONFIG_HAVE_NET_DSA)
	$(call KCONFIG_ENABLE_OPT,CONFIG_XFRM_ALGO)
	$(call KCONFIG_ENABLE_OPT,CONFIG_TRACE_IRQFLAGS_SUPPORT)
	$(call KCONFIG_ENABLE_OPT,CONFIG_ENABLE_WARN_DEPRECATED)
	$(call KCONFIG_ENABLE_OPT,CONFIG_NEED_PER_CPU_KM)
	$(call KCONFIG_ENABLE_OPT,CONFIG_SECCOMP)
	$(call KCONFIG_ENABLE_OPT,CONFIG_DYNAMIC_DEBUG)
	$(call KCONFIG_ENABLE_OPT,CONFIG_PRINTK_TIME)
	$(call KCONFIG_ENABLE_OPT,CONFIG_RCU_CPU_STALL_VERBOSE)
	$(call KCONFIG_SET_OPT,CONFIG_RCU_CPU_STALL_TIMEOUT,60)
	$(call KCONFIG_ENABLE_OPT,CONFIG_EARLY_PRINTK)
	$(call KCONFIG_ENABLE_OPT,CONFIG_HAVE_IDE)
endef
endif

################ GADGET_SERIAL #########################

ifeq ($(BR2_PACKAGE_THINGINO_KOPT_GADGET_SERIAL),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_GADGET_SERIAL
	$(call KCONFIG_SET_OPT,CONFIG_USB_G_SERIAL,m)
endef
endif

################ GADGET_WEBCAM #########################

ifeq ($(BR2_PACKAGE_THINGINO_KOPT_GADGET_WEBCAM),y)
ifneq ($(KERNEL_VERSION_7),y)
# T10 and T20 (3.10 vendor trees) die in early boot when the V4L2 stack is
# flipped to modules - keep it builtin there and only add the webcam gadget.
ifeq ($(filter t10 t20,$(SOC_FAMILY)),)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_GADGET_WEBCAM
	$(call KCONFIG_SET_OPT,CONFIG_MEDIA_SUPPORT,m)
	$(call KCONFIG_SET_OPT,CONFIG_VIDEO_DEV,m)
	$(call KCONFIG_SET_OPT,CONFIG_VIDEO_V4L2,m)
	$(call KCONFIG_SET_OPT,CONFIG_VIDEOBUF2_CORE,m)
	$(call KCONFIG_SET_OPT,CONFIG_VIDEOBUF2_MEMOPS,m)
	$(call KCONFIG_SET_OPT,CONFIG_VIDEOBUF2_VMALLOC,m)
	$(call KCONFIG_SET_OPT,CONFIG_USB_G_WEBCAM,m)
endef
else
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_GADGET_WEBCAM
	$(call KCONFIG_ENABLE_OPT,CONFIG_VIDEOBUF2_VMALLOC)
	$(call KCONFIG_SET_OPT,CONFIG_USB_G_WEBCAM,m)
endef
endif
endif
# 7.x: the UVC function needs the V4L2 core; the camera-only media filter
# keeps the rest of the media tree off. The gadget is a configfs one (the
# webcam init script builds it): g_webcam has neither 1080p nor H.264.
ifeq ($(KERNEL_VERSION_7),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_GADGET_WEBCAM
	$(call KCONFIG_SET_OPT,CONFIG_MEDIA_SUPPORT,m)
	$(call KCONFIG_ENABLE_OPT,CONFIG_MEDIA_SUPPORT_FILTER)
	$(call KCONFIG_ENABLE_OPT,CONFIG_MEDIA_CAMERA_SUPPORT)
	$(call KCONFIG_SET_OPT,CONFIG_VIDEO_DEV,m)
	$(call KCONFIG_DISABLE_OPT,CONFIG_USB_G_WEBCAM)
	$(call KCONFIG_ENABLE_OPT,CONFIG_CONFIGFS_FS)
	$(call KCONFIG_SET_OPT,CONFIG_USB_CONFIGFS,m)
	$(call KCONFIG_ENABLE_OPT,CONFIG_USB_CONFIGFS_F_UVC)
	$(call KCONFIG_ENABLE_OPT,CONFIG_USB_CONFIGFS_ACM)
	$(call KCONFIG_ENABLE_OPT,CONFIG_SOUND)
	$(call KCONFIG_ENABLE_OPT,CONFIG_SND)
	$(call KCONFIG_ENABLE_OPT,CONFIG_USB_CONFIGFS_F_UAC1)
endef
endif
endif

################### AUDIO #############################

ifeq ($(BR2_PACKAGE_THINGINO_KOPT_DMIC),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_AUDIO_DMIC
	$(call KCONFIG_ENABLE_OPT,CONFIG_JZ_TS_DMIC)
endef
endif

ifeq ($(BR2_PACKAGE_THINGINO_KOPT_NVT_AUDIO),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_NVT_AUDIO
	$(call KCONFIG_SET_OPT,CONFIG_SOUND,m)
	$(call KCONFIG_SET_OPT,CONFIG_SND,m)
	$(call KCONFIG_SET_OPT,CONFIG_SND_TIMER,m)
	$(call KCONFIG_SET_OPT,CONFIG_SND_PCM,m)
	$(call KCONFIG_SET_OPT,CONFIG_SND_SOC,m)
	$(call KCONFIG_SET_OPT,CONFIG_SND_SOC_NVT,m)
	$(call KCONFIG_DISABLE_OPT,CONFIG_SND_SOC_XMOS)
endef
# Load order: the machine driver binds the cards, so it comes last.
define THINGINO_KOPT_INSTALL_TARGET_CMDS_NVT_AUDIO
	mkdir -p $(TARGET_DIR)/etc/modules.d
	printf '%s\n' snd-soc-nvt-plat-r snd-soc-nvt-plat-p \
		snd-soc-nvt-embd-r snd-soc-nvt-embd-p snd-soc-nvt \
		> $(TARGET_DIR)/etc/modules.d/35-nvt-audio
endef
endif

ifeq ($(BR2_PACKAGE_THINGINO_KOPT_I2C_DEV),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_I2C_DEV
	$(call KCONFIG_ENABLE_OPT,CONFIG_I2C_CHARDEV)
endef
endif

ifeq ($(BR2_PACKAGE_THINGINO_KOPT_AF_ALG_HASH),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_AF_ALG_HASH
	$(call KCONFIG_ENABLE_OPT,CONFIG_CRYPTO_USER_API_HASH)
endef
endif

ifeq ($(BR2_PACKAGE_THINGINO_KOPT_ZRAM),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_ZRAM
	$(call KCONFIG_ENABLE_OPT,CONFIG_SWAP)
	$(call KCONFIG_ENABLE_OPT,CONFIG_ZSMALLOC)
	$(call KCONFIG_ENABLE_OPT,CONFIG_ZRAM)
	$(call KCONFIG_ENABLE_OPT,CONFIG_CRYPTO_LZ4)
endef
endif

ifeq ($(BR2_PACKAGE_THINGINO_KOPT_NVT_THERMAL),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_NVT_THERMAL
	$(call KCONFIG_SET_OPT,CONFIG_IIO,m)
	$(call KCONFIG_SET_OPT,CONFIG_NVT_ADC,m)
endef
# No critical trip: a dashcam die runs past 110 C in normal use.
define THINGINO_KOPT_INSTALL_TARGET_CMDS_NVT_THERMAL
	mkdir -p $(TARGET_DIR)/etc/modules.d
	echo "nvt_adc crit_temp=0" > $(TARGET_DIR)/etc/modules.d/36-nvt-adc
endef
endif

################### NVT_WATCHDOG ######################
ifeq ($(BR2_PACKAGE_THINGINO_KOPT_NVT_WATCHDOG),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_NVT_WATCHDOG
	$(call KCONFIG_ENABLE_OPT,CONFIG_WATCHDOG)
	$(call KCONFIG_ENABLE_OPT,CONFIG_WATCHDOG_CORE)
	$(call KCONFIG_SET_OPT,CONFIG_NA51055_WATCHDOG,y)
endef
endif

################### NVT_HASH ##########################
ifeq ($(BR2_PACKAGE_THINGINO_KOPT_NVT_HASH),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_NVT_HASH
	$(call KCONFIG_SET_OPT,CONFIG_CRYPTO_DEV_NVT_IVOT_NA51055_HASH,m)
endef
define THINGINO_KOPT_INSTALL_TARGET_CMDS_NVT_HASH
	mkdir -p $(TARGET_DIR)/etc/modules.d
	echo na51055_hash > $(TARGET_DIR)/etc/modules.d/37-nvt-hash
endef
endif

################### PSTORE_RAM ########################
ifeq ($(BR2_PACKAGE_THINGINO_KOPT_PSTORE_RAM),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_PSTORE_RAM
	$(call KCONFIG_ENABLE_OPT,CONFIG_PSTORE)
	$(call KCONFIG_ENABLE_OPT,CONFIG_PSTORE_RAM)
	$(call KCONFIG_ENABLE_OPT,CONFIG_PSTORE_CONSOLE)
	$(call KCONFIG_ENABLE_OPT,CONFIG_PSTORE_PMSG)
endef
endif

################### IPV6 ##############################
ifeq ($(BR2_PACKAGE_THINGINO_KOPT_IPV6),y)
# ip6tables is not here - it needs the netfilter core, which no base config
# carries, so enabling it from this option only produced modules that nothing
# could load. It lives with the NETFILTER option below.
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_IPV6
	$(call KCONFIG_ENABLE_OPT,CONFIG_IPV6)
	$(call KCONFIG_ENABLE_OPT,CONFIG_IPV6_PRIVACY)
	$(call KCONFIG_ENABLE_OPT,CONFIG_IPV6_ROUTER_PREF)
	$(call KCONFIG_ENABLE_OPT,CONFIG_IPV6_ROUTE_INFO)
	$(call KCONFIG_ENABLE_OPT,CONFIG_IPV6_OPTIMISTIC_DAD)
	$(call KCONFIG_SET_OPT,CONFIG_IPV6_SIT,m)
	$(call KCONFIG_ENABLE_OPT,CONFIG_IPV6_NDISC_NODETYPE)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_IPV6_ROUTING)
endef
# Policy routing, source routing and multicast routing: a camera routes
# nothing, and on 7.4 they cost 14 KB of the kernel partition.
ifneq ($(KERNEL_VERSION_7),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_IPV6_ROUTING
	$(call KCONFIG_ENABLE_OPT,CONFIG_IPV6_MULTIPLE_TABLES)
	$(call KCONFIG_ENABLE_OPT,CONFIG_IPV6_SUBTREES)
	$(call KCONFIG_ENABLE_OPT,CONFIG_IPV6_MROUTE)
endef
endif
define THINGINO_KOPT_INSTALL_TARGET_CMDS_IPV6
	$(INSTALL) -D -m 0755 $(THINGINO_KOPT_PKGDIR)/files/dhcpv6.script $(TARGET_DIR)/usr/lib/netifd/dhcpv6.script
	$(INSTALL) -D -m 0755 $(THINGINO_KOPT_PKGDIR)/files/odhcp6c $(TARGET_DIR)/etc/network/if-up.d/odhcp6c
	mkdir -p $(TARGET_DIR)/etc/network/if-down.d
	ln -sf ../if-up.d/odhcp6c $(TARGET_DIR)/etc/network/if-down.d/odhcp6c
	cat $(THINGINO_KOPT_PKGDIR)/files/hosts.ipv6 >> $(TARGET_DIR)/etc/hosts
endef
endif

################### NETFILTER #########################
ifeq ($(BR2_PACKAGE_THINGINO_KOPT_NETFILTER),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_NETFILTER
	$(call KCONFIG_ENABLE_OPT,CONFIG_IP_ADVANCED_ROUTER)
	$(call KCONFIG_ENABLE_OPT,CONFIG_NETFILTER)
	$(call KCONFIG_ENABLE_OPT,CONFIG_NETFILTER_ADVANCED)
	$(call KCONFIG_SET_OPT,CONFIG_NF_CONNTRACK,m)
	$(call KCONFIG_ENABLE_OPT,CONFIG_NF_CONNTRACK_PROCFS)
	$(call KCONFIG_SET_OPT,CONFIG_NETFILTER_XTABLES,m)
	$(call KCONFIG_SET_OPT,CONFIG_NETFILTER_XT_MARK,m)
	$(call KCONFIG_SET_OPT,CONFIG_NETFILTER_XT_TARGET_LOG,m)
	$(call KCONFIG_SET_OPT,CONFIG_NETFILTER_XT_TARGET_TCPMSS,m)
	$(call KCONFIG_SET_OPT,CONFIG_NETFILTER_XT_MATCH_STATE,m)
	$(call KCONFIG_SET_OPT,CONFIG_NF_DEFRAG_IPV4,m)
	$(call KCONFIG_SET_OPT,CONFIG_NF_CONNTRACK_IPV4,m)
	$(call KCONFIG_ENABLE_OPT,CONFIG_NF_CONNTRACK_PROC_COMPAT)
	$(call KCONFIG_SET_OPT,CONFIG_IP_NF_IPTABLES,m)
	$(call KCONFIG_SET_OPT,CONFIG_IP_NF_FILTER,m)
	$(call KCONFIG_SET_OPT,CONFIG_IP_NF_TARGET_REJECT,m)
	$(call KCONFIG_SET_OPT,CONFIG_IP_NF_MANGLE,m)
	$(call KCONFIG_SET_OPT,CONFIG_DNS_RESOLVER,m)
endef
define THINGINO_KOPT_INSTALL_TARGET_CMDS_NETFILTER
	cat $(THINGINO_KOPT_PKGDIR)/files/sysctl.netfilter >> $(TARGET_DIR)/etc/sysctl.conf
endef

# ip6tables needs both the netfilter core (above) and IPv6.
ifeq ($(BR2_PACKAGE_THINGINO_KOPT_IPV6),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_NETFILTER6
	$(call KCONFIG_SET_OPT,CONFIG_IP6_NF_IPTABLES,m)
	$(call KCONFIG_SET_OPT,CONFIG_IP6_NF_FILTER,m)
	$(call KCONFIG_SET_OPT,CONFIG_IP6_NF_TARGET_REJECT,m)
	$(call KCONFIG_SET_OPT,CONFIG_IP6_NF_MANGLE,m)
endef
endif
endif

################ WIREGUARD UDP TUNNEL #########################

# wireguard needs udp_tunnel_xmit_skb() and friends, which live in
# CONFIG_NET_UDP_TUNNEL. That symbol has no prompt, so buildroot's
# wireguard-linux-compat reaches it by enabling NET_FOU, the one visible
# selector - and NET_FOU also selects XFRM, which is a bool and so lands
# built in. wireguard's source references neither fou nor xfrm; it just
# needs the four udp_tunnel symbols. Take the dependency through VXLAN
# instead, the cheapest selector that does not drag XFRM in, and the whole
# IPsec framework leaves every image. br2-external fixups are applied after
# buildroot's, so this wins over the package.
#
# 4.4 only. On 3.10 there is no include/net/udp_tunnel.h, so wireguard builds
# its own bundled udp_tunnel shim and needs none of this; enabling VXLAN there
# would only add a module nothing loads.
ifeq ($(BR2_PACKAGE_WIREGUARD_LINUX_COMPAT)$(KERNEL_VERSION_4),yy)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_WIREGUARD_UDP_TUNNEL
	$(call KCONFIG_DISABLE_OPT,CONFIG_NET_FOU)
	$(call KCONFIG_SET_OPT,CONFIG_VXLAN,m)
endef
endif

################ V4L2 SENSOR #########################

# BR2_SENSOR_1_V4L2: the sensor's mainline driver, as a module, and the media
# core it sits on. The driver is CONFIG_VIDEO_<MODEL>; the sensor node is
# injected into the device tree by inject-kernel-dt.sh. The filter keeps the
# other media classes (TV, radio, SDR, platform and bus drivers: a few hundred
# modules and 0.7 MB of rootfs) at their off state.
# sensors that share a kernel driver with a sibling chip: model = driver
V4L2_DRIVER_sc3338 = sc3336
V4L2_DRIVER_imx307 = imx290
V4L2_DRIVER_imx327 = imx290
# the unit of those drivers' gain control, in 0.01 dB (the shim reads Q10 otherwise)
V4L2_GAIN_DB_imx307 = 30
V4L2_GAIN_DB_imx327 = 30
# 12-bit frames with the 12 optical black lines ahead of the image, in the CSI mode the ISP names SONY
V4L2_SHIM_imx307 = mbus_code=12306 mipi_sony=1 mipi_ob=12
V4L2_SHIM_imx327 = $(V4L2_SHIM_imx307)
# The jxh63p vendor driver turns the CSI adaptive settle time off; with it on the VIC counts a line and frame size error on every frame
V4L2_SHIM_jxh63p = mipi_settle_adapt=0

ifeq ($(BR2_SENSOR_1_V4L2),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_V4L2_SENSOR
	$(call KCONFIG_ENABLE_OPT,CONFIG_MEDIA_SUPPORT)
	$(call KCONFIG_ENABLE_OPT,CONFIG_MEDIA_SUPPORT_FILTER)
	$(call KCONFIG_DISABLE_OPT,CONFIG_MEDIA_ANALOG_TV_SUPPORT)
	$(call KCONFIG_DISABLE_OPT,CONFIG_MEDIA_DIGITAL_TV_SUPPORT)
	$(call KCONFIG_DISABLE_OPT,CONFIG_MEDIA_RADIO_SUPPORT)
	$(call KCONFIG_DISABLE_OPT,CONFIG_MEDIA_SDR_SUPPORT)
	$(call KCONFIG_DISABLE_OPT,CONFIG_MEDIA_PLATFORM_SUPPORT)
	$(call KCONFIG_DISABLE_OPT,CONFIG_MEDIA_TEST_SUPPORT)
	$(call KCONFIG_DISABLE_OPT,CONFIG_MEDIA_PCI_SUPPORT)
	$(call KCONFIG_DISABLE_OPT,CONFIG_MEDIA_USB_SUPPORT)
	$(call KCONFIG_ENABLE_OPT,CONFIG_MEDIA_CAMERA_SUPPORT)
	$(call KCONFIG_ENABLE_OPT,CONFIG_MEDIA_CONTROLLER)
	$(call KCONFIG_ENABLE_OPT,CONFIG_VIDEO_V4L2_SUBDEV_API)
	$(call KCONFIG_ENABLE_OPT,CONFIG_VIDEO_CAMERA_SENSOR)
	$(call KCONFIG_SET_OPT,CONFIG_VIDEO_$(call UPPERCASE,$(or $(V4L2_DRIVER_$(SENSOR_1_MODEL)),$(SENSOR_1_MODEL))),m)
	$(if $(BR2_SENSOR_2_V4L2),$(call KCONFIG_SET_OPT,CONFIG_VIDEO_$(call UPPERCASE,$(patsubst %s1,%,$(SENSOR_2_MODEL))),m))
endef
endif

################ NO USB #########################

# 7.x image with nothing that needs USB: the controller and its PHY are
# disabled in the device tree (inject-kernel-dt.sh, from the same variable)
# and the stack is not built, so no USB module is installed and nothing
# probes or autoloads. The users are the profile's own choices: DWC2 in any
# mode, a USB Wi-Fi radio (the interface wifi.mk records for the driver),
# usbnet, the gadgets, mass storage and the Wyze accessories' USB serial.
# Deferred, because WIFI_INTERFACE is set by a package parsed after this one.
THINGINO_USES_USB = $(strip \
	$(filter y,$(BR2_PACKAGE_THINGINO_KOPT_DWC2) \
		$(BR2_PACKAGE_USBNET) \
		$(BR2_PACKAGE_THINGINO_KOPT_GADGET_SERIAL) \
		$(BR2_PACKAGE_THINGINO_KOPT_GADGET_WEBCAM) \
		$(BR2_PACKAGE_THINGINO_KOPT_USB_MASS_STORAGE) \
		$(BR2_PACKAGE_WYZE_ACCESSORY)) \
	$(if $(filter y,$(BR2_PACKAGE_WIFI)),$(filter usb,$(WIFI_INTERFACE))))

ifeq ($(KERNEL_VERSION_7),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_NO_USB
	$(if $(THINGINO_USES_USB),,$(call KCONFIG_DISABLE_OPT,CONFIG_USB_DWC2))
	$(if $(THINGINO_USES_USB),,$(call KCONFIG_DISABLE_OPT,CONFIG_PHY_INGENIC_USB))
	$(if $(THINGINO_USES_USB),,$(call KCONFIG_DISABLE_OPT,CONFIG_USB_ROLE_SWITCH))
	$(if $(THINGINO_USES_USB),,$(call KCONFIG_DISABLE_OPT,CONFIG_USB))
endef
endif

################ EXFAT #########################
# 3.10 and 4.4 take exfat from exfat-nofuse. 7.4 has the driver in the tree;
# cards of 64 GB and more come formatted as exFAT. Modular like vfat: S09mmc
# loads it before a card can be automounted.
ifeq ($(KERNEL_VERSION_7)$(BR2_THINGINO_SDCARD),yy)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_EXFAT
	$(call KCONFIG_SET_OPT,CONFIG_EXFAT_FS,m)
	$(call KCONFIG_SET_OPT,CONFIG_EXFAT_DEFAULT_IOCHARSET,"utf8")
endef
endif

################ NO ETHERNET #########################

# 7.4 builds the on-chip MAC into every SoC's generic config. A board without
# an Ethernet port never binds it (its device tree node is left disabled), and
# stmmac pulls in phylib, devlink, page_pool and the ethtool netlink code:
# 90 to 94 KB of the compressed uImage, 120 to 125 KB with ethtool netlink.
ifeq ($(KERNEL_VERSION_7),y)
ifneq ($(BR2_ETHERNET),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_NO_ETHERNET
	$(call KCONFIG_DISABLE_OPT,CONFIG_STMMAC_ETH)
	$(call KCONFIG_DISABLE_OPT,CONFIG_ETHTOOL_NETLINK)
endef
endif
endif

################ SMALL RAM #########################

# 7.4 with 64 MB of RAM or less. A smaller log buffer or port table size from
# a profile's kernel.fragment stays.
THINGINO_KOPT_SMALL_RAM := $(if $(filter y,$(KERNEL_VERSION_7)),$(shell test $(or $(SOC_RAM_MB),999) -le 64 && echo y))

ifeq ($(THINGINO_KOPT_SMALL_RAM),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_SMALL_RAM
	$(call KCONFIG_ENABLE_OPT,CONFIG_SLUB_TINY)
	$(call KCONFIG_SET_OPT,CONFIG_ZSMALLOC_CHAIN_SIZE,4)
	$(call KCONFIG_DISABLE_OPT,CONFIG_SQUASHFS_FILE_CACHE)
	$(call KCONFIG_ENABLE_OPT,CONFIG_SQUASHFS_FILE_DIRECT)
	$(Q)grep -qxE 'CONFIG_INET_TABLE_PERTURB_ORDER=[0-9]' $(@D)/.config || { $(call KCONFIG_MUNGE_DOT_CONFIG,CONFIG_INET_TABLE_PERTURB_ORDER,CONFIG_INET_TABLE_PERTURB_ORDER=10); }
	$(Q)grep -qxE 'CONFIG_LOG_BUF_SHIFT=1[0-4]' $(@D)/.config || { $(call KCONFIG_MUNGE_DOT_CONFIG,CONFIG_LOG_BUF_SHIFT,CONFIG_LOG_BUF_SHIFT=15); }
	$(call KCONFIG_DISABLE_OPT,CONFIG_DYNAMIC_DEBUG)
endef
endif

# The 7.4 config enables both SIMD units on every SoC and each one adds register
# state to every task (MXU2 0.5 KiB, MXU3 2.3 KiB). MXU3 is an XBurst2 unit;
# MXU2 is an XBurst1 one that the T21 and T23 do not have.
ifeq ($(KERNEL_VERSION_7),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_MXU
	$(if $(filter t21 t23 t40 t41 a1,$(SOC_FAMILY)),$(call KCONFIG_DISABLE_OPT,CONFIG_INGENIC_XBURST_MXU2))
	$(if $(filter-out t40 t41 a1,$(SOC_FAMILY)),$(call KCONFIG_DISABLE_OPT,CONFIG_INGENIC_XBURST_MXU3))
endef
endif

####################################################
#This is required for BR to successfully concatenate the kernel options when used with modules
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_JZ_MAC_V12)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_JZ_MAC_V13)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_JZ_MAC_INTERNAL_PHY)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_MAC_4_4)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_MMC)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_MMC0)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_MMC1)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_MMC0_1BIT)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_MMC0_PB_4BIT)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_MMC0_PB_8BIT)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_MMC1_PA_4BIT)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_MMC1_PB_4BIT)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_MMC1_PB_8BIT)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_MMC1_PC_4BIT)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_MMC1_PD_4BIT)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_EXFAT)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_DWC2)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_DWC2_OTG)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_DWC2_DUAL_ROLE)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_DWC2_WIFI)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_INPUT)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_SFC_ERASE_64K)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_RTC)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_RTC_I2C)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_SPI)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_PWM)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_SPI1_PB2)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_MXU)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_UART0)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_UART2)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_SLIP)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_CIFS)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_LEDS)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_COMPACTION)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_ADC)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_THERMAL)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_DEVELOP)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_GADGET_SERIAL)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_GADGET_WEBCAM)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_IPV6)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_NETFILTER)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_NETFILTER6)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_I2C1)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_I2C1_PB25_PB26)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_I2C1_PA16_PA17)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_I2C2)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_I2C2_PB20_PB21)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_I2C2_PB27_PB28)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_USB_MASS_STORAGE)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_EXTFS)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_CRYPTO_HW)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_CRYPTO_SELFTESTS)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_MMC_BOOT)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_JZ_MAC_CLK)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_AUDIO_DMIC)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_NVT_AUDIO)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_I2C_DEV)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_F2FS)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_NVT_THERMAL)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_NVT_WATCHDOG)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_PSTORE_RAM)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_NVT_HASH)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_AF_ALG_HASH)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_ZRAM)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_WIREGUARD_UDP_TUNNEL)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_NO_ETHERNET)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_V4L2_SENSOR)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_NO_USB)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_SMALL_RAM)
endef

define THINGINO_KOPT_INSTALL_TARGET_CMDS
	$(THINGINO_KOPT_INSTALL_TARGET_CMDS_IPV6)
	$(THINGINO_KOPT_INSTALL_TARGET_CMDS_NVT_AUDIO)
	$(THINGINO_KOPT_INSTALL_TARGET_CMDS_NVT_THERMAL)
	$(THINGINO_KOPT_INSTALL_TARGET_CMDS_NVT_HASH)
	$(THINGINO_KOPT_INSTALL_TARGET_CMDS_NETFILTER)
endef

# The SLIP line discipline is attached from userspace; busybox carries the
# applet only when the kopt asks for it. The same for hwclock, with which
# timectl writes a manually set time to an I2C clock chip (7.x).
define THINGINO_KOPT_BUSYBOX_CONFIG_FIXUPS
	$(if $(filter y,$(BR2_PACKAGE_THINGINO_KOPT_SLIP)),$(call KCONFIG_ENABLE_OPT,CONFIG_SLATTACH))
	$(if $(filter yy,$(BR2_PACKAGE_THINGINO_KOPT_RTC_I2C)$(KERNEL_VERSION_7)),$(call KCONFIG_ENABLE_OPT,CONFIG_HWCLOCK))
endef

$(eval $(generic-package))
