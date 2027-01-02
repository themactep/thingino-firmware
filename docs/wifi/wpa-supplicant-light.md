Light wpa_supplicant
====================

`BR2_PACKAGE_THINGINO_WPA_SUPPLICANT_LIGHT` (menu: Thingino wpa_supplicant
overrides) builds a small wpa_supplicant for 8 MB flash images. It is off by
default; a build without it is unchanged.

Enable it in a camera defconfig or a `local.fragment`:

```
BR2_PACKAGE_THINGINO_WPA_SUPPLICANT_LIGHT=y
# default backend, WPA2-PSK and SAE:
BR2_PACKAGE_THINGINO_WPA_SUPPLICANT_LIGHT_TLS_MBEDTLS=y
# or the smallest one, WPA2-PSK only:
# BR2_PACKAGE_THINGINO_WPA_SUPPLICANT_LIGHT_TLS_INTERNAL=y
```

### What it keeps

The feature list is `package/thingino-wpa_supplicant/wpa_supplicant-light.config`;
the override appends the backend lines.

| Feature | Light | Default build |
|---|---|---|
| nl80211 driver | yes | yes |
| WEXT driver | only if a Wi-Fi driver selects `BR2_PACKAGE_WPA_SUPPLICANT_WEXT` | same |
| WPA2-PSK station | yes | yes |
| SAE (WPA3-Personal) | mbedtls backend only | no (`WPA3` is not selected) |
| AP mode (`mode=2`, setup portal, Wi-Fi AP mode) | yes | yes |
| bgscan `simple` (roaming in `wlan configure`) | yes | yes |
| control interface (`wpa_cli`, webui scans) | yes | yes |
| P2P | no | yes (comes with AP support) |
| autoscan | no | yes |
| debug output (`-d`, `-dd`, `-s`) | no (`CONFIG_NO_STDOUT_DEBUG`, no `DEBUG_SYSLOG`) | yes |
| config write-back (`wpa_cli save_config`) | no (`CONFIG_NO_CONFIG_WRITE`) | yes |

Decisions:

- Syslog: `S38wpa_supplicant` starts wpa_supplicant with `-B` and without
  `-s`, so the default build compiles `DEBUG_SYSLOG` but never uses it.
  The light build drops both the syslog code and all debug strings; the
  init script needs no change. Do not add `-s`: without `DEBUG_SYSLOG`
  wpa_supplicant rejects the option and does not start. Connection events
  still reach `wpa_cli` monitors over the control interface.
- Config write-back: Thingino writes `/etc/wpa_supplicant.conf` itself
  (`wlan`, the setup portal `api.cgi`, the webui network page); nothing
  calls `save_config` or changes networks through wpa_supplicant, so the
  light build leaves the writer out. `update_config=1` in the file is
  accepted and has no effect.
- autoscan: no Thingino config or script sets `autoscan=`; roaming uses
  `bgscan="simple:..."`, which stays.

### Crypto backends

- `mbedtls`: wpa_supplicant 2.12 has no mbedtls backend. The OpenWrt
  hostapd patches 110-149 add it (`package/thingino-wpa_supplicant/mbedtls-patches/`,
  OpenWrt 571bfe73483f99db2f062eea13222155ab0ee35c, by Glenn Strauss, David Bauer and Karsten Sperling,
  BSD-3-Clause like hostap). Only the hostapd/ and tests/ hunks are dropped,
  because the release tarball has neither tree. The patches are applied only
  with this backend. mbedtls is already on most images (libcurl, uhttpd).
- `internal`: smallest. The internal crypto has no elliptic-curve code, so
  SAE cannot be built with it.

### libnl

wpa_supplicant links only `libnl-3` and `libnl-genl-3`. With the light option a
target-finalize hook (`libnl-trim.sh`) removes `libnl-route-3`, `libnl-nf-3`,
`libnl-idiag-3`, `libnl-xfrm-3` and `libnl-cli-3`, unless an ELF file on the
target lists one of them in `DT_NEEDED` (then that library and its libnl
dependencies stay and the build log says so). Host test:
`package/thingino-wpa_supplicant/tests/libnl-trim.sh`.
