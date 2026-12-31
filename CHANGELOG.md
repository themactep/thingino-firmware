# Changelog

please refer to https://github.com/themactep/thingino-firmware/activity

## Unreleased

- Kernel 3.10.14 / 4.4.94, all SoCs with an IPU driver: the IPU buffer lock
  (IOCTL_IPU_BUF_LOCK) is released when its owner closes /dev/ipu or is
  killed, and its wait no longer blocks the unlock (3.10.14 patch 0129,
  soc/t32 0023, soc/t33 0019; 4.4.94 soc/t32 0012, soc/t41 0015;
  Lu-Fi/openimp#2641).
- sc5336 (T41) sensor: deterministic chip-revision timing set at stream on
  (ingenic-sdk patch 0009). `sensor_s_stream` read 0x3040 right after stream on,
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
