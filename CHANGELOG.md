# Changelog

please refer to https://github.com/themactep/thingino-firmware/activity

## Unreleased

- S03mac (Ingenic): a Wi-Fi-only board has no eth.mac, so S03mac ran on
  its first boot and replaced a wlan.mac from the user json layer with the
  serial-derived address (wlan0 came up on another MAC and got another DHCP
  lease). S03mac now keeps a wlan.mac that is already set and only derives
  one when it is missing.
- wpa_supplicant: new light build option for 8 MB flash images,
  `BR2_PACKAGE_THINGINO_WPA_SUPPLICANT_LIGHT` (default off). It builds from a
  short feature list: nl80211 (+WEXT when a driver selects it), WPA2-PSK, AP
  mode for the setup portal, bgscan simple, the control interface; no P2P,
  WPS, autoscan, debug output or config write-back. The backend is a choice:
  mbedtls (default, adds SAE/WPA3-Personal, OpenWrt hostapd mbedtls patches
  110-149 by Glenn Strauss, David Bauer and Karsten Sperling) or internal (WPA2-PSK only). libnl is trimmed to
  libnl-3 + libnl-genl-3 unless a target program links more. Builds without
  the option are unchanged. See docs/wifi/wpa-supplicant-light.md.
- fw_ota.sh: on kernel 7 the copy over /sbin/sysupgrade-stage2 can fail
  (overlay copy-up to the jffs2 upper, EIO) and the OTA died before
  writing. Only when that copy fails, the script is now staged in /tmp and
  bind-mounted over the old one; if that fails too, the OTA stops as
  before.

- ONVIF init scripts: master ships no `/etc/init.d/lib-log` and no `log`
  helper. timps' S96onvif_discovery sourced it unconditionally, so the
  script stopped at that line and WS-Discovery never started; it now falls
  back to plain `echo` (like S93ha). S97onvif_notify printed
  "log: not found" twice; it uses `echo -c` like the rest of the script.

- daynight: a left-over process of the script no longer blocks every later
  switch. A process older than 60 s (`DAYNIGHT_TIMEOUT`) is logged and ended
  together with its helpers, so it cannot switch anything later. The control
  flags are read once per switch and `daynight read` starts no helper
  (Lu-Fi/openimp#2622, Lu-Fi/openimp#2792).

- watchdog: run busybox `watchdog` with `-F` so that the pid file written by
  `start-stop-daemon` names the running process and `K99watchdog stop` ends it.

- wyze cam4: describe the red/blue status LEDs in the device tree so the
  stock `led` tool finds them, and drive the white flood enable (GPIO 47)
  with `gpio.white` (48) from `light`.

- sc5336 (T41) sensor: deterministic chip-revision timing set at stream on
  (ingenic-sdk patch 0011). `sensor_s_stream` read 0x3040 right after stream on,
  before the sensor answers reliably, so the revision-dependent timing set
  (0x3258/0x3249/0x3934/0x3935/0x3937) was chosen by chance and the picture
  started 4 sensor rows higher or lower between streamer restarts. The
  revision is now polled (two equal valid reads, `rev_poll_ms`, default 20 ms,
  0 = single vendor read), kept per sensor, and the set is written with
  read-back and one retry. Host test: package/ingenic-sdk/tests/sc5336-t41-revision.sh.
- thingino-button / kernel 3.10: a lost key release can no longer arm the
  20 s factory reset. XBurst1 GPIO both-edge emulation re-arms until the pin
  level is stable, gpio-keys re-checks a pressed key every 50 ms, and
  thingino-button drops holds the kernel no longer reports and measures
  holds with the monotonic clock. S15thingino-button records the real pid
  (`-s` instead of `-d`) and `stop`/`restart` no longer leave a daemon
  behind. See docs/thingino/reset-button.md.
