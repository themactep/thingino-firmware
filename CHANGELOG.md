# Changelog

please refer to https://github.com/themactep/thingino-firmware/activity

## Unreleased

- Makefile: the user `local.fragment` files are read with the rules of
  Kconfig (`scripts/user_fragment_mk.sh`) instead of make: a value is plain
  text, only `$(NAME)` stays a reference, and a line that is no setting is
  reported and ignored instead of stopping the build.
- thingino-isp-guard: `S10isp-guard load` releases module files with a space
  in the name too; clearer help text.
- watchdog: run busybox `watchdog` with `-F` so that the pid file written by
  `start-stop-daemon` names the running process and `K99watchdog stop` ends it.

- daynight: a left-over process of the script no longer blocks every later
  switch. A process older than 60 s (`DAYNIGHT_TIMEOUT`) is logged and ended
  together with its helpers, so it cannot switch anything later. The control
  flags are read once per switch and `daynight read` starts no helper
  (Lu-Fi/openimp#2622, Lu-Fi/openimp#2792).

- Kernel 3.10.14 (T10, T20, T21, T23, T30): soc_vpu checks only the node
  pointers an ioctl uses; a job whose caller left the unused ones
  uninitialised is encoded again (patch 0128; Lu-Fi/openimp#2624).
- T21 kernel 3.10.14: the last-panic record works on boards without a 32 kHz
  crystal (patch 0127). The RTC clock comes from EXCLK there; before, no record
  was ever written on the PC420 (Lu-Fi/openimp#1083). The
  driver waits for the clock after the boot, not in it (Lu-Fi/openimp#2643).
- Kernel 3.10.14 / 4.4.94, all SoCs with an IPU driver: the IPU buffer lock
  (IOCTL_IPU_BUF_LOCK) is released when its owner closes /dev/ipu or is
  killed, and its wait no longer blocks the unlock (3.10.14 patch 0129,
  soc/t32 0023, soc/t33 0019; 4.4.94 soc/t32 0012, soc/t41 0015;
  Lu-Fi/openimp#2641).
- T41 kernel 4.4.94: a killed streamer leaves every VPU wait at once (free
  channel, free VPU, Helix and Radix job); a running Helix job gets 100 ms to
  finish, then goes through the timeout recovery. A failed request for a busy
  VPU id does not lose a VPU (soc/t41 patch 0011; Lu-Fi/openimp#1612, #1680).
- T41 kernel 4.4.94: the cache flush ioctls of soc_vpu, ipu, dbox and i2d
  check address, length and direction instead of an oops or BUG; whole-cache
  flushes pass unchanged. Closing a second file no longer gives a running VPU
  away; a signal no longer ends a running IPU op (soc/t41 patches 0012-0014;
  Lu-Fi/openimp#2139, #2172, #2639).
- T41 kernel 4.4.94: OSD and privacy mask regions of the IPU reach the last
  column and row of the picture; an empty region draws nothing instead of
  100x100 pixels (soc/t41 patch 0010; Lu-Fi/openimp#2451).
- T41 kernel 4.4.94: MSC0 / MSC1 clock mux table with four inputs as in the
  vendor 1.2.6 kernel (VPLL at select 2, EXCLK at 3), table only: the SD
  driver does not switch the mux yet. The IVDC gate has its real parent
  (soc/t41 patch 0009; Lu-Fi/openimp#2165).
- T41 kernel 4.4.94: a Helix error interrupt ends the JPEG job at once instead
  of after its timeout, and does not switch off IVDC JPEG until the next open;
  soc_vpu only accepts its own node pointers from userspace (soc/t41 patches
  0007, 0008; Lu-Fi/openimp#2164).
- T41 kernel: review follow-up to the Helix hung-job fix (linux 4.4.94
  soc/t41 patch 0006, Lu-Fi/openimp#1278, #1320). Stop ack bound 200 ms (was
  20 ms; vendor about 655 ms), longest ack in `helix.stop_ack_max_us`;
  a new job clears the old length/status, so a stale length is never
  reported as output; clocks are prepared at probe, so open/release no
  longer sleep under spinlocks, and the IVDC window is mapped once.
  Documented: the IVDC block reset (no stop ack after the VPU1 release)
  resets the whole IVDC, so a concurrent IVDC-direct H.264/H.265 stream
  needs a restart.
- T32 kernel 4.4.94: the VPU, IPU and cache flush fixes of the T32 3.10.14
  kernel (soc/t32 patches 0005-0011; Lu-Fi/openimp#1612, #1680, #2172, #2139, #2639,
  #2642).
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
- T10-T31 kernel 3.10.14: the cache flush ioctls of rmem, soc_vpu and ipu use
  one check (patch 0125). soc_vpu and ipu no longer oops or hit BUG on a bad
  address, length or direction. rmem accepts whole-cache flushes at any address
  again, as before patch 0101. A refused flush leaves a line in the log
  (Lu-Fi/openimp#2139, #2619).
- T10-T31 kernel 3.10.14: a signal no longer ends a started IPU op (patch
  0123). The next op wrote STOP and RESET into the running one, which hung a
  T31 camera until the watchdog reset it; a kill hung a T21 the same way
  (Lu-Fi/openimp#2640).
- thingino-button / kernel 3.10: a lost key release can no longer arm the
  20 s factory reset. XBurst1 GPIO both-edge emulation re-arms until the pin
  level is stable, gpio-keys re-checks a pressed key every 50 ms, and
  thingino-button drops holds the kernel no longer reports and measures
  holds with the monotonic clock. S15thingino-button records the real pid
  (`-s` instead of `-d`) and `stop`/`restart` no longer leave a daemon
  behind. See docs/thingino/reset-button.md.
