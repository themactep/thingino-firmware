Aqara Camera G100
=================

Two profiles:

- `aqara_g100_t31zx_sc3336p_aic8800dc_k7`: mainline 7.4. Runs on the unit day to day.
- `aqara_g100_t31zx_sc3336p_aic8800dc`: vendor 3.10.14. Wi-Fi, microSD, video and IR checked; short runs only.

Both run with Thingino U-Boot and the Thingino flash layout.

### Hardware

- SoC: Ingenic T31ZX
- Image Sensor: SmartSens SC3336P
- Wi-Fi Module: AIC8800DC (SDIO)
- Flash Chip: SPI NAND Winbond W25N01GV, 128 MB
- Power: 5V USB-C

The USB-C port carries only power: the board has a 4-pin header for it, but the factory harness wires only 5V and GND, so there is no USB boot or DFU.

### GPIO

| GPIO | Function |
|---|---|
| 14 | reset button |
| 16 | Wi-Fi enable/reset (toggled on 3.10, see `thingino.json`) |
| 17 | sensor power-down (high at boot) |
| 39 | microSD slot power (PB7) |
| 49 | white LED |
| 50 / 59 / 60 | LED blue / green / red |
| 57, 58 | IR-cut |
| 61 | microSD card detect |
| 62 | IR LEDs 940 nm |
| 63 | speaker |

### UART

RX, TX and GND pads next to the microSD slot, on the SoC side; 115200 8N1. In Thingino U-Boot, Ctrl-C at boot gives the prompt; the flash is `spi-nand0` for `mtd read|erase|write`.

### Flash layout

Thingino: 1 MiB `boot`, the rest is UBI (`uboot-env`, `kernel`, `rootfs`, `overlay`).

Stock, for reference (the env is in `uboot` at 0xC0000 and 0xE0000):

```
mtdparts=sfc_nand:1M(uboot),3M(kernela),3M(kernelb),32M(rootfsa),32M(rootfsb),1M(fac),16M(res),-(data)
```

`fac` holds factory data; the installation below overwrites it.

### Installation

1. Copy the Thingino image to a FAT32 microSD card twice: as `u-boot-with-spl.bin` and as `autoupdate-full.bin`. Leave no `uImage`, `rootfs00` or `rootfs01` in the root of the card.
2. Insert the card, hold Reset, plug in power and release Reset when the LED turns purple. Wait until the LED turns yellow (20-30 s).
3. Power-cycle. Thingino U-Boot flashes `autoupdate-full.bin` (1-2 minutes) and reboots into Thingino. Later updates need only `autoupdate-full.bin`.

The stock U-Boot updates from microSD without any checks. It reads `u-boot-with-spl.bin` whole but writes only its first 0xC0000 bytes, which hold Thingino U-Boot; a file with just the first 1 MiB of the image works the same. Once it has read one file, it writes the missing ones as 0xff, so the kernels and rootfs are erased and it stops at its prompt: that is the yellow LED. The whole chip is rewritten, `fac` included. Tested on one unit with the stock U-Boot of firmware 4.5.45_0004, written back to it for the test, both with the full image and with the first 1 MiB as `u-boot-with-spl.bin`, and from a stock flash dump in QEMU.
