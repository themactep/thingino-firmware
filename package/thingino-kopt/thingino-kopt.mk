# This is a configuration-only package that doesn't download source
THINGINO_KOPT_SOURCE =

################ CMDLINE (vendor boot loader) ####
KOPT_CMDLINE = $(call qstrip,$(BR2_PACKAGE_THINGINO_KOPT_CMDLINE))
# Passed by reference: the command line contains commas (mtdparts), which
# would split the $(call) arguments if written out literally.
KOPT_CMDLINE_QUOTED = "$(KOPT_CMDLINE)"
ifneq ($(KOPT_CMDLINE),)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_CMDLINE
	$(call KCONFIG_ENABLE_OPT,CONFIG_CMDLINE_BOOL)
	$(call KCONFIG_SET_OPT,CONFIG_CMDLINE,$(KOPT_CMDLINE_QUOTED))
	$(call KCONFIG_ENABLE_OPT,CONFIG_CMDLINE_OVERRIDE)
endef
endif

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

# T32 (PRJ007): no GPIO PHY hard reset. The SDK defconfig pulses PB26 (Goat
# board.h); the vendor kernel's jz_mii_bus_probe (PRJ007 module, 0x8027f1a4)
# and the thingino U-Boot do not touch a reset line (openimp #849).
ifeq ($(SOC_FAMILY),t32)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_JZ_PHY_RESET
	$(call KCONFIG_DISABLE_OPT,CONFIG_JZGPIO_PHY_RESET)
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
ifeq ($(BR2_PACKAGE_THINGINO_KOPT_MMC),y)

# Which MSC driver this SoC and kernel pair uses:
#   jz4740-mmc    7.x mainline T31 - DT driven, one driver for msc0/msc1
#   ingenic-mmc   5.15 (T31 vendor SDK) - mainline-style Ingenic MSC
#   jzmmc         XBurst1 on 3.10/4.4, everything except t32
#   sdhci-jz      t32 (PRJ007) on 3.10 - jzmmc_v12 does not list SOC_PRJ007 in
#                 its depends, so JZMMC_V12* values are dropped by kconfig there
#   sdhci-ingenic XBurst2 always, and t32 on 4.4 - device-tree driven, so the
#                 per-controller and pin fixups below do not apply at all
#
# KERNEL_VERSION_4 is a tristate-style "y"/"n" string, never empty, so it has to
# be compared rather than concatenated.
ifeq ($(KERNEL_VERSION_7),y)
KOPT_MMC_DRIVER = jz4740-mmc
else ifeq ($(KERNEL_VERSION_5),y)
KOPT_MMC_DRIVER = ingenic-mmc
else ifeq ($(SOC_FAMILY),t32)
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
else ifeq ($(KOPT_MMC_DRIVER),ingenic-mmc)
KOPT_MMC_SYM = INGENIC_MMC
else ifeq ($(KOPT_MMC_DRIVER),jz4740-mmc)
KOPT_MMC_SYM = MMC_JZ4740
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
else ifeq ($(KOPT_MMC_DRIVER),ingenic-mmc)
# 5.15 T31: mainline-style Ingenic MSC. Keep the controller built in - the SD
# slot and any SDIO wifi part both want it up before userspace.
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_MMC_HOST
	$(call KCONFIG_ENABLE_OPT,CONFIG_MMC)
	$(call KCONFIG_ENABLE_OPT,CONFIG_MMC_BLOCK)
	$(call KCONFIG_ENABLE_OPT,CONFIG_INGENIC_MMC)
endef
# A card slot is expected to mount FAT32; modular like the rest of the stack.
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_MMC_FS
	$(call KCONFIG_SET_OPT,CONFIG_FAT_FS,m)
	$(call KCONFIG_SET_OPT,CONFIG_VFAT_FS,m)
	$(call KCONFIG_SET_OPT,CONFIG_FAT_DEFAULT_CODEPAGE,437)
	$(call KCONFIG_SET_OPT,CONFIG_FAT_DEFAULT_IOCHARSET,"iso8859-1")
endef
else ifeq ($(KOPT_MMC_DRIVER),jz4740-mmc)
# 7.x mainline: one jz4740-mmc driver binds both msc0 (SD slot) and msc1
# (SDIO WiFi) from the device tree; there are no per-controller Kconfig
# symbols to toggle.
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_MMC_HOST
	$(call KCONFIG_ENABLE_OPT,CONFIG_MMC)
	$(call KCONFIG_ENABLE_OPT,CONFIG_MMC_BLOCK)
	$(call KCONFIG_ENABLE_OPT,CONFIG_MMC_JZ4740)
