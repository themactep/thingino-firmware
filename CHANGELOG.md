# Changelog

please refer to https://github.com/themactep/thingino-firmware/activity

## Unreleased

- S03mac (Ingenic): a Wi-Fi-only board has no eth.mac, so S03mac ran on
  its first boot and replaced a wlan.mac from the user json layer with the
  serial-derived address (wlan0 came up on another MAC and got another DHCP
  lease). S03mac now keeps a wlan.mac that is already set and only derives
  one when it is missing.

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
