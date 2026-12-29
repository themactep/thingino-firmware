# Symynelec Window Camera 2K

This profile covers the 8 MiB SPI NOR board with an Ingenic T31L, 64 MiB
DDR, SmartSens SC231HAI (chip ID 0xcb6a), and USB AltoBeam ATBM6062CU.
The factory driver reports ATBM6062LITE-U. Match the hardware before using
this profile, since the retail name alone can cover multiple revisions.

## Build

Build with Thingino revision `793c48917ed780261f535e2ab0d5d19d45702a74` (recursive checkout) and run these commands from its root.
The host needs squashfs-tools and sha256sum. Keep a full factory backup
outside the repository.

```sh
camera=symynelec_window2k_t31l_sc231hai_atbm6062cu
"configs/cameras/$camera/prepare.sh" /path/to/original-flash.bin
make CAMERA="$camera" fast
```

The factory application starts at 0x2f0000. The extraction script checks
four files against the reference hardware revision before installing them
in the ignored vendor/ directory. It extracts only the wireless module,
sensor module and two ISP calibration files. The camera profile supplies
the kernel module and ISP tuning locally because the original SDK lacks
SC231HAI for T31 and the packaged ATBM6062CU module targets a different
kernel. The build keeps Thingino's normal module loader and Wi-Fi services.

Use a clean output directory when changing profiles. A full flash image
includes U-Boot, its environment, Linux, SquashFS, and the writable data
partition. Back up your factory flash before using it.

## Web UI upgrades

This camera enables `BR2_THINGINO_WEBUI_FLASH_OPERATIONS` and leaves
`BR2_THINGINO_WEBUI_OTA` disabled. Under Flash operations, select a full
8 MiB image for this profile, choose Upload and Review, then confirm the
flash. Upstream images lack the vendor modules required by this board.

## Hardware evidence

- Leave channel 0 pre-dequeue disabled. The factory 20 ms / 540-line
  setting forces single-buffer scheduling on this ISP. Raptor requests
  two buffers at 1080p and fails to start that channel until it falls
  back to one. With pre-dequeue disabled, both channels start with two.
- Stock boot detects SC231HAI, uses shvflip=1 and a 220 MHz ISP clock.
- Raptor needs the sensor name and I2C address explicitly because this stock
  sensor module does not expose the expected `/proc/jz/sensor/sensor0` fields.
  The profile sets SC231HAI at I2C address 0x30 on adapter 0.
- PA6 (GPIO 6) powers Wi-Fi when high. On the diagnostic build this produced
  USB 007a:6055, a successful scan and a working setup portal after reboot.
- PA9 (GPIO 9) drives the blue status LED low to turn it on. It defaults
  to blue at startup. Select Blue or Off under Settings → GPIO pins →
  Startup indicator LED and reboot to apply the selection.
- The reset button is GPIO 14. Thingino configures it active-low for the
  bootloader reset and Linux button handler. In Linux, a 5-second hold
  resets Wi-Fi settings and reboots; a 20-second hold wipes settings.
- The image sensor, video stream and audio still need a test on this build.

## Contributing

Share the profile source and extraction instructions. Keep the original
flash, the generated vendor directory, and personalized readbacks private.
The stock asset dependency needs upstream review before a public CI build.
