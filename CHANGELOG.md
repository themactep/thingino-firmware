# Changelog

please refer to https://github.com/themactep/thingino-firmware/activity

## Unreleased

- fw_ota.sh: the SD card is probed with a real write + fsync before the
  firmware is staged on it, and a failed SD upload is retried once via
  /tmp. The staging logic is now `upload_firmware()` with a regression test
  (`scripts/test_fw_ota_staging.sh`).
- sysupgrade: the partial-download helpers (`get_image_offset`,
  `get_mtd_size`, `get_mtd_dev`) are defined before `handle_payload`, so
  `-r` and `-k` downloads no longer stop with "not found". `-b` downloads
  the whole boot partition of the camera and refuses a release with another
  boot size (the env partition is no longer overwritten by `-b`). A release
  that cannot be read gets its own message.
- rootfs: the NOR `fw_env.config` env size follows the U-Boot version
  (0x8000 for 2013.07, else 0x10000); stale files with tabs or a sector-size
  field are rewritten. On a camera with a 2026.x U-Boot the shipped size
  changes from 0x8000 to 0x10000; an env written with the old size is read
  as invalid until it is written again.
- thingino-isp-guard: new optional package `BR2_PACKAGE_THINGINO_ISP_GUARD`
  (default off, needs the open ISP stack). `/etc/init.d/S10isp-guard` is a
  crash-loop guard: a boot that crashes or resets before it ran 300 s with
  the ISP in use makes the next boot skip the ISP and sensor modules and
  timps, so the camera stays reachable. U-Boot variable
  `isp_open=auto|manual|off`; `S10isp-guard clear` re-arms it. Planned
  reboots, flash-ota and a new firmware image do not count as crashes.
  Ported from the aperto branch.

- watchdog: run busybox `watchdog` with `-F` so that the pid file written by
  `start-stop-daemon` names the running process and `K99watchdog stop` ends it.

- daynight: a left-over process of the script no longer blocks every later
  switch. A process older than 60 s (`DAYNIGHT_TIMEOUT`) is logged and ended
  together with its helpers, so it cannot switch anything later. The control
  flags are read once per switch and `daynight read` starts no helper
  (Lu-Fi/openimp#2622, Lu-Fi/openimp#2792).
- kernel 7 / T31 sensors: every T31 sensor dtsi now claims the CIM MCLK pin
  (PA15, pinctrl group "cim-mclk", defined once in the thingino-t31 leaf DTS
  by kernel patch 0007) for the sensor node. Before, only the
  out-of-tree tx_isp_t31 module muxed PA15 to MCLK, so a built-in mainline
  sensor driver that probed before the module loaded (fw_devlink releases it
  at the 10 s deferred-probe timeout) got no clock and failed with -EIO
  (sc4336p "Error reading reg 0x3107: -5" on a Wuuk Y0510, Lu-Fi/openimp#1313).
- wpa_supplicant: new light build option for 8 MB flash images,
  `BR2_PACKAGE_THINGINO_WPA_SUPPLICANT_LIGHT` (default off). It builds from a
  short feature list: nl80211 (+WEXT when a driver selects it), WPA2-PSK, AP
  mode for the setup portal, bgscan simple, the control interface; no P2P,
  WPS, autoscan, debug output or config write-back. The backend is a choice:
  mbedtls (default, adds SAE/WPA3-Personal, OpenWrt hostapd mbedtls patches
  110-149 by Glenn Strauss, David Bauer and Karsten Sperling) or internal (WPA2-PSK only). libnl is trimmed to
  libnl-3 + libnl-genl-3 unless a target program links more. Builds without
  the option are unchanged. See docs/wifi/wpa-supplicant-light.md.

- thingino-button / kernel 3.10: a lost key release can no longer arm the
  20 s factory reset. XBurst1 GPIO both-edge emulation re-arms until the pin
  level is stable, gpio-keys re-checks a pressed key every 50 ms, and
  thingino-button drops holds the kernel no longer reports and measures
  holds with the monotonic clock. S15thingino-button records the real pid
  (`-s` instead of `-d`) and `stop`/`restart` no longer leave a daemon
  behind. See docs/thingino/reset-button.md.
