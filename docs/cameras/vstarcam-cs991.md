Vstarcam CS991
==============

Indoor pan/tilt Wi-Fi camera built on the O-KAM / Veepai `QC1_MAIN_V2.0`
(`20220712`) board platform.

Profile: `vstarcam_cs991_t31lc_gc2083_ssv6256p`

### Hardware

- SoC: Ingenic T31LC (64 MiB DDR2, eFuse-locked RSA-2048 secure boot)
- Image Sensor: GalaxyCore GC2083 (1920x1080 MIPI) on tested units; stock
  firmware also includes drivers for other sensors, so verify on newer batches
- Wi-Fi Module: iComm-Semi SV6256P (`SSV6006C` dual-band 2.4/5 GHz USB,
  VID:PID `8065:6000`, 40 MHz crystal, internal LDO `volt_regulator = 1`)
- Flash Chip: XMC XM25QH64CHIQ SPI NOR 8 MiB
- Pan/Tilt: two 5V 4-phase unipolar stepper motors driven via active-high
  Darlington arrays
- Audio: built-in microphone and speaker
- Storage: microSD slot (4-bit MMC0)
- Power: 5V DC >= 2A (Micro-USB). Weak bundled 5V 1A adapters commonly degrade
  and cause boot loops during PTZ homing and Wi-Fi TX bursts.

### GPIOs

| Function       | GPIO        | Notes                                      |
|----------------|-------------|--------------------------------------------|
| USB Wi-Fi VBUS | 11          | Active high                                |
| IR-cut         | 16 / 17     | H-bridge pair                              |
| White LED      | 49 (`PB17`) | Active low (must not enable `PWM0`)        |
| IR 850nm       | 52 (`PB20`) | Active high                                |
| Status LED     | 54 (`PB22`) | Active high                                |
| Pan motor      | 50 57 58 59 | Active-high coils (`gpio_invert = false`)  |
| Tilt motor     | 9 8 7 6     | Active-high coils (`gpio_invert = false`)  |
| SD detect      | 61          |                                            |
| SD power       | 62          | Active low                                 |
| Speaker enable | 63          | Active high                                |
| Reset button   | 64 (`PC00`) | Active low                                 |

### Secure Boot

The T31LC enforces eFuse-locked RSA-2048 SPL verification in boot ROM. This
profile enables `thingino-secureboop` with the factory T31 RSA modulus so
`ingenic_t31_spl_patcher.py` signs `u-boot-with-tpl-lzma.bin` automatically at
build time.

### Installation

#### SD card method (stock updater, no disassembly)

Early in every boot, the stock Vstarcam / Veepai `/etc/init.d/rcS` runs
`/usr/sbin/tfUpgrade` (`tfupgrade jz 8m version 6.0`). It samples the physical
reset button (`GPIO 64`) once at startup. Only if the reset button is held down
at power-on does `tfUpgrade` scan the FAT32 microSD card root directory for any
file whose name contains the substring `JZ_FLASH_` and flash it directly to the
full 8 MiB SPI NOR device (`flashcp <file> /dev/mtd6`, `8m@0(all)`), replacing
the entire flash including U-Boot with no signature check.

> [!WARNING]
> This method overwrites the entire 8 MiB SPI NOR chip (including the stock
> bootloader) without creating a backup. Do not disconnect power during
> flashing, and use a reliable 5V >= 2A USB power supply. If interrupted,
> recovery requires opening the shell and flashing the XM25QH64C over SPI.

1. Download `thingino-vstarcam_cs991_t31lc_gc2083_ssv6256p.bin` (must be the
   full-flash image, exact size `8,388,608` bytes).
2. Format a microSD card (<= 32 GB recommended) as FAT32 (MBR, single
   partition).
3. Copy the 8 MiB image to the root of the microSD card and rename it to
   `JZ_FLASH_thingino.bin`.
4. Ensure no other file on the card contains `JZ_FLASH_` in its filename. On
   macOS, run `dot_clean -m /Volumes/<card>` before ejecting so AppleDouble
   `._JZ_FLASH_thingino.bin` metadata files are not matched instead.
5. *(Optional)* To pre-configure Wi-Fi headlessly instead of using the setup
   hotspot, create a plain UTF-8 `uenv.txt` file on the root of the same
   microSD card containing:
   ```ini
   wlan_ssid=YourWiFiName
   wlan_pass=YourWiFiPassword
   ```
6. With the camera unplugged, tilt the black lens eyeball upward to reveal the
   microSD slot and Reset button underneath, and insert the microSD card.
7. Press and hold the **Reset** button, plug in a **5V >= 2A** Micro-USB power
   cable, keep holding Reset for ~4-5 seconds, then release it. Do **not** hold
   Reset past ~10 seconds, as Thingino uses the same button for factory reset
   on boot.
8. Wait ~60-90 seconds without removing power. Once `flashcp` finishes, the
   camera reboots into Thingino and performs its PTZ pan/tilt homing sweep.
9. If you did not provide `uenv.txt`, connect to the open `THINGINO-xxxx` Wi-Fi
   hotspot, browse to `http://172.16.0.1/`, and enter your Wi-Fi credentials.
   Once on your LAN, log in at `http://<camera-ip>/` (`root` / `root`; you will
   be prompted to set a new password on first login).
10. Remove or delete `JZ_FLASH_thingino.bin` from the microSD card once
    Thingino is running.

#### Serial console / SPI recovery (disassembly notes)

The white spherical head is a seamless one-piece molding with no outer screws;
the PCB extracts through the bottom rotating pedestal:

1. Peel the four rubber pads off the bottom base and remove the four Phillips
   screws to open the base cover.
2. Unplug the 5V power and pan-motor JST connectors inside the pedestal, then
   remove the internal screws securing the circular rotating pan collar to pull
   the pedestal off the head.
3. Tilt the black inner eyeball so the lens faces out the bottom neck opening,
   remove the internal gimbal pivot screws, and slide the `QC1_MAIN_V2.0` PCB
   assembly out through the neck opening.

UART1 (`ttyS1`, `115200 8N1`, 3.3V logic) is exposed on gold test pads labeled
`TX` and `RX` next to the microSD slot (`GND` on the microSD shield). Note that
stock U-Boot sets `bootdelay=0` and disables console abort; direct SPI NOR
programming can be performed in-circuit on the SOIC-8 `XM25QH64CHIQ` chip if
needed (keep the `SV6256P` U.FL antenna lead snapped on before closing).
