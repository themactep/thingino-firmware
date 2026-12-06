O-KAM QC3
=========

Wi-Fi camera whose stock firmware comes from Veepai (VStarcam/Eye4 platform).

Profile: `okam_qc3_t23n_gc2083_aic8800u`

### Hardware

- SoC: Ingenic T23N
- Image Sensor:
  - GC1084
  - GC2083
  - JXF38P
  - OS02N10
  - OS04D10
  - OS04L10
- Wi-Fi Module: AIC8800D40L
- Flash Chip: NOR 8MB
- Power: 5V DC (USB-C)

### Installation

#### SD card method (stock updater, no tools)

The stock firmware runs `/usr/sbin/tfUpgrade` early on every boot. If the reset
button is held during power-on, it looks for an update file on the SD card. A
file whose name contains `JZ_FLASH_` is written raw to the whole 8 MB flash
(`flashcp <file> /dev/mtd6`), bootloader included. There is no signature check.

Tested with stock firmware `www.veepai.com-10.194.120.40`.

> [!WARNING]
> This method does not back up the stock firmware and overwrites the entire
> flash, including the bootloader. Make a full dump first (e.g. with a CH341A
> programmer) if you may want to return to stock.

1. Download `thingino-okam_qc3_t23n_gc2083_aic8800u.bin` from the
   [Thingino website](https://thingino.com/).
2. Format an SD card as FAT32 (MBR, single partition).
3. Copy the image to the root of the card and rename it so that the name
   contains `JZ_FLASH_`, for example `JZ_FLASH_thingino.bin`.
4. Make sure no other file on the card has `JZ_FLASH_` in its name. The
   updater matches a substring, so a macOS `._JZ_FLASH_...` metadata file would
   be flashed instead of the image. Remove such files with `dot_clean`, or
   prepare the card on Linux or Windows.
5. Insert the card while the camera is powered off.
6. Press and hold the reset button, then connect power. Keep holding the button
   for about 15 seconds.
7. Do not remove power while the flash is being written. The camera reboots
   into Thingino when it is done.
8. Connect to the `THINGINO-xxxx` Wi-Fi network to finish the setup.

Without the button held, the stock firmware ignores the file, so the card can
be inserted beforehand without risk.