endef
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_MMC_FS
	$(call KCONFIG_SET_OPT,CONFIG_FAT_FS,m)
	$(call KCONFIG_SET_OPT,CONFIG_VFAT_FS,m)
	$(call KCONFIG_SET_OPT,CONFIG_FAT_DEFAULT_CODEPAGE,437)
	$(call KCONFIG_SET_OPT,CONFIG_FAT_DEFAULT_IOCHARSET,"iso8859-1")
endef
else
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_MMC_HOST
	$(call KCONFIG_ENABLE_OPT,CONFIG_MMC)
	$(call KCONFIG_ENABLE_OPT,CONFIG_MMC_BLOCK)
	$(if $(BR2_PACKAGE_THINGINO_KOPT_MMC0_BOOT), \
		$(call KCONFIG_ENABLE_OPT,CONFIG_JZMMC_V12), \
		$(call KCONFIG_SET_OPT,CONFIG_JZMMC_V12,m))
	$(call KCONFIG_ENABLE_OPT,CONFIG_JZMMC_V12_SDMA)
endef
# Built-in VFAT flags a card as corrupt the moment it is sensed, so the
# 3.10.14 base configs dropped it. Load it as a module via S09mmc, before
# any card can be automounted (restores a4ffaac9a, lost in 144403e1b).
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

