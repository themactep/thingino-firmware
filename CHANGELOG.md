# Changelog

please refer to https://github.com/themactep/thingino-firmware/activity

## Unreleased

- T32 / T33 kernel 3.10.14: a killed streamer leaves every VPU wait, a late job
  does not end the next one, a failed request does not lose a VPU, closing a
  second file does not give a running VPU away, and a signal no longer ends a
  running IPU op. The cache flush ioctls (rmem, soc_vpu, ipu, i2d)
  check address, length and direction; whole-cache flushes pass unchanged
  (soc/t32 patches 0015-0022, soc/t33 0012-0018; Lu-Fi/openimp#1612, #1680,
  #2172, #2139, #2639).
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
