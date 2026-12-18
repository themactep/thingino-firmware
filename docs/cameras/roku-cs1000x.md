Roku Indoor Camera SE (CS1000X)
===============================

### Hardware

- Model: CS1000X / CS1000R (Hualai ODM sibling of Wyze Cam v3)
- Mainboard PCB: `WYZEV3_T31GC2053 V2.04_20220328`
- Front LED / SD PCB: `WYZEV3A_LED V2.0 20220109`
- SoC: Ingenic T31X (128 MB internal DDR2, eFuse-locked RSA-2048 secure boot)
- Image Sensor: GalaxyCore GC2053 (2 MP, MIPI, `data_interface=1`)
- Wi-Fi Module: AltoBeam ATBM6031 (SDIO on MMC1, VID `0x007a`; stock init script also checks `0x024c` for `rtl8189ftv`)
- Flash Chip: ZBIT ZB25VQ128ASIG SPI NOR 16 MB (`JEDEC 1c7018` / compatible 128 Mbit 3.3V SOIC-8)
- Storage: microSD slot (4-bit MMC0)
- Audio: built-in microphone and speaker
- Power: 5V DC (micro-USB with USB OTG support)

### GPIOs

| Function        | GPIO  | Notes                                        |
|-----------------|-------|----------------------------------------------|
| Red LED         | 38    | Active low                                   |
| Blue LED        | 39    | Active low                                   |
| IR 850nm        | 47    | `47 drive 3` in `gpio.conf`                  |
| SD slot power   | 48    | Active low (shared with network status line) |
| IR 940nm        | 49    |                                              |
| Setup button    | 51    | Bottom `SETUP` button                        |
| IR-cut          | 52/53 | Dual-pin H-bridge pair                       |
| Wi-Fi power/en  | 57    | MMC1 SDIO ATBM6031                           |
| SD card detect  | 59    |                                              |
| Speaker enable  | 63    | Amplifier enable                             |

### UART Console

Three unlabeled round gold test pads sit along the top edge of the mainboard directly adjacent to the Ingenic T31X package (`115200 8N1`, **3.3V logic only**). Verify the ground pad by continuity to the metal antenna bracket or mounting ring before connecting a 3.3V USB-UART adapter.

### Secure Boot

Roku Indoor Camera SE units ship with Ingenic T31X OTP Secure Boot eFUSEs permanently enabled, keyed to Roku's OEM RSA-2048 public modulus (stored at flash offset `0x300`, exponent `65537`). Standard unsigned Wyze Cam v3 images write cleanly to flash or fail SD boot because their SPL signature does not match Roku's OTP key hash.

This profile enables `BR2_PACKAGE_THINGINO_SECUREBOOP=y` with Roku's RSA-2048 public modulus so U-Boot TPL/SPL is patched automatically at build time.

### Stock Firmware Partition Layout

From stock U-Boot (`U-Boot 2013.07`, `mtdparts=jz_sfc:320K(boot),2112K(fit),6784K(rootfs),6784K(rback),320K(cfg),64K(oem)`):

| Partition | Offset     | Size       | Description                              |
|-----------|------------|------------|------------------------------------------|
| `boot`    | `0x000000` | `0x050000` | Roku-signed T31 SPL + U-Boot + DTB       |
| `fit`     | `0x050000` | `0x210000` | RSA-2048 signed FIT (`fdt`+kernel+initrd)|
| `rootfs`  | `0x260000` | `0x6a0000` | SquashFS application root filesystem     |
| `rback`   | `0x900000` | `0x6a0000` | Backup / scratch partition               |
| `cfg`     | `0xfa0000` | `0x050000` | JFFS2 configuration (`/configs`)         |
| `oem`     | `0xff0000` | `0x010000` | Per-device factory MAC and calibration   |

*Bootloader SD note:* Stock `bootcmd` executes `sdstart;sdupdate` before reading SPI NOR (`sdstart` checks FAT32 microSD for `factory_rkcam_uvc` and boots via `bootm` with RSA-2048 FIT verification against `key-secure_boot`/`key-dev`; `sdupdate` checks `recovery_rkcam.bin`). Standard Wyze `demo_wcv3.bin` / `factory_t31_ZMC6tiIDQN` files are ignored.

### Flashing Firmware

#### Disassembly

1. Remove any microSD card before opening the housing.
2. Pry off the white front lens bezel using a thin plastic spudger.
3. Remove the 3 silicone screw plugs around the lens face and unscrew the 3 Phillips screws underneath.
4. Gently pull the inner camera core out from the **left** side (facing the lens) to avoid stressing the ribbon cable on the right, preserving the red silicone perimeter gasket.

#### Method 1: Ingenic USB Cloner (No Soldering Required)

1. Download `thingino-roku_cs1000x_t31x_gc2053_atbm6031.bin` from Thingino releases (or build locally with `CAMERA=roku_cs1000x_t31x_gc2053_atbm6031 make`).
2. Prepare a **data-capable** micro-USB cable (the stock Roku power cable is power-only).
3. Open the [Thingino Cloner / Web Flasher](https://thingino.com/cloner) (`T31X`, 16 MB SPI NOR full writer profile) and load the firmware binary.
4. Locate the 8-pin `ZB25VQ128ASIG` SPI NOR chip on `WYZEV3_T31GC2053`. Bridge **Pin 5 (`MOSI/DI`)** and **Pin 6 (`CLK`)** with tweezers while plugging the USB data cable into the host computer, hold for ~2 seconds, then release so the T31X enumerates in USB Cloner mode (`a108:c309` / `601a:4770`).
5. Run the flash to completion, unplug USB, and power the camera normally to connect to the `THINGINO-XXXX` provisioning Wi-Fi portal.

#### Method 2: 3.3V SPI NOR Programmer

1. Keep the camera's micro-USB port **unplugged** and connect a 3.3V SPI programmer (`CH341A` modified for 3.3V, or Raspberry Pi Pico running `pico-serprog`) to the `ZB25VQ128ASIG` SOIC-8 pins (`1=CS#`, `2=MISO`, `4=GND`, `5=MOSI`, `6=CLK`, `8=3.3V`).
2. Read two full 16 MiB dumps and verify matching SHA-256 checksums before erasing (`oem` at `0xff0000` holds the unit's factory MAC/credentials):
   ```sh
   flashrom -p serprog:dev=/dev/ttyACM0,spispeed=4M -r roku_se_stock_1.bin
   flashrom -p serprog:dev=/dev/ttyACM0,spispeed=4M -r roku_se_stock_2.bin
   sha256sum roku_se_stock_1.bin roku_se_stock_2.bin
   ```
3. Write and verify the 16 MiB Thingino image:
   ```sh
   flashrom -p serprog:dev=/dev/ttyACM0,spispeed=4M -w thingino-roku_cs1000x_t31x_gc2053_atbm6031.bin
   ```
4. Disconnect the programmer and power the camera via 5V micro-USB.