# exFAT on modern kernels comes from the in-tree driver (fs/exfat); the
# out-of-tree exfat-nofuse no longer builds past 5.4. Enable it as a module
# wherever an SD slot is expected, so a card mounts through the same
# "mount -t auto" path as vfat. Legacy kernels keep exfat-nofuse.
ifneq ($(filter y,$(KERNEL_VERSION_5) $(KERNEL_VERSION_7)),)
ifeq ($(BR2_THINGINO_SDCARD),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_EXFAT
	$(call KCONFIG_SET_OPT,CONFIG_EXFAT_FS,m)
	$(call KCONFIG_SET_OPT,CONFIG_EXFAT_DEFAULT_IOCHARSET,"utf8")
endef
endif
endif
# 7.x uses the DT and one host driver; there are no per-controller/pin
# Kconfig knobs to apply.
ifneq ($(KERNEL_VERSION_7),y)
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
endif
ifeq ($(BR2_PACKAGE_THINGINO_KOPT_MMC0_BOOT),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_MMC_BOOT
	$(call KCONFIG_ENABLE_OPT,CONFIG_EXT4_FS)
	$(call KCONFIG_ENABLE_OPT,CONFIG_EXT4_USE_FOR_EXT23)
	$(call KCONFIG_ENABLE_OPT,CONFIG_LBDAF)
endef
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
	# The INNO PHY driver is PRJ007/PRJ008-only in the vendor 5.15 tree
	# (OPCR_USB_SPENDN0 is undefined on T31); skip it for t31 until the
	# T31 PHY is ported.
	$(if $(filter t31,$(SOC_FAMILY)),$(call KCONFIG_DISABLE_OPT,CONFIG_INGENIC_INNOPHY),$(call KCONFIG_ENABLE_OPT,CONFIG_INGENIC_INNOPHY))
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

ifeq ($(BR2_PACKAGE_THINGINO_KOPT_SLUB_DEBUG),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_SLUB_DEBUG
	$(call KCONFIG_ENABLE_OPT,CONFIG_SLUB_DEBUG)
	$(call KCONFIG_ENABLE_OPT,CONFIG_SLUB_DEBUG_ON)
endef
endif

################ RTC #########################
ifeq ($(BR2_PACKAGE_THINGINO_KOPT_RTC),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_RTC
# CONFIG_RTC_CLASS
# CONFIG_RTC_HCTOSYS
# CONFIG_RTC_SYSTOHC
# CONFIG_RTC_HCTOSYS_DEVICE="rtc0"
# # CONFIG_RTC_DEBUG is not set
# # RTC interfaces
# CONFIG_RTC_INTF_SYSFS
# CONFIG_RTC_INTF_PROC
# CONFIG_RTC_INTF_DEV
endef
endif

################ PWM #########################
ifeq ($(BR2_PACKAGE_THINGINO_KOPT_PWM),y)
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
	$(call KCONFIG_ENABLE_OPT,CONFIG_JZ_SPI1)
	$(call KCONFIG_ENABLE_OPT,CONFIG_JZ_SPI1_PB_2)
endef
endif

ifeq ($(BR2_PACKAGE_THINGINO_KOPT_SPI0_PC),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_SPI0_PC
	$(call KCONFIG_ENABLE_OPT,CONFIG_SPI)
	$(call KCONFIG_ENABLE_OPT,CONFIG_SPI_MASTER)
	$(call KCONFIG_ENABLE_OPT,CONFIG_JZ_SPI)
	$(call KCONFIG_ENABLE_OPT,CONFIG_JZ_SPI0)
	$(call KCONFIG_ENABLE_OPT,CONFIG_JZ_SPI0_PC)
	$(call KCONFIG_ENABLE_OPT,CONFIG_JZ_SPI_BOARD_INFO_REGISTER)
	$(call KCONFIG_ENABLE_OPT,CONFIG_SPI_SPIDEV)
endef
endif

################ SADC #########################
ifeq ($(BR2_PACKAGE_THINGINO_KOPT_ADC),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_ADC
	$(call KCONFIG_ENABLE_OPT,CONFIG_MFD_JZ_SADC_V13)
	$(call KCONFIG_ENABLE_OPT,CONFIG_MFD_JZ_SADC_AUX)
endef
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

################ GPIO KEYS #########################

ifeq ($(BR2_PACKAGE_THINGINO_KOPT_KEYS),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_KEYS
	$(call KCONFIG_ENABLE_OPT,CONFIG_INPUT_KEYBOARD)
	$(call KCONFIG_ENABLE_OPT,CONFIG_KEYBOARD_GPIO)
	$(call KCONFIG_ENABLE_OPT,CONFIG_INPUT_EVDEV)
endef
endif

################ NFS FS #########################

ifeq ($(BR2_PACKAGE_THINGINO_KOPT_NFS),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_NFS
	$(call KCONFIG_ENABLE_OPT,CONFIG_NFS_FS)
	$(call KCONFIG_ENABLE_OPT,CONFIG_ROOT_NFS)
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
else
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_USB_MASS_STORAGE
	$(call KCONFIG_ENABLE_OPT,CONFIG_SCSI)
	$(call KCONFIG_ENABLE_OPT,CONFIG_BLK_DEV_SD)
	$(call KCONFIG_ENABLE_OPT,CONFIG_USB_STORAGE)
endef
endif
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
endif

################### AUDIO #############################

ifeq ($(BR2_PACKAGE_THINGINO_KOPT_DMIC),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_AUDIO_DMIC
	$(call KCONFIG_ENABLE_OPT,CONFIG_JZ_TS_DMIC)
endef
endif

ifeq ($(BR2_THINGINO_AUDIO),y)
ifneq ($(filter t32 t33,$(SOC_FAMILY)),)
# T32 (PRJ007) / T33 (PRJ008): the ingenic-sdk has no audio tree for them; the
# audio driver is the kernel's own jzsound oss3 (sound/oss3, PRJ00x host + inner
# codec), built as audio.ko like the vendor stack ships it (insmod audio.ko
# spk_gpio=-1 fragment_time=4), openimp #99 / #674. Kernel patch soc/t33/0008
# brings the PRJ008 sources to the vendor module's release (H20250929a).
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_AUDIO
	$(call KCONFIG_ENABLE_OPT,CONFIG_SOUND)
	$(call KCONFIG_SET_OPT,CONFIG_SOUND_OSS3,m)
	$(call KCONFIG_SET_OPT,CONFIG_COMPILE_JZSOUND_OSS3_INTO_KO,m)
endef
else
# SOUND is the sound-core parent the audio path expects. SOUND_OSS3 (the
# jzsound oss3 driver) is PRJ007/PRJ008-only and does not compile for t31,
# and it defaults to y under SOUND, so force it off.
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_AUDIO
	$(call KCONFIG_ENABLE_OPT,CONFIG_SOUND)
	$(call KCONFIG_DISABLE_OPT,CONFIG_SOUND_OSS3)
endef
endif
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
	$(call KCONFIG_ENABLE_OPT,CONFIG_IPV6_MULTIPLE_TABLES)
	$(call KCONFIG_ENABLE_OPT,CONFIG_IPV6_SUBTREES)
	$(call KCONFIG_ENABLE_OPT,CONFIG_IPV6_MROUTE)
endef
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

################ DIAGNOSTICS (BR2_THINGINO_DIAG_*) ########
# Reset cause: every kernel death ends in a restart, S02resetcause logs why.
ifeq ($(BR2_THINGINO_DIAG_RESETCAUSE),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_DIAG_RESETCAUSE
	$(call KCONFIG_ENABLE_OPT,CONFIG_DEBUG_KERNEL)
	$(call KCONFIG_ENABLE_OPT,CONFIG_PANIC_ON_OOPS)
	$(call KCONFIG_SET_OPT,CONFIG_PANIC_ON_OOPS_VALUE,1)
	$(call KCONFIG_ENABLE_OPT,CONFIG_DETECT_HUNG_TASK)
	$(call KCONFIG_SET_OPT,CONFIG_DEFAULT_HUNG_TASK_TIMEOUT,120)
	$(call KCONFIG_ENABLE_OPT,CONFIG_BOOTPARAM_HUNG_TASK_PANIC)
	$(call KCONFIG_SET_OPT,CONFIG_BOOTPARAM_HUNG_TASK_PANIC_VALUE,1)
	$(call KCONFIG_SET_OPT,CONFIG_LOG_BUF_SHIFT,17)
endef

define THINGINO_KOPT_INSTALL_TARGET_CMDS_DIAG_RESETCAUSE
	$(INSTALL) -D -m 0755 $(THINGINO_KOPT_PKGDIR)/files/S02resetcause $(TARGET_DIR)/etc/init.d/S02resetcause
endef
endif

# Last panic record in RTC RTCSAR (T23/T31, kernel patch 0107).
ifeq ($(BR2_THINGINO_DIAG_LASTPANIC),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_DIAG_LASTPANIC
	$(call KCONFIG_ENABLE_OPT,CONFIG_JZ_DIAG_LASTPANIC)
	$(call KCONFIG_DISABLE_OPT,CONFIG_KALLSYMS)
	$(if $(BR2_THINGINO_DIAG_RESET_SLED),,$(call KCONFIG_DISABLE_OPT,CONFIG_JZ_DIAG_EPC_SLED))
endef
endif

# Reset-PC sled (T23, kernel patch 0108).
ifeq ($(BR2_THINGINO_DIAG_RESET_SLED),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_DIAG_RESET_SLED
	$(call KCONFIG_ENABLE_OPT,CONFIG_JZ_DIAG_EPC_SLED)
endef
endif

# 32 MB low-memory tuning (#785). Called after the diagnostics fixups, so the
# 64 KiB log buffer wins over DIAG_RESETCAUSE's 128 KiB.
ifeq ($(BR2_THINGINO_LOWMEM),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_LOWMEM
	$(call KCONFIG_SET_OPT,CONFIG_LOG_BUF_SHIFT,16)
	$(call KCONFIG_SET_OPT,CONFIG_LOGGER_MAIN_SIZE_KB,64)
	$(call KCONFIG_ENABLE_OPT,CONFIG_JFFS2_ZLIB_SMALL_WINDOW)
	$(call KCONFIG_ENABLE_OPT,CONFIG_SWAP)
	$(call KCONFIG_ENABLE_OPT,CONFIG_ZSMALLOC)
	$(call KCONFIG_ENABLE_OPT,CONFIG_ZRAM)
	$(call KCONFIG_ENABLE_OPT,CONFIG_ZRAM_LZ4_COMPRESS)
	$(call KCONFIG_DISABLE_OPT,CONFIG_ZRAM_DEBUG)
	$(call KCONFIG_ENABLE_OPT,CONFIG_VM_EVENT_COUNTERS)
	$(call KCONFIG_ENABLE_OPT,CONFIG_STAGING)
	$(call KCONFIG_ENABLE_OPT,CONFIG_ANDROID)
	$(call KCONFIG_ENABLE_OPT,CONFIG_ANDROID_LOW_MEMORY_KILLER)
	$(call KCONFIG_DISABLE_OPT,CONFIG_ANDROID_TIMED_OUTPUT)
	# USB_DWC2 is the staging dwc2 driver; the SoC USB is USB_JZ_DWC2.
	# With STAGING on it would be built too and clash at link time.
	$(call KCONFIG_DISABLE_OPT,CONFIG_USB_DWC2)
endef

define THINGINO_KOPT_INSTALL_TARGET_CMDS_LOWMEM
	$(INSTALL) -D -m 0755 $(THINGINO_KOPT_PKGDIR)/files/S03lowmem $(TARGET_DIR)/etc/init.d/S03lowmem
	$(INSTALL) -D -m 0755 $(THINGINO_KOPT_PKGDIR)/files/S61lowmem $(TARGET_DIR)/etc/init.d/S61lowmem
	echo "# BR2_THINGINO_LOWMEM: 32 MB board, see S03lowmem, S61lowmem" > $(TARGET_DIR)/etc/lowmem
endef

# Every WebUI CGI sources auth.sh first: there it raises its own
# oom_score_adj to 800 (inherited by its helpers and curl), so the
# low-memory killer (S03lowmem) takes WebUI requests, never uhttpd itself.
# Done after all packages installed, so the webui file is not edited in
# its own package.
define THINGINO_KOPT_LOWMEM_CGI_OOM
	if [ -f $(TARGET_DIR)/var/www/x/auth.sh ] && \
	   ! grep -q 'lowmem_cgi_oom' $(TARGET_DIR)/var/www/x/auth.sh; then \
		sed -i '1a # lowmem_cgi_oom (BR2_THINGINO_LOWMEM, Lu-Fi/openimp#800)\n[ -f /etc/lowmem ] \&\& echo 800 > /proc/self/oom_score_adj 2>/dev/null' \
			$(TARGET_DIR)/var/www/x/auth.sh; \
	fi
endef
TARGET_FINALIZE_HOOKS += THINGINO_KOPT_LOWMEM_CGI_OOM

# The agent listener is a resident daemon like uhttpd, but S95agent puts it
# at oom_score_adj 800: with no WebUI request running it was the only
# low-memory-killer candidate and was killed for good (no respawn) during a
# short page-cache dip on the 32 MB QC3 (Lu-Fi/openimp#1143: cache 3564 kB
# vs limit 3584 kB at a day/night switch, 188 kB freed). Keep the agent
# daemons (agentd, listener, tls-proxy) at 0 like uhttpd; the per-request
# work (agentctl and its helpers, WebUI CGIs via auth.sh) still raises
# itself to 800, so the killer drops a request, never the agent.
define THINGINO_KOPT_LOWMEM_AGENT_OOM
	if [ -f $(TARGET_DIR)/etc/init.d/S95agent ] && \
	   ! grep -q 'lowmem_agent_oom' $(TARGET_DIR)/etc/init.d/S95agent; then \
		sed -i '/^echo 800 >\/proc\/self\/oom_score_adj/a # lowmem_agent_oom (BR2_THINGINO_LOWMEM, Lu-Fi/openimp#1143)\n[ -f /etc/lowmem ] \&\& echo 0 >/proc/self/oom_score_adj 2>/dev/null' \
			$(TARGET_DIR)/etc/init.d/S95agent; \
		grep -q 'lowmem_agent_oom' $(TARGET_DIR)/etc/init.d/S95agent || \
			echo "WARNING: lowmem_agent_oom not applied to S95agent (Lu-Fi/openimp#1143)"; \
	fi
	if [ -f $(TARGET_DIR)/usr/sbin/agentctl ] && \
	   ! grep -q 'lowmem_agent_oom' $(TARGET_DIR)/usr/sbin/agentctl; then \
		sed -i '1a # lowmem_agent_oom (BR2_THINGINO_LOWMEM, Lu-Fi/openimp#1143)\n[ -f /etc/lowmem ] \&\& echo 800 > /proc/self/oom_score_adj 2>/dev/null' \
			$(TARGET_DIR)/usr/sbin/agentctl; \
	fi
endef
TARGET_FINALIZE_HOOKS += THINGINO_KOPT_LOWMEM_AGENT_OOM
endif

# pstore/ramoops; the RAM carve-out is done by thingino-uboot (ramoops-env.sh).
ifeq ($(BR2_THINGINO_DIAG_RAMOOPS),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_DIAG_RAMOOPS
	$(call KCONFIG_ENABLE_OPT,CONFIG_PSTORE)
	$(call KCONFIG_ENABLE_OPT,CONFIG_PSTORE_CONSOLE)
	$(call KCONFIG_ENABLE_OPT,CONFIG_PSTORE_RAM)
endef

define THINGINO_KOPT_INSTALL_TARGET_CMDS_DIAG_RAMOOPS
	$(INSTALL) -D -m 0755 $(THINGINO_KOPT_PKGDIR)/files/S01pstore $(TARGET_DIR)/etc/init.d/S01pstore
endef
endif

ifeq ($(BR2_THINGINO_DIAG_SAMPLER),y)
define THINGINO_KOPT_INSTALL_TARGET_CMDS_DIAG_SAMPLER
	$(INSTALL) -D -m 0755 $(THINGINO_KOPT_PKGDIR)/files/S41diag-sampler $(TARGET_DIR)/etc/init.d/S41diag-sampler
endef
endif

# Heavy kernel debug checks (DEBUG_STACKOVERFLOW also enables the do_IRQ
# preempt_count/stack-end check of kernel patch 0109).
ifeq ($(BR2_THINGINO_DIAG_KDEBUG),y)
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS_DIAG_KDEBUG
	$(call KCONFIG_ENABLE_OPT,CONFIG_DEBUG_KERNEL)
	$(call KCONFIG_ENABLE_OPT,CONFIG_DEBUG_PREEMPT)
	$(call KCONFIG_ENABLE_OPT,CONFIG_DEBUG_ATOMIC_SLEEP)
	$(call KCONFIG_ENABLE_OPT,CONFIG_DEBUG_STACKOVERFLOW)
	$(call KCONFIG_ENABLE_OPT,CONFIG_DEBUG_STACK_USAGE)
	$(call KCONFIG_ENABLE_OPT,CONFIG_SLUB_DEBUG)
endef
endif

####################################################
#This is required for BR to successfully concatenate the kernel options when used with modules
define THINGINO_KOPT_LINUX_CONFIG_FIXUPS
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_JZ_MAC_V12)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_JZ_MAC_V13)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_JZ_PHY_RESET)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_JZ_MAC_INTERNAL_PHY)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_MAC_4_4)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_MMC)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_EXFAT)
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
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_DWC2)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_DWC2_OTG)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_DWC2_DUAL_ROLE)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_DWC2_WIFI)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_RTC)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_PWM)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_SPI1_PB2)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_SPI0_PC)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_UART0)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_UART2)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_SLIP)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_CIFS)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_NFS)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_LEDS)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_KEYS)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_ADC)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_DEVELOP)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_SLUB_DEBUG)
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
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_MMC_BOOT)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_JZ_MAC_CLK)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_AUDIO_DMIC)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_AUDIO)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_WIREGUARD_UDP_TUNNEL)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_DIAG_RESETCAUSE)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_DIAG_LASTPANIC)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_DIAG_RESET_SLED)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_DIAG_RAMOOPS)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_DIAG_KDEBUG)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_LOWMEM)
	$(call THINGINO_KOPT_LINUX_CONFIG_FIXUPS_CMDLINE)
