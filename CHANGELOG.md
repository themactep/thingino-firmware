# Changelog

please refer to https://github.com/themactep/thingino-firmware/activity

## Unreleased (Lu-Fi fork)

- watchdog: run busybox `watchdog` with `-F` so that the pid file written by
  `start-stop-daemon` names the running process and `K99watchdog stop` ends it.

- daynight: a left-over process of the script no longer blocks every later
  switch. A process older than 60 s (`DAYNIGHT_TIMEOUT`) is logged and ended
  together with its helpers, so it cannot switch anything later. The control
  flags are read once per switch and `daynight read` starts no helper
  (Lu-Fi/openimp#2622, Lu-Fi/openimp#2792).

- T41 kernel: review follow-up to the Helix hung-job fix (linux 4.4.94
  soc/t41 patch 0004, Lu-Fi/openimp#1278). Stop ack bound 200 ms (was
  20 ms; vendor about 655 ms), longest ack in `helix.stop_ack_max_us`;
  a new job clears the old length/status, so a stale length is never
  reported as output; clocks are prepared at probe, so open/release no
  longer sleep under spinlocks, and the IVDC window is mapped once.
  Documented: the IVDC block reset (no stop ack after the VPU1 release)
  resets the whole IVDC, so a concurrent IVDC-direct H.264/H.265 stream
  needs a restart. Open errors reach userspace as -EIO/-EBUSY (was
  -EINVAL); the vendor libimp and OpenIMP only test the sign. The
  -ERESTARTSYS restart loops on t32/t23 (4.4.94), 3.10.14 and 5.15.170
  are not changed here (no device test there).
- T41 kernel: a hung Helix (JPEG, VPU1) job no longer kills the SoC
  (linux 4.4.94 soc/t41 patch 0003, Lu-Fi/openimp#1278, beyond vendor).
  A job that reads from the IVDC and never gets its picture left a bus
  read outstanding, and the vendor timeout branch then read Helix
  registers: watchdog reset. Now the warning is logged first, the IVDC
  VPU1 side is released, and Helix registers are read / the core is reset
  only after the CPM stop ack (IVDC block reset when the ack does not
  come). No ack at all (timeout, per-job reset or open): the core is
  marked wedged, its IRQ masked, no register touched; jobs and opens fail
  with -EIO until a reset gets the ack. After an IVDC timeout further IVDC
  jobs fail with -EIO until the next open. The job and VPU waits are
  uninterruptible and bounded (a signal no longer spins the vendor
  -ERESTARTSYS loop, so killing a streamer with a hung job works).
  CPM_SRBC: only the Helix bits change, no stale snapshot written back.
  Stale completions no longer finish the next job; vpu_reset waits for
  the ack with interrupts on (20 ms max); vpu_open no longer returns with
  vpu->slock held. Steps: `helix.ivdc_timeout_steps` (read-only).
- sc5336 (T41) sensor: deterministic chip-revision timing set at stream on
  (ingenic-sdk patch 0004). `sensor_s_stream` read 0x3040 right after stream on,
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
