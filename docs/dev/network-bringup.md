# Dynamic network bring-up

For the full design paper, rationale, failure cookbook and configuration
reference, see [`networking.md`](networking.md).

How a Thingino camera brings up networking: wired Ethernet, USB Ethernet,
wireless, or any combination of them.

## Goals

- Interface config is data: `/etc/network/interfaces.d/<iface>` (`static` or
  `dhcp`), the same files the WebUI writes.
- Link state and interface appearance are event-driven. No fixed sleep loops.
- Wired and wireless can be active at the same time; wired is preferred by
  route metric (100 vs 200). DHCP already adds those metrics, and an
  `if-up.d` hook normalises static default routes.
- Captive portal only runs when there is no usable uplink.
- A build-time flag or the `network.wired_policy` runtime key can make WiFi
  yield to a wired uplink instead (see Policy).

## Components

### Link manager (`/etc/init.d/S41ifplugd`)

Runs one `ifplugd -M -f -I -i <iface>` instance per non-wireless netdev.
`-M` makes ifplugd wait for an interface that does not exist yet and react to
its creation/destruction through netlink; `-f` keeps it alive when link
detection fails; `-I` keeps it alive when the action script returns non-zero.
Carrier is polled every second.

- At start it scans `/sys/class/net` and the `auto` stanzas in the interface
  config, then starts an instance for each non-wireless interface.
- `add <iface>` / `remove <iface>` are called by the mdev net uevent hook.
- `remove` stops the instance, runs `ifdown`, and removes a transient stanza.

### Hotplug hook (`/usr/sbin/netdev-event`)

An `$SUBSYSTEM=net` rule in `/etc/mdev.conf` runs it for every netdev
`add`/`remove` uevent. It ignores events before `/run/network.ready`
(S40network), skips wireless interfaces, writes a transient DHCP stanza to
`/run/interfaces.d/<iface>` when the name is not declared anywhere, and
delegates to the link manager. `/etc/network/interfaces` sources
`/run/interfaces.d` for this.

Gadget interfaces (`usb0` from `USB_DIRECT_NCM/CLIENT`) are not identified by
name: host USB adapters can also be named `usb0` (CDC-NCM in the 3.10 kernel
has no `FLAG_ETHER`; CDC-ETHER gets `usb%d` when its MAC is locally
administered). The arbiter checks `/sys/class/net/<iface>/uevent` for
`DEVTYPE=gadget` instead.

### Action (`/etc/ifplugd/ifplugd.action`)

Calls `ifup <iface>` on link up and `ifdown <iface>` on link down, then
notifies the arbiter. It always exits 0.

### Arbiter (`/usr/sbin/netarbiter`)

Idempotent, fast, never sleeps while holding the lock. Invoked by
`ifplugd.action`, the udhcpc DHCP hooks, `S40network`, and `netdev-event`.
It computes:

- `wired_up`: any non-`lo`, non-wireless netdev with `carrier=1`, no
  `DEVTYPE=gadget`, and a non-link-local IPv4 or global IPv6 address;
- `wifi_mode`: `portal`, `ap` or `client`, from `/etc/wpa_supplicant.conf`
  (same rules as `S38wpa_supplicant`).

Slow radio work runs in a background worker serialized by
`/run/net_action.lock`; when it finishes it calls the arbiter again.

### Wireless lifecycle (`/usr/sbin/net-wifi`)

Rendered by the wifi package. Performs the radio actions the arbiter asks for:

- `start-portal` / `confirm-portal` / `stop-portal` wrap `S38wpa_supplicant`.
- `start-wireless` brings the radio up (`S36wireless`, `S38wpa_supplicant`,
  `ifup` on the wireless stanza when not in AP/portal mode).
- `stop-wireless` stops the supplicant and radio, unloads the WLAN module and
  detaches MMC1, for the `yield` policy.

### Boot order

- `S36wireless` and `S38wpa_supplicant` unchanged: hardware, module,
  supplicant / AP / portal preparation.
- `S40network` brings up `lo`, creates `/run/interfaces.d`, touches
  `/run/network.ready`, starts the link manager (or, without ifplugd,
  `ifup`s present non-wireless auto interfaces), `ifup`s wireless STAs unless
  in AP/portal mode, and runs one arbiter pass.
- `S41ifplugd` starts the per-interface ifplugd instances.

`S40wired-gateway` is removed.

## Policy

`network.wired_policy` in `/etc/thingino.json` selects the WiFi behaviour when
a wired uplink is usable:

- `coexist` (default): WiFi stays up; wired wins by route metric. A captive
  portal is stopped while wired is usable and started again when wired goes
  away.
- `yield`: the WiFi link is torn down while wired is usable and restored when
  it disappears. The portal is naturally stopped with it.

Without the JSON key the arbiter reads `WIRED_POLICY` from
`/etc/default/network`, which is rendered at build time. Set it with
`CONFIG_PACKAGE_WIFI_WIRED_POLICY_YIELD=y` (Kconfig
`BR2_PACKAGE_WIFI_WIRED_POLICY_YIELD`) for images that should default to
`yield`. At runtime:

```
jct /etc/thingino.json set network.wired_policy yield
jct /etc/thingino.json set network.wired_policy coexist
```

## Metrics and DNS

- DHCP metrics (udhcpc default script): wired 100, wireless 200.
- Static default routes are normalised by `/etc/network/if-up.d/metric`:
  wireless 200, everything else 100.
- DHCP DNS answers are stored per interface in `/run/resolv.d/<iface>` and
  composed into `/tmp/resolv.conf` by `/usr/sbin/resolv-sync` with wired
  interfaces first. Static interfaces use `/etc/default/resolv.conf` through
  the same path. Cleanup runs from the `if-post-down.d` hook and the udhcpc
  `deconfig` event.

## Debugging

```
logread | grep -E 'netarbiter|ifplugd|S40network|S41ifplugd|net-wifi'
ls -l /sys/class/net/
cat /run/ifstate
ls -l /run/ifplugd/
grep -H . /sys/class/net/*/uevent | grep DEVTYPE
cat /tmp/resolv.conf
```

## Recovery

See `docs/dev/rescue-and-rollback.md` for the secured rescue AP (WebUI at
`http://thingino.local/`), the reset-button trigger, and automatic rollback of
network config changes.
