O-KAM QC3
=========

Wi-Fi camera whose stock firmware comes from Veepai (stock version string
`www.veepai.com-10.194.120.40`).

Profile: `okam_qc3_t23n_gc2083_aic8800u`

### Hardware

- SoC: Ingenic T23N
- Image Sensor: GC2083 on the tested unit. The stock firmware also carries
  drivers for GC1084, JXF38P, OS02N10, OS04D10 and OS04L10, so other units may
  use one of those.
- Wi-Fi Module: AIC8800D40L
- Flash Chip: NOR 8MB
- Power: 5V DC (USB-C)

### Which sensor do I have?

This profile supports the GC2083 only. With another sensor the image stays
black.

We found no way to read the sensor name from the stock firmware without
opening the camera: check the part number printed on the image sensor. On the
tested GC2083 unit the stock RTSP main stream reported 2304×1296, which is a
hint, not proof. After flashing, `sensor -a` shows the sensor.

### Installation

#### SD card method (stock updater, no tools)

Early in every boot the stock init script runs `/usr/sbin/tfUpgrade`. It reads
the reset button once. Only if the button is pressed at that moment does it
look on the SD card for a file whose name contains `JZ_FLASH_` and write it
with `flashcp <file> /dev/mtd6`. The stock bootloader defines `mtd6` as the
whole flash (`mtdparts=jz_sfc:...,8m@0(all)`), so the image replaces
everything, bootloader included. There is no signature check.

Tested with stock firmware `www.veepai.com-10.194.120.40`: the camera booted
Thingino, started the setup portal (step 8) and streamed video from the GC2083.

> [!WARNING]
> This method does not back up the stock firmware and overwrites the entire
> flash, including the bootloader. If the write fails or is interrupted, the
> camera no longer boots and can only be recovered with a programmer. Make a
> full dump first (e.g. with a CH341A programmer) if you may want to return to
> stock.

1. Download `thingino-okam_qc3_t23n_gc2083_aic8800u.bin` from the
   [Thingino website](https://thingino.com/). It is the full-flash image and
   must be exactly 8 MiB (8388608 bytes); do not use an update or sysupgrade
   file.
2. Format an SD card as FAT32 (MBR, single partition).
3. Copy the image to the root of the card and rename it so that the name
   contains `JZ_FLASH_`, for example `JZ_FLASH_thingino.bin`.
4. Make sure no other file on the card has `JZ_FLASH_` in its name. The
   updater matches a substring, so a macOS `._JZ_FLASH_...` metadata file would
   be flashed instead of the image. On macOS run `dot_clean -m /Volumes/<card>`
   after copying, or prepare the card on Linux or Windows.
5. Insert the card while the camera is powered off.
6. Press and hold the reset button, then connect power. Keep holding it until
   the LEDs start blinking about once a second, a few seconds after power-on,
   then release it: the write has started. Do not keep holding it, because
   Thingino uses the same button for a factory reset at boot.
7. Do not remove power while the LEDs blink. When the write ends, the updater
   reboots the camera into Thingino. It reboots even if the write failed.
8. Thingino starts the setup portal: connect to the Wi-Fi network `THINGINO-`
   plus the last two MAC octets, lowercase (for example `THINGINO-1a2b`), open
   `http://172.16.0.1/` and enter your Wi-Fi credentials there.
9. Remove the SD card once Thingino is running.

Without the button held at power-on, the stock firmware ignores the file, so
the card can stay in the slot until you are ready.
