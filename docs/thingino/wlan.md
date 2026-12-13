wlan
====

`wlan` is a command-line utility for managing the Wi-Fi interface on Thingino
devices. It provides commands for configuring credentials, querying connection
status, reading signal strength and temperature, and accessing the low-level
driver CLI on supported modules.

Usage
-----

```
wlan <command> [arguments]
```

Commands
--------

### setup

Launches an interactive wizard to configure Wi-Fi credentials.

```
wlan setup
```

Prompts for an SSID, a password (8–64 characters), and optionally enables
access point (AP) mode. On completion it writes `/etc/wpa_supplicant.conf`
and asks you to reboot for changes to take effect.

### configure

Creates a WPA supplicant configuration file non-interactively.

```
wlan configure <ssid> <password> [ap]
```

- `<ssid>` – Wi-Fi network name.
- `<password>` – Wi-Fi password (8–64 characters).
- `ap` – Optional. When provided, the device is configured as a soft access
  point on channel 1 (2412 MHz) using WPA2-PSK/CCMP.

The configuration is written to `/etc/wpa_supplicant.conf`.

### info

Displays connection details for the `wlan0` interface.

```
wlan info
```

Support varies by driver family:

| Driver family | Output                            |
|---------------|-----------------------------------|
| ATBM          | `iwpriv wlan0 common get_ap_info` |
| MediaTek      | `iwconfig wlan0`                  |
| Realtek       | `iwconfig wlan0`                  |
| Others        | Not supported                     |

### rssi

Displays the current received signal strength indicator (RSSI) in dBm.

```
wlan rssi
```

Support varies by driver family:

| Driver family | Notes                              |
|---------------|------------------------------------|
| ATBM          | Reads via `iwpriv`                 |
| MediaTek      | Reads via `iwconfig`               |
| Realtek       | Reads via `iwconfig`               |
| SSV           | Reads via `/proc/ssv/phy0/ssv_cmd` |
| AICSemi       | Not supported yet                  |
| Broadcom      | Not supported yet                  |
| HiSilicon     | Not supported yet                  |

### temp

Displays the wireless module junction temperature in °C.

```
wlan temp
```

Currently only supported on **ATBM** modules (via `iwpriv wlan0 common get_tjroom`).
All other driver families report "not supported".

### cli

Sends a raw command to the wireless driver CLI interface.

```
wlan cli <command>
```

Supported driver families:

| Driver family | Command file                        |
|---------------|-------------------------------------|
| ATBM          | `/sys/module/atbm*/atbmfs/atbm_cmd` |
| SSV           | `/proc/ssv/phy0/ssv_cmd`            |

Running `wlan cli` without arguments prints usage information.

### reset

Removes all stored Wi-Fi credentials.

```
wlan reset
```

Deletes `/overlay/etc/wpa_supplicant.conf` together with the
`/etc/wpa_supplicant.unverified` and `/etc/wpa_supplicant.failed` marks described in
[New networks are verified](#new-networks-are-verified).

New networks are verified
-------------------------

A wrong password or a typo in the network name would otherwise leave the
camera unreachable: it keeps retrying the client network and the
configuration portal never comes back. To avoid that, a network the camera
has not joined yet is put on probation.

1. `wlan configure` (also used by the configuration portal) creates
   `/etc/wpa_supplicant.unverified` when the new SSID or key differs
   from the current configuration.
2. On boot, `S38wpa_supplicant` sees the mark and gives the network
   180 seconds to associate (`wpa_state=COMPLETED` in `wpa_cli status`).
3. If it associates, the mark is removed and the network is kept for good.
   A network that has worked once is never removed by this check, so a
   later router outage is harmless.
4. If it does not, the configuration is deleted, the SSID is written to
   `/etc/wpa_supplicant.failed`, the "connection failed" sound plays
   and the camera reboots into the configuration portal. The portal shows
   which network could not be joined and fills in its name, so only the
   password has to be entered again.

Credentials from `uenv.txt` (`wlan_ssid`, `wlan_pass`) take part as well. An
unchanged network keeps its state. Credentials that already failed are
recognised by a checksum stored in `wpa_supplicant.failed` and are not
applied again, so a wrong `uenv.txt` cannot cause a reboot loop; correct the
file on the SD card, or enter the network in the portal.

If a wired uplink is found and Wi-Fi is stopped on purpose, the check ends
and resumes on the next start of Wi-Fi. If something else reboots the camera
before the 180 seconds are up (netwatch, a crash, a power cut), the boots on
probation are counted; from the fourth boot on the network gets only 30
seconds, so this cannot become an endless reboot loop.

Cameras configured before this check, and networks set without
`wlan configure`, carry no mark and behave as before.

Shortcut commands
-----------------

The following symlinks to `wlan` are available as convenience aliases:

| Alias       | Equivalent to   |
|-------------|-----------------|
| `wlancli`   | `wlan cli`      |
| `wlaninfo`  | `wlan info`     |
| `wlanreset` | `wlan reset`    |
| `wlanrssi`  | `wlan rssi`     |
| `wlansetup` | `wlan setup`    |
| `wlantemp`  | `wlan temp`     |

Supported Wi-Fi driver families
--------------------------------

The script is compiled with one of the following driver families selected at
build time via Buildroot `@if WIFI_FAMILY_*@` preprocessor directives:

| Token           | Vendor / Family |
|-----------------|-----------------|
| `WIFI_FAMILY_AIC`  | AICSemi      |
| `WIFI_FAMILY_ATBM` | AltoBeam     |
| `WIFI_FAMILY_BCM`  | Broadcom     |
| `WIFI_FAMILY_HI`   | HiSilicon    |
| `WIFI_FAMILY_MTK`  | MediaTek     |
| `WIFI_FAMILY_RTL`  | Realtek      |
| `WIFI_FAMILY_SSV`  | SSV          |

Notes
-----

- All commands that operate on the interface first verify that `wlan0` exists.
  If the interface is absent the command exits with an error.
- `wlan setup` and `wlan configure` write directly to `/etc/wpa_supplicant.conf`.
  Use `wlan reset` to remove the configuration and revert to a blank state.
- A device reboot is required after changing Wi-Fi credentials.
