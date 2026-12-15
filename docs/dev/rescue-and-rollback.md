# Rescue AP and network apply-confirm

See [`networking.md`](networking.md) for the full networking paper and
troubleshooting guide.

Two safety layers for a camera that has become unreachable: a secured rescue
access point and automatic rollback of network configuration changes.

## Rescue AP

The rescue AP brings up the regular WebUI (`/var/www`, not the captive portal)
on a dedicated subnet so a locked-out camera can be fixed without serial or a
factory reset. The open portal remains only for a camera with no credentials
(first boot / factory reset). The rescue scripts (`S42rescue`, `rescue`,
`rescue-psk`) are installed by the WiFi package, so images without WiFi do not
ship them.

### Triggers

- **Automatic (boot only):** after `rescue.timeout` seconds (default 180)
  without a usable uplink (no non-loopback interface with a non-link-local
  address and a default route). Once an uplink has been established,
  automatic rescue is disarmed until reboot so a mid-session outage does not
  bring up the AP. Disabled while the boot-time network apply-confirm health
  check is running and when the WiFi config mode is `portal` or `ap`.
- **Explicit:** hold the reset button for 8 s (chime at 7 s). This replaces the
  old 5 s `wlan reset; reboot` action. `wlan reset` (alias `wlanreset`) runs
  the same trigger. Also `rescue on` / `rescue off` / `rescue status`.

Explicit trigger latches the AP until reboot or `rescue off`. The automatic
trigger cycles: AP for `rescue.ap_time` (default 600 s), then normal wireless
retry for `rescue.retry_time` (default 120 s). The AP window is held while a
client has a reachable neighbour entry. If an uplink returns, rescue mode exits
and normal networking resumes and automatic rescue stays disarmed until the
next boot. `rescue.enabled` (default true) disables only the automatic trigger.

### Access

- SSID: `THINGINO-RESCUE-<suffix>`, where `<suffix>` is the four-hex serial
  tail used in the default hostname (e.g. `THINGINO-RESCUE-f8a3`), so multiple
  cameras in rescue are distinguishable.
- WPA2-PSK passphrase: `thingino<root password>`; on a pristine image the root
  password is `root`, giving `thinginoroot`.
- Rescue subnet: `172.16.1.1/24`, DHCP range `.10`-`.100`, DNS for
  `thingino.local` and `hostname.local`; open `http://thingino.local/` or
  `http://172.16.1.1/` and log in with the root password through the regular
  WebUI.
- `/run/portal_mode` is never set in rescue mode; `uhttpd` is restarted with
  the normal `/var/www` docroot.

### PSK storage and refresh

`/etc/rescue.psk` (mode 600, overlay-persisted) stores the derived PMK, the
SSID it was derived for, and the root shadow hash it came from. The plaintext
root password is never stored. `/usr/sbin/rescue-psk` manages it:

- `update <password>` recomputes the PMK with `wpa_passphrase` and rewrites the
  file only when the shadow hash changed (no flash write on repeated logins).
- `ensure` bootstraps the file at boot when the root shadow hash matches the
  default password `root`.
- `check`/`get`/`get-ssid` refuse to provide a PMK if the current root shadow
  hash no longer matches the stored one, so a stale passphrase is never
  advertised.

Password-change paths call `rescue-psk update`: `/usr/sbin/chpasswd` and
`/usr/bin/passwd` are wrappers around the BusyBox applets that capture the
plaintext root password before hashing, and `login.cgi` refreshes on every
successful root login. The login path also repairs hashed-only changes
(`chpasswd -e` from the portal API) on the next WebUI login.

## Network apply-confirm

Network changes through `json-config-network.cgi`, `wlan configure`, and the
portal provisioning API are followed by an automatic health check after reboot
(no user confirmation step).

1. `netcfg begin` snapshots the current network config into
   `/etc/netcfg/prev.tar` and writes `/etc/netcfg/pending` (`staged`). A
   second save before reboot keeps the original snapshot (last known-good).
2. On boot `S42netcfg` runs `/usr/sbin/netcfg check` in the background. It
   changes the marker to `checking` and has `network.apply_timeout` seconds
   (default 120) to pass the health check. Saving network config again resets
   the marker to `staged`, which aborts a running check until the next boot.
3. Health check: a usable uplink (address + default route) plus either a ping
   to the default gateway, an `ip neigh` entry proving the gateway is reachable
   on-link, or a ping to `network.probe_target` when configured.
4. Pass: remove the marker and snapshot. Timeout: restore the snapshot
   (removing files that did not exist before), remove the marker, sync, reboot.

Snapshot paths: `/etc/network/interfaces`, `/etc/network/interfaces.d`,
`/etc/wpa_supplicant.conf`, `/etc/default/resolv.conf`, `/etc/hostname`,
`/etc/hosts`, and the persistent config (`/etc/thingino.user.json` on the
split MTD layout, `/etc/thingino.json` otherwise). Add firewall config paths to the list in
`netcfg` when a local firewall is introduced; rescue mode must also bypass it
for the rescue subnet.

While `/etc/netcfg/pending` is in the `checking` state (boot-time apply-confirm),
the automatic rescue timeout does not arm, so a bad apply reverts first; the
explicit 8 s trigger still works. A save made while already in rescue holds
the AP until reboot.