endef

define THINGINO_KOPT_INSTALL_TARGET_CMDS
	$(THINGINO_KOPT_INSTALL_TARGET_CMDS_IPV6)
	$(THINGINO_KOPT_INSTALL_TARGET_CMDS_NETFILTER)
	$(THINGINO_KOPT_INSTALL_TARGET_CMDS_DIAG_RESETCAUSE)
	$(THINGINO_KOPT_INSTALL_TARGET_CMDS_DIAG_RAMOOPS)
	$(THINGINO_KOPT_INSTALL_TARGET_CMDS_DIAG_SAMPLER)
	$(THINGINO_KOPT_INSTALL_TARGET_CMDS_LOWMEM)
endef

# The SLIP line discipline is attached from userspace; busybox carries the
# applet only when the kopt asks for it. LOWMEM boards need mkswap/swapon
# for the zram swap S03lowmem sets up (Lu-Fi/openimp#800).
define THINGINO_KOPT_BUSYBOX_CONFIG_FIXUPS
	$(if $(filter y,$(BR2_PACKAGE_THINGINO_KOPT_SLIP)),$(call KCONFIG_ENABLE_OPT,CONFIG_SLATTACH))
	$(if $(filter y,$(BR2_THINGINO_LOWMEM)),$(call KCONFIG_ENABLE_OPT,CONFIG_MKSWAP))
	$(if $(filter y,$(BR2_THINGINO_LOWMEM)),$(call KCONFIG_ENABLE_OPT,CONFIG_SWAPON))
	$(if $(filter y,$(BR2_THINGINO_LOWMEM)),$(call KCONFIG_ENABLE_OPT,CONFIG_SWAPOFF))
	$(if $(filter y,$(BR2_THINGINO_LOWMEM)),$(call KCONFIG_ENABLE_OPT,CONFIG_FEATURE_SWAPON_PRI))
endef

$(eval $(generic-package))
