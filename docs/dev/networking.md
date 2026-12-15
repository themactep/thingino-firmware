# Thingino networking: link manager, arbiter, rescue AP and apply-confirm

This is the full paper for the Thingino networking rework. It is written for
people who knew the old flow (one-shot `ifup -a`, `S40wired-gateway` sleep
loops, `ifplugd` only on `eth0`) and need to understand why the new pieces
exist, how they fit together, and what to do when something goes wrong.

Quick references:

- Design summary: [`network-bringup.md`](network-bringup.md)
- Rescue and rollback summary: [`rescue-and-rollback.md`](rescue-and-rollback.md)
- Reset button mapping: [`../thingino/reset-button.md`](../thingino/reset-button.md)

---

## 1. Why the old design was fragile

The old boot path tried to bring everything up once, at a fixed moment in
`S40network`:

1. `S36wireless` powered the radio and loaded the driver.
2. `S38wpa_supplicant` started `wpa_supplicant`, an AP, or the captive portal.
3. `S40network` ran `ifup -v -a`.
4. `S40wired-gateway` woke up in the background, polled for 10 s (then 50 s
   more while the portal was up) for a wired route, and if it found one it
   stopped Wi-Fi with `rmmod` plus `mmc 1 -r`.
5. `S41ifplugd` watched exactly one interface, `eth0`, with `-M -l`.

That failed in several independent ways:

- **USB enumeration race.** The USB-Ethernet driver (`asix`, `cdc_ether`,
  `cdc_ncm`, `usbnet`) is loaded as a module by `S11modules`, but the adapter
  is enumerated asynchronously by the USB core. `ifup -a` ran before the
  netdev existed, failed on that interface, and nothing retried when the
  netdev appeared a second later. On this kernel `cdc_ncm` has no
  `FLAG_ETHER`, so a host-mode adapter lands as `usb0`, not `eth0`;
  `cdc_ether` with a locally-administered MAC also lands as `usb%d`.
- **Name assumptions.** `S40wired-gateway` and `S41ifplugd` assumed wired
  interfaces were `eth0`/`usb0` and that `usb0` was a gadget, while host
  adapters can also be `usb0`. A second USB adapter or a board with GMAC plus
  a dongle could arrive as `eth1`, which nothing watched.
- **Fixed sleeps as policy.** A 10 s/50 s probe cannot distinguish "no cable",
  "cable present but DHCP slow", "USB adapter not enumerated yet", and "wrong
  static IP". It guessed.
- **Destructive Wi-Fi teardown.** Finding a wired uplink unloaded the WLAN
  module and sent `mmc 1 -r`, which is slow to undo and made failover
  between wired and wireless unreliable.
- **One-shot portal logic.** Captive portal only existed for a camera with no
  credentials. A configured camera with wrong credentials, a wrong static IP,
  or a firewall lockout had no recovery path except serial or the reset
  button (which wiped credentials and repeated the portal).

The new design is event-driven and separates four concerns that used to be
mixed together:

| Layer | Owner | What it decides |
|---|---|---|
| Hardware bring-up | `S05usb`, `S11modules`, `S36wireless` | GPIO, MMC/SDIO, modules, radio |
| Interface config | `/etc/network/interfaces.d/` | static vs DHCP, addresses, gateway, metric |
| Link state | `S41ifplugd` + `ifplugd.action` + `netdev-event` | when an interface is up, down, added or removed |
| Policy | `netarbiter` | wired vs wireless, portal suppression, yield/coexist |
| Recovery | `S42rescue`, `S42netcfg` | rescue AP, apply-confirm rollback |

---

## 2. Mental model

### 2.1 Events, not sleeps

Nothing in the new path waits a fixed number of seconds for the network to
"settle" and then assumes it is up. Everything is triggered by an event:

- `ifplugd -M` uses netlink (`RTM_NEWLINK`/`RTM_DELLINK`) to notice an
  interface appearing or disappearing, and polls carrier every second.
- `mdev` gets netdev `add`/`remove` uevents (`SUBSYSTEM=net`) and calls
  `/usr/sbin/netdev-event`.
- `udhcpc` hooks run when a lease is bound, renewed, or deconfigured.
- `ifplugd.action` calls `ifup`/`ifdown` and notifies the arbiter.
- `netcfg` and `rescue` are the only components with timers, and they are
  explicit deadlines/states, not guesses about how long DHCP will take.

### 2.2 Interfaces are configuration data

`/etc/network/interfaces.d/<iface>` is the single source of truth for how an
interface gets an address. The WebUI writes these files; the CLI can write
them; the scripts only read them. Examples:

```
auto eth0
iface eth0 inet static
	address 192.168.88.35
	netmask 255.255.255.0
	gateway 192.168.88.1
	broadcast 192.168.88.255
	metric 100

auto wlan0
iface wlan0 inet dhcp
	dhcp-v6-enabled true

auto usb0
iface usb0 inet dhcp
```

Interfaces that were explicitly disabled by the WebUI carry `#auto <iface>`
while their `iface` stanza remains; the link manager only manages interfaces
that have a real `auto` line.

`/etc/network/interfaces` contains:

```
source-dir /etc/network/interfaces.d
source-dir /run/interfaces.d
```

`/run/interfaces.d` is where transient DHCP stanzas are created for
hot-plugged adapters whose name was never declared anywhere. Because `/run` is
tmpfs, they do not survive a reboot.

### 2.3 What "uplink" means

There are two slightly different predicates, on purpose:

- **`iface_is_uplink` (arbiter, wired policy):** non-loopback, not wireless,
  not a USB gadget (`DEVTYPE=gadget` in `/sys/class/net/<iface>/uevent`),
  carrier is up, and it has a non-link-local IPv4 or global IPv6 address.
  This is the "real wired uplink" that controls Wi-Fi policy.
- **`uplink_present` (rescue watcher, apply health):** any non-loopback
  interface with a usable address and a default route. This includes Wi-Fi
  and USB gadget links. It answers "is this camera connected to *something*".

A gadget interface is detected by sysfs type, never by name. The gadget
ethernet driver sets `DEVTYPE=gadget`; host USB adapters do not. This is the
only reliable way to tell a host adapter named `usb0` from a USB-NCM gadget
named `usb0`.

### 2.4 Route metrics

Wired is preferred over wireless through route metrics, not by killing one
radio:

- wired (and unknown wired-like) metric **100**
- wireless (`wlan*`, `wl*`, `ap*`, `ra*`) metric **200**

DHCP derives these in the `udhcpc` default script. Static routes are
normalized by `/etc/network/if-up.d/metric`, which rewrites a default route
on the interface if it has no metric or the wrong one. WebUI static stanzas
also emit `metric 100`/`metric 200` explicitly. When wired goes away, the
wireless default route is already present and takes over immediately.

---

## 3. Boot sequence

`rcS` runs `S*` scripts in numeric order. The relevant order:

| Script | Role in the new flow |
|---|---|
| `S00thingino-config` | Builds the merged `/etc/thingino.json` view from image + `/etc/thingino.user.json` |
| `S05usb` | USB power GPIO / role setup (unchanged) |
| `S11modules` | Loads kernel modules, including `/etc/modules.d/50-usbnet` |
| `S30mdev` | Sets the hotplug helper and runs `mdev -s`; the net uevent rule is active from here |
| `S36wireless` | WLAN GPIO, SDIO/MMC insert, WLAN module load (unchanged) |
| `S38wpa_supplicant` | Determines portal/AP/client from `/etc/wpa_supplicant.conf` and starts/prepares the wireless mode |
| `S40network` | Brings up `lo`, creates `/run/interfaces.d` and `/run/resolv.d`, touches `/run/network.ready`, starts the link manager (or fallback `ifup`s present non-wireless autos), `ifup`s wireless STA unless in portal/AP mode, starts an arbiter pass |
| `S40settime` | NTP sync if a route already exists |
| `S41ifplugd` | Starts/ensures per-interface `ifplugd` instances (idempotent with `S40network`'s early start) |
| `S42netcfg` | If `/etc/netcfg/pending` exists, starts the boot-time apply-confirm health check |
| `S42rescue` | Starts the no-uplink rescue watcher and bootstraps the rescue PSK if the default root password is `root` |
| `S60uhttpd` | Starts the web server with the normal `/var/www` docroot, or the portal docroot if `/run/portal_mode` exists |

Why `S40network` starts the manager early and `S41ifplugd` runs again later:
wired interfaces should be brought up before rcS finishes, and the S41 script
remains the canonical service entry point. `S41ifplugd start` checks PID files
and is idempotent.

### 3.1 Boot with a hot-plugged adapter that enumerates after S40network

1. `S40network` starts `ifplugd -M` for every declared `auto` wired interface
   (`eth0`, `usb0`, ...). `ifplugd -M` waits for an interface that does not
   exist yet.
2. Later the adapter enumerates as `eth0` (or `usb0`, `eth1`, ...).
3. Netlink wakes `ifplugd`; it sees the interface appear, sets `IFF_UP`,
   detects the carrier, and runs `ifplugd.action eth0 up` after `delay_up`
   (0 s).
4. `ifup eth0` configures static/DHCP and starts the `udhcpc` client if DHCP.
5. If DHCP, the `bound` hook writes `/run/resolv.d/eth0` and notifies the
   arbiter; the arbiter logs the new lease as an event. If static, the
   `if-up.d` hooks have already run and the arbiter was notified by
   `ifplugd.action`.

An adapter that enumerates *before* `S40network` is caught by the initial
`/sys/class/net` scan in `S41ifplugd start`.

### 3.2 Boot with an undeclared adapter name (`eth1`, `usb1`)

1. The kernel sends a netdev uevent; `mdev.conf` matches `$SUBSYSTEM=net` and
   runs `/usr/sbin/netdev-event`.
2. Before `/run/network.ready` exists the hook exits immediately (early boot
   netdev uevents are handled by the boot scan instead).
3. On `add`, if the name is not declared in any config file, it writes a
   transient stanza to `/run/interfaces.d/<iface>`:
   ```
   auto eth1
   iface eth1 inet dhcp
   ```
   Then it calls `/etc/init.d/S41ifplugd add eth1`.
4. On `remove`, it calls `S41ifplugd remove eth1`, which stops the instance,
   runs `ifdown`, removes the transient stanza and `/run/resolv.d/<iface>`,
   and recomposes DNS.

---

## 4. Components in detail

### 4.1 `/etc/init.d/lib-network`

Shared shell helpers and constants. Sourced by the manager, arbiter, hooks,
rescue scripts and `netcfg`. It is not an init script.

Important functions:

| Function | Meaning |
|---|---|
| `is_wireless_iface <if>` | `/sys/class/net/<if>/wireless` or `phy80211`, or name pattern `wlan*`, `wl*`, `ap*`, `ra*` |
| `is_gadget_iface <if>` | `DEVTYPE=gadget` in `/sys/class/net/<if>/uevent` |
| `iface_is_ethernet_link <if>` | non-loopback, non-wireless, `/sys/class/net/<if>/type == 1` |
| `iface_carrier_up <if>` | `/sys/class/net/<if>/carrier` equals `1` |
| `iface_has_usable_addr <if>` | non-169.254 IPv4 or `scope global` IPv6 |
| `iface_is_uplink <if>` | wired uplink definition (see §2.3) |
| `iface_has_default_route <if>` | a default route in `ip route` or `ip -6 route` uses `dev <if>` |
| `uplink_present` | any non-loopback interface with usable address + default route |
| `list_auto_ifaces` | parse `auto` lines from `/etc/network/interfaces`, `interfaces.d`, `/run/interfaces.d` |
| `stanza_exists <if>` / `iface_is_auto <if>` | config presence / enabled check |
| `ensure_transient_stanza <if>` | create `/run/interfaces.d/<if>` DHCP stanza if no stanza exists |
| `wifi_config_mode` | `portal` / `ap` / `client` from `/etc/wpa_supplicant.conf` (same rules as S38) |
| `iface_default_metric <if>` | 200 for wireless names, 100 otherwise |
| `config_get_int` / `config_get_bool` | read an integer/boolean from `/etc/thingino.json` with fallback/default and validation |

Rescue constants: `RESCUE_SSID_PREFIX=THINGINO-RESCUE`, `RESCUE_IP=172.16.1.1`,
`RESCUE_NET=172.16.1.0`, DHCP range `.10`-`.100`, DNS aliases `thingino.local`
and `<hostname>` / `<hostname>.local`. `rescue_ssid()` appends the four-hex
serial tail (same suffix as the default hostname) to the prefix.

### 4.2 `S40network`

- Keeps the Ethernet PHY reset pulse from the old script
  (`gpio.eth.toggle`/`gpio.eth.pin`/`active_low`).
- Creates `/run/interfaces.d` and `/run/resolv.d`, brings up `lo`.
- Touches `/run/network.ready` to enable mdev netdev handling.
- If `/etc/init.d/S41ifplugd` exists, runs it; otherwise (images without
  `CONFIG_IFPLUGD`, e.g. USB gadget builds) `ifup`s present non-wireless auto
  interfaces directly.
- `ifup`s wireless auto interfaces only when neither `/run/portal_mode` nor
  `/run/wlan_ap_mode` is set. Portal/AP modes configure the interface
  themselves.
- Starts one `/usr/sbin/netarbiter boot` pass in the background.
- `stop` stops the manager and runs `ifdown -a`.

Note: `S40network` no longer runs `ifup -a` as a blanket operation.

### 4.3 `S41ifplugd` (the link manager)

This file is installed from `package/thingino-ethernet/files/S41ifplugd`
through the busybox override when `CONFIG_IFPLUGD=y` (enabled by
`thingino-ethernet` and host-mode `usbnet`).

For each interface it runs:

```
ifplugd -n -M -f -I -q \
  -r /etc/ifplugd/ifplugd.action \
  -i <iface> -t 1 -d 1
```

under `start-stop-daemon -b -m -p /run/ifplugd/<iface>.pid`. Flags:

- `-n`: foreground; `start-stop-daemon -b` backgrounds it and the `-m`
  pidfile belongs to `start-stop-daemon`, because this BusyBox has no
  `FEATURE_PIDFILE` for ifplugd.
- `-M`: monitor interface creation/destruction via netlink; wait for absent
  interfaces.
- `-f`: treat link detection errors as down instead of exiting.
- `-I`: ignore non-zero action exit status (the action script already exits
  0).
- `-q`: no down action when the daemon is stopped; the manager calls `ifdown`
  itself on removal.
- `-t 1`: one-second carrier poll.
- `-d 1`: one-second delay before down action.

Subcommands:

| Command | Behaviour |
|---|---|
| `start` | scan `/sys/class/net` for present Ethernet links with an auto/transient stanza; scan declared auto ifaces (so absent names get a waiting `-M` instance) |
| `stop` | stop all `/run/ifplugd/*.pid` instances |
| `add <if>` | ensure an enabled stanza or transient one, then start ifplugd |
| `remove <if>` | stop ifplugd, `ifdown`, remove `/run/interfaces.d/<if>` and `/run/resolv.d/<if>`, resync DNS |
| `list` | print interface and PID of running instances |

Disabled interfaces (`#auto eth0`) are not started. Declared interfaces with
no `auto` line are treated as manual and left alone.

### 4.4 `/etc/ifplugd/ifplugd.action`

```
ifplugd.action <iface> <up|down>
```

- `up` -> `ifup <iface> || true`
- `down` -> `ifdown <iface> || true`
- then `/usr/sbin/netarbiter "ifplugd:<iface>:<event>" &`
- always exits 0.

The `ifup`/`ifdown` is what makes the configured method (static or DHCP) take
effect at the moment the link is actually there.

### 4.5 `/usr/sbin/netdev-event` and the mdev rule

`overlay/etc/mdev.conf` contains:

```
$SUBSYSTEM=net 0:0 660 */usr/sbin/netdev-event
```

The mdev env rule matches `SUBSYSTEM=net`; `netdev-event` reads `ACTION` and
`INTERFACE`. It exits before `/run/network.ready`, ignores non-Ethernet links
and wireless links on `add`, creates transient stanzas, delegates to
`S41ifplugd`, and notifies `netarbiter`. On `remove` it skips wireless by
name and delegates cleanup.

### 4.6 `/usr/sbin/netarbiter`

The arbiter is called from `ifplugd.action`, `netdev-event`, the `udhcpc`
hooks, `S40network`, and rescue exit. It is fast, idempotent, and never
sleeps while holding its lock.

Algorithm:

1. Take an exclusive `flock` on `/run/netarbiter.lock`.
2. If `/run/rescue_mode` exists, log and return without touching wireless.
3. Compute `wired` (`wired_uplink_present`), `wifi_mode`
   (`wifi_config_mode`), and `policy` (`network.wired_policy` in
   `/etc/thingino.json`, else `WIRED_POLICY` in `/etc/default/network`,
   default `coexist`).
4. If `/run/portal_mode` is gone, remove `/run/net_portal_ready`.
5. Apply policy:
   - **`coexist`**: if wired is up and Wi-Fi is in portal mode, schedule
     `stop-portal`; if wired is down and portal was suppressed, schedule
     `start-portal`; if portal is prepared but not confirmed, schedule
     `confirm-portal`. If `/run/wired_wifi_stopped` still exists (left from
     `yield`), schedule `start-wireless` to restore coexist.
   - **`yield`**: if wired is up and `/run/wired_wifi_stopped` is absent,
     schedule `stop-wireless`; if wired is down and stopped flag exists,
     schedule `start-wireless`; if portal is prepared and not confirmed,
     schedule `confirm-portal`.
6. Release the arbiter lock.

Wi-Fi actions run in a background worker serialized by an exclusive `flock`
on `/run/net_action.lock`. The worker closes the arbiter lock fd, runs the
action, updates state flags, and on exit calls `netarbiter action-done` so
deferred state changes converge. Because the action lock is an `flock` on an
open fd, it disappears automatically if the worker is killed.

State flags:

| Flag | Meaning |
|---|---|
| `/run/portal_mode` | S38 has prepared/started the captive portal AP |
| `/run/net_portal_ready` | arbiter has asked S38 to confirm the portal (DHCP/DNS started) |
| `/run/portal_suppressed` | portal was stopped because a wired uplink became usable |
| `/run/wired_wifi_stopped` | `yield` policy tore Wi-Fi down; restore when wired goes away |
| `/run/net_action.lock` | `flock` serializing Wi-Fi lifecycle actions |
| `/run/netarbiter.lock` | `flock` serializing arbiter passes |

### 4.7 `/usr/sbin/net-wifi` (rendered by the wifi package)

Rendered from `package/wifi/files/net-wifi.in` with `WLAN_MODULE_NAME`,
`WLAN_STA_NETDEV`, `WLAN_AP_NETDEV` and the other wifi template vars. Actions:

| Action | Effect |
|---|---|
| `start-portal` | runs `/etc/init.d/S38wpa_supplicant start` |
| `confirm-portal` | runs `S38wpa_supplicant portal_confirmed` |
| `stop-portal` | runs `S38wpa_supplicant stop` |
| `start-wireless` | starts `S36wireless`, `S38wpa_supplicant`, `ifup`s wireless auto interfaces when not portal/AP |
| `stop-wireless` | stops `S38`, `S36`, unloads the WLAN module, removes SDIO card (`mmc 1 -r` for applicable hardware), restarts the web server |
| `resume-wireless` | used after rescue: avoids re-toggling WLAN GPIO/SDIO when the radio is still loaded; starts `S38`; `ifup`s wireless unless portal/AP; restarts web server in portal/AP mode |
| `start-rescue` | stops normal wireless/portal, removes portal/AP flags, brings up the rescue AP and DHCP/DNS, restarts the normal WebUI server |
| `stop-rescue` | kills rescue DHCP/DNS/supplicant, flushes the rescue address/route, brings the interface down |

`resume-wireless` exists because rescue mode does not unload the radio module
or remove the SDIO card. Calling `S36wireless start` again on a still-loaded
radio could re-run the GPIO/SDIO insert sequence, so `resume-wireless` only
runs `S36` if the STA netdev does not exist.

### 4.8 `S38wpa_supplicant`

Mostly unchanged. Mode selection is still:

- no `ssid=` or no `psk=` in `/etc/wpa_supplicant.conf` -> `portal`
- `mode=2` -> `ap`
- otherwise -> `client`

Changes:

- `credentials_from_card` calls `NETCFG_SKIP=1 wlan configure ...` so reading
  credentials from an SD card does not arm an apply-confirm transaction on
  every boot.
- `finish_portal` checks `/run/portal_mode` before and during its AP wait, and
  before starting DHCP/DNS, so a portal that is suppressed/dismissed while
  waiting cannot start servers behind the arbiter's back.

Portal remains the initial-provisioning mode only. A configured camera that
loses all connectivity no longer falls back to the open portal; it arms the
secure rescue AP instead.

### 4.9 DHCP, DNS and metric hooks

**`udhcpc/default.script`** sets route metrics:

- wireless names (`wlan*`, `wlp*`, `wls*`, `wl*`, `ap*`, `ra*`) -> 200
- wired names (`eth*`, `enp*`, `ens*`, `usb*`, `enx*`) -> 100
- fallback -> 100

**`udhcpc/default.script.d/dns`** writes per-interface files under
`/run/resolv.d/<interface>` on `bound`/`renew`, removes them on `deconfig`,
and calls `/usr/sbin/resolv-sync`.

**`udhcpc/default.script.d/netarbiter`** notifies the arbiter on
`bound`/`renew`/`deconfig`.

**`/etc/network/if-pre-up.d/static_dns`** seeds
`/run/resolv.d/<iface>` from `/etc/default/resolv.conf` for static interfaces
declared in `/etc/network/interfaces.d/<iface>`.

**`/etc/network/if-up.d/metric`** normalizes default route metrics for static
or any other default route that lacks one or has the wrong one. It preserves
`via` gateways and handles IPv4 and IPv6.

**`/etc/network/if-post-down.d/resolv`** removes the interface's DNS file and
recomposes DNS.

**`/usr/sbin/resolv-sync`** composes `/tmp/resolv.conf` from
`/run/resolv.d/*`:

- only files whose interface still exists in `/sys/class/net` are used
- wired interfaces come first, wireless second
- duplicate lines are suppressed (`grep -qxF`)
- if no interface files exist, `/etc/default/resolv.conf` is used as fallback

`/etc/resolv.conf` is a symlink to `/tmp/resolv.conf`, so composition is
invisible to consumers.

**`S05dns`** calls `resolv-sync` when present, keeping the old fallback for
older images.

---

## 5. Interface configuration reference

### 5.1 Where config lives

- `/etc/network/interfaces` — includes:
  ```
  source-dir /etc/network/interfaces.d
  source-dir /run/interfaces.d
  ```
- `/etc/network/interfaces.d/<iface>` — persistent per-interface config. The
  WebUI writes `eth0`, `wlan0`, `usb0`.
- `/run/interfaces.d/<iface>` — transient DHCP stanzas for undeclared
  hot-plugged adapters.
- `/etc/wpa_supplicant.conf` — Wi-Fi credentials/mode. `wlan configure` writes
  it; `wlan reset` no longer deletes it (see §8).
- `/etc/thingino.json` — user-visible settings (`thingino.user.json` on the
  split MTD layout). Network policy/timeouts live here.
- `/etc/default/network` — build-time default for `WIRED_POLICY`, rendered by
  `wifi.mk` from `BR2_PACKAGE_WIFI_WIRED_POLICY_YIELD`.

### 5.2 Static and DHCP

Static:

```
auto eth0
iface eth0 inet static
	address 192.168.88.35
	netmask 255.255.255.0
	gateway 192.168.88.1
	broadcast 192.168.88.255
	metric 100
```

DHCP:

```
auto wlan0
iface wlan0 inet dhcp
	dhcp-v6-enabled true
```

`metric` is optional; the `if-up.d/metric` hook will apply the class default
if missing. The WebUI emits metric for static stanzas; DHCP metrics come from
the udhcpc script.

### 5.3 Enabling/disabling an interface

- Enabled means a real `auto <iface>` line. The WebUI disables by turning
  that line into `#auto <iface>`.
- The link manager only starts instances for enabled interfaces (or creates a
  transient enabled stanza for a present Ethernet link with no stanza at all).
- A manual `iface` stanza with no `auto` line is left alone until explicitly
  brought up.

### 5.4 Transient stanzas

Any present Ethernet netdev with no stanza in `/etc` or `/run` gets a
run-only DHCP stanza when the manager scans or when mdev reports it. This is
what makes a second USB dongle (`eth1`, `usb1`) work out of the box without a
camera profile change.

A transient stanza is removed when the interface disappears.

---

## 6. Routing and DNS

### 6.1 Multiple default routes

Both wired and wireless can be up simultaneously (`coexist` policy). They
have separate default routes with metrics 100 and 200. Linux selects the
lowest metric when both are present and falls back to the wireless route when
the wired link disappears, without a DHCP restart.

Static route changes are visible to the arbiter only when an event fires. A
wired interface acquiring an address triggers `ifplugd.action` or a DHCP
hook, which notifies the arbiter.

### 6.2 DNS with two links

The old single `/tmp/resolv.conf` writer let the last DHCP renewal overwrite
the other link's DNS. The new model:

- each interface has `/run/resolv.d/<iface>`
- `/usr/sbin/resolv-sync` orders wired before wireless and deduplicates
- the result is written atomically to `/tmp/resolv.conf`

Changing DNS in the WebUI writes `/etc/default/resolv.conf`; static
interfaces seed per-interface files from it in `if-pre-up.d/static_dns`. If no
interface has a DNS file, the default file is used directly.

NTP and timezone DHCP hooks are unchanged (last applicable lease wins).

---

## 7. Wired/wireless policy

`network.wired_policy` in `/etc/thingino.json` accepts:

| Value | Behaviour when a wired uplink is usable |
|---|---|
| `coexist` (default) | Wi-Fi stays up; wired wins by metric; a captive portal is stopped and restarted when wired goes away |
| `yield` | Wi-Fi is torn down (`stop-wireless`) and restored when wired disappears |

If the JSON key is absent, `/etc/default/network` supplies the default
(`WIRED_POLICY=coexist` or `yield`) rendered at build time:

```
CONFIG_PACKAGE_WIFI_WIRED_POLICY_YIELD=y   # Kconfig
```

or

```
jct /etc/thingino.json set network.wired_policy yield
jct /etc/thingino.json set network.wired_policy coexist
```

The arbiter reacts immediately on the next event; changing the JSON key on a
live running camera does not trigger an event by itself — run
`/usr/sbin/netarbiter manual` or reboot.

### 7.1 Portal and AP modes

- **Portal mode** (`portal_mode`): S38 prepared the captive portal AP. If a
  wired uplink is usable, the arbiter stops the portal (`net-wifi stop-portal`)
  and records `portal_suppressed`; when wired is gone again it restarts the
  portal (`start-portal`, then `confirm-portal` starts DHCP/DNS). Portal is
  only used by a camera with no credentials (first boot or factory reset).
- **AP mode** (`wlan_ap_mode`): user-configured AP; the arbiter does not
  start/stop it for wired policy.
- **Client mode**: normal STA; both links coexist with metrics, or Wi-Fi
  yields under `yield`.

### 7.2 `rescue_mode`

While `/run/rescue_mode` exists, `netarbiter` returns early and does not
touch wireless policy. Rescue owns the radio until it exits.

---

## 8. Rescue AP

### 8.1 Triggers

1. **Automatic (boot only):** no `uplink_present` for `rescue.timeout`
   seconds (default 180) after boot. Once any usable uplink has been seen,
   automatic rescue is disarmed for the rest of the session so a mid-session
   outage does not expose an AP. Skipped when:
   - `rescue.enabled` is false
   - `/etc/netcfg/pending` is in `checking` state (apply-confirm owns the
     transition)
   - Wi-Fi config mode is `portal` or `ap`
2. **Explicit:** reset button hold:
   - 7 s: `chime_1` warning
   - 8 s: `/usr/sbin/rescue on` (latches until reboot or `rescue off`)
   - 20 s: `firstboot -f` factory reset
   - `wlan reset` / `wlanreset` now also runs `/usr/sbin/rescue on`
   - `/usr/sbin/rescue on|off|status`

The old 5 s `wlan reset; reboot` action is gone.

### 8.2 Lifecycle

- Explicit trigger (`rescue on` / button / `wlan reset`) writes
  `/run/rescue_latch` and enters the AP immediately (or at watcher start if
  the network layer is not ready yet). It stays latched until reboot or
  `rescue off`.
- Automatic trigger writes `/run/rescue_mode` without a latch. The watcher
  (`S42rescue` -> `rescue watch`) increments counters every 5 s:
  - no uplink for `rescue.timeout` -> enter rescue AP
  - in rescue: if uplink returns -> leave rescue and resume Wi-Fi
  - in rescue: if a client has a reachable neighbour entry -> reset AP timer
    (hold the AP)
  - AP elapsed >= `rescue.ap_time` (default 600) -> leave rescue, resume
    Wi-Fi, state becomes `retry`
  - retry elapsed >= `rescue.retry_time` (default 120) with no uplink ->
    enter rescue again
  - whenever an uplink is present (normal or leaving rescue), automatic
    arming is disabled until the next boot
- If rescue entry fails (e.g. invalid PSK), the watcher waits 60 s before
  retrying.
- A pending network config save while already in rescue holds the AP until
  reboot; a pending `checking` state while not in rescue suppresses automatic
  arming so rollback can happen first.

### 8.3 Network parameters

- SSID: `THINGINO-RESCUE-<suffix>` (serial-tail suffix, e.g.
  `THINGINO-RESCUE-f8a3`)
- WPA2-PSK passphrase: `thingino<root password>`; pristine image root
  password `root` -> `thinginoroot`
- Camera address: `172.16.1.1/24`
- DHCP server: `udhcpd` on the AP interface, range `172.16.1.10`-`.100`,
  lease file `/run/udhcpd-rescue.leases`
- DNS: `dnsd` on `172.16.1.1` answering `thingino.local`, `<hostname>`, and
  `<hostname>.local`
- Web UI: the regular `/var/www` WebUI, never the captive portal. Rescue
  removes `/run/portal_mode` and `/run/wlan_ap_mode` before restarting the web
  server, so `uhttpd` serves the normal docroot. Log in with the root password.

### 8.4 PSK management

`/usr/sbin/rescue-psk` manages `/etc/rescue.psk` (mode 600):

```
ssid=THINGINO-RESCUE-<suffix>
psk=<64 hex PMK>
shadow=<root shadow hash used to derive it>
```

Only the derived PMK is stored, never the plaintext root password.

Commands:

- `update <password>`: compute `wpa_passphrase "THINGINO-RESCUE-<suffix>" "thingino<password>"`
  via stdin, decode the 64-hex PMK, and write the file with the current SSID
  and root shadow hash. If the stored SSID and shadow hash already match and
  the file is valid it exits without writing (no flash wear on repeated logins).
- `ensure`: runs at boot; if the file is missing or stale and the root shadow
  hash is the default password `root`, creates `thinginoroot` for the current
  SSID.
- `check`: succeeds only if the file exists, the stored SSID matches the
  current `rescue_ssid()`, the PMK is a valid 64-hex string, and the stored
  shadow hash equals the current root shadow hash.
- `get` / `get-ssid`: used by the rescue AP startup; fail if `check` fails.

If the shadow hash or SSID no longer matches, rescue refuses to start and logs
`rescue PSK unavailable or stale` rather than advertising a passphrase that
does not match the current root password or network name.

Password-change integration:

- `/usr/sbin/chpasswd` is a wrapper around `/bin/busybox chpasswd`. For
  plaintext stdin it captures `root:<password>` before passing stdin to
  BusyBox and calls `rescue-psk update`. Encrypted `-e` and chroot `-R` calls
  pass straight through and cannot update the PSK.
- `/usr/bin/passwd` is a wrapper around `/bin/busybox passwd` for the plain
  interactive root password change; non-root, flags (`-a`, `-d`, `-l`, `-u`),
  and other users delegate to BusyBox.
- `/var/www/x/login.cgi` calls `rescue-psk update` on every successful root
  login, which repairs a PSK after a hashed-only password change or a change
  made through an unwrapped path.
- Covers WebUI password change, first-login `profile.d/chpasswd`, BLE
  provisioning, portal API plaintext, shell `chpasswd`/`passwd`, and WebUI
  login.

Limitation: `chpasswd -e` (hashed password only, used by the portal API when
a client hashes locally) cannot derive the PMK; the stale-shadow guard
disables rescue until the next root WebUI login refreshes it. A root password
longer than 55 characters makes `thingino<password>` exceed the WPA2 63-char
passphrase limit; derivation fails and rescue remains disabled.

---

## 9. Network apply-confirm

### 9.1 Transaction lifecycle

1. **Arm:** `/usr/sbin/netcfg begin` is called before network writes by:
   - `/var/www/x/json-config-network.cgi` (WebUI network settings)
   - `/var/www/x/api.cgi` (portal provisioning save)
   - `/usr/sbin/wlan configure` (unless `NETCFG_SKIP=1`, which S38 uses when
     loading credentials from an SD card)
   If no transaction is already pending, it creates:
   - `/etc/netcfg/prev.tar` — a tar of the current network config
   - `/etc/netcfg/pending` containing `staged`
   If a transaction is already pending, the original snapshot is kept (the
   last known-good state) and the marker is reset to `staged`. A running
   health check sees the marker change and aborts, deferring to the next boot.
2. **Apply at boot:** on the next boot, `S42netcfg` sees
   `/etc/netcfg/pending` and starts `/usr/sbin/netcfg check` in the
   background. It changes the marker to `checking` and gets
   `network.apply_timeout` seconds (default 120, minimum 10).
3. **Health check:** `uplink_present` must pass and either:
   - `network.probe_target` is configured and answers an ICMP ping, or
   - a default route has a `via` gateway that answers an ICMP ping, or has an
     `ip neigh` entry in `REACHABLE`/`STALE`/`DELAY`/`PROBE`/`PERMANENT`
     state (ARP proves on-link reachability when the router blocks ICMP), or
   - a default route exists without a gateway (point-to-point/on-link).
4. **Commit:** on health success, `pending` and `prev.tar` are removed and
   logged. Nothing else is required from the user.
5. **Rollback:** on deadline expiry, the checker verifies `prev.tar` is
   readable, removes every snapshotted path, extracts `prev.tar` over `/`,
   removes the marker and snapshot, `sync`, and `reboot -f`.

### 9.2 Snapshot contents

Persistent config paths:

- `/etc/network/interfaces`
- `/etc/network/interfaces.d/`
- `/etc/wpa_supplicant.conf`
- `/etc/default/resolv.conf`
- `/etc/hostname`
- `/etc/hosts`
- `/etc/thingino.user.json` when `/rom/etc/thingino.json` exists (split MTD
  layout), otherwise `/etc/thingino.json`

`/etc/thingino.json` is a tmpfs bind-mount of the merged runtime config on
the split layout; it is not snapshotted there, only the persistent delta.

When a local firewall config is added, add its paths in `netcfg` and make
rescue mode bypass/allow the rescue subnet.

### 9.3 Interaction with rescue

- While `/etc/netcfg/pending` is `checking`, the rescue watcher does not arm
  the automatic rescue AP; a failed apply rolls back and reboots instead.
- If rescue is already active and a new network config save happens (marker
  `staged`), the rescue AP is held until reboot.
- An explicit 8 s trigger / `rescue on` always works even with a pending
  transaction.
- Saving network config from the rescue WebUI follows the same transaction:
  on reboot, healthy new config commits; unhealthy config restores the
  pre-rescue config and reboots (which may arm automatic rescue again after
  `rescue.timeout` if the restored config is still unreachable).

---

## 10. Saved state and files reference

Runtime state (tmpfs `/run`):

| Path | Owner | Meaning |
|---|---|---|
| `/run/network.ready` | S40network | mdev net events may act |
| `/run/ifplugd/<iface>.pid` | S41ifplugd | ifplugd instance PID |
| `/run/ifstate` | BusyBox ifupdown | configured interfaces |
| `/run/interfaces.d/` | netdev-event / manager | transient DHCP stanzas |
| `/run/resolv.d/<iface>` | DNS hooks | per-interface DNS servers |
| `/run/netarbiter.lock` | netarbiter | arbiter serialization |
| `/run/net_action.lock` | netarbiter worker | Wi-Fi action serialization |
| `/run/portal_mode` | S38 | captive portal prepared/active |
| `/run/net_portal_ready` | netarbiter | portal confirmation requested |
| `/run/portal_suppressed` | netarbiter | portal stopped for wired uplink |
| `/run/wired_wifi_stopped` | netarbiter | yield policy stopped Wi-Fi |
| `/run/rescue_latch` | rescue | explicit rescue latch |
| `/run/rescue_mode` | rescue | rescue AP active |
| `/run/rescue_iface` | net-wifi | AP interface for client detection |
| `/run/rescue.lock` | rescue | rescuer serialization |
| `/run/rescue-watch.pid` | S42rescue | watcher PID |
| `/run/netcfg-check.pid` | S42netcfg | health checker PID |
| `/run/wpa_supplicant.rescue.conf` | net-wifi | rescue AP supplicant config (mode 600) |
| `/run/wpa_supplicant.rescue.pid` | wpa_supplicant | rescue supplicant PID |
| `/run/udhcpd-rescue.conf` / `.leases` / `.pid` | net-wifi / udhcpd | rescue DHCP |
| `/run/dnsd-rescue.conf` / `.pid` | net-wifi / dnsd | rescue DNS |

Persistent state (overlay or `/etc`):

| Path | Meaning |
|---|---|
| `/etc/rescue.psk` | derived rescue PMK + root shadow hash (mode 600), in cfg-backup.list |
| `/etc/netcfg/pending` | `staged` or `checking` apply transaction marker |
| `/etc/netcfg/prev.tar` | last known-good network config snapshot |

---

## 11. Configuration keys

| Key | Default | Notes |
|---|---|---|
| `network.wired_policy` | from `/etc/default/network` (`coexist`) | `coexist` or `yield` |
| `network.apply_timeout` | `120` | seconds, clamped 10..3600; boot health-check deadline |
| `network.probe_target` | `""` | optional IP/host for apply health ping; replaces gateway check |
| `rescue.enabled` | `true` | disables only the automatic rescue trigger |
| `rescue.timeout` | `180` | seconds without uplink at boot before auto rescue; clamped 10..3600 |
| `rescue.ap_time` | `600` | AP window seconds; clamped 30..86400 |
| `rescue.retry_time` | `120` | STA retry window seconds; clamped 10..3600 |

Defaults are in `configs/common.thingino.json`; scripts still use the same
defaults if an older device's config lacks the keys.

Build-time Wifi policy default:

```
BR2_PACKAGE_WIFI_WIRED_POLICY_YIELD=y
```

---

## 12. Failure scenarios and troubleshooting

First stop, always:

```sh
logread | grep -E 'netarbiter|ifplugd|S40network|S41ifplugd|net-wifi|netcfg|rescue|S42'
ip -o link show
cat /run/ifstate
ls -l /run/ifplugd/ /run/resolv.d/ /run/rescue* /run/netcfg* 2>/dev/null
cat /tmp/resolv.conf
grep -H . /sys/class/net/*/uevent | grep DEVTYPE
```

### Wrong Wi-Fi credentials

- Boot: S38 starts client wpa_supplicant; `ifup wlan0` starts udhcpc;
  association fails, no address/default route. `uplink_present` stays false.
- After `rescue.timeout` (180 s) the watcher enters rescue AP. The camera
  stops STA and broadcasts `THINGINO-RESCUE-<suffix>`.
- If the credentials were changed through the WebUI/CLI with apply-confirm
  armed, the boot health check fails after `network.apply_timeout` (120 s),
  restores the previous credentials, and reboots before rescue arms.
- Fix via rescue WebUI (`http://thingino.local/` or `http://172.16.1.1/`)
  or serial.

### Bad static IP/netmask/gateway

- `ifplugd` sees carrier, `ifup` installs the address and route; the health
  check fails if the gateway is unreachable (ping fails and no neighbour
  entry). Apply-confirm rolls back to the previous snapshot and reboots.
- If the bad config was applied outside apply-confirm (hand-edited), there is
  no default route/uplink -> rescue AP after timeout, or press reset 8 s.

### USB adapter arrives late

- Declared `eth0`/`usb0`: `S41ifplugd` already started `ifplugd -M` for it;
  the adapter's netlink appearance triggers `ifup` immediately.
- Undeclared name: `netdev-event` writes `/run/interfaces.d/<iface>` and
  starts an instance; no reboot needed.
- If the adapter disappears: `netdev-event` remove stops the instance, calls
  `ifdown`, removes the transient stanza, drops per-interface DNS, and
  notifies the arbiter.

### `usb0` is a host adapter, not a gadget

- Nothing classifies by name. `iface_is_uplink` excludes only interfaces with
  `DEVTYPE=gadget` in `/sys/class/net/usb0/uevent`. Host `usb0` (e.g. CDC-NCM)
  counts as wired and can drive `yield`/portal suppression normally.
- Use `grep -H . /sys/class/net/*/uevent | grep DEVTYPE` to confirm.

### Both wired and wireless are up, traffic goes the wrong way

- Check `ip route show default`: wired should be metric 100, wireless 200.
- If a static route lacks a metric, `/etc/network/if-up.d/metric` should fix
  it at `ifup`; run it manually or check `ip route`:
  `IFACE=eth0 /etc/network/if-up.d/metric`.
- If `network.wired_policy` is `yield`, wireless is intentionally torn down
  when wired is usable; check `/run/wired_wifi_stopped`.

### DNS goes to the wrong server

- `ls -l /run/resolv.d/`; `cat /tmp/resolv.conf`.
- `resolv-sync` orders wired before wireless, deduplicates, and ignores files
  for interfaces that no longer exist. If a stale file remains, remove it and
  run `/usr/sbin/resolv-sync`.

### Portal appears for a configured camera

- Portal should only happen when `/etc/wpa_supplicant.conf` has no `ssid=` or
  no `psk=`, or `mode=2` is not set. `wlan reset` no longer removes the
  config; `firstboot -f` does.
- Check `grep -E 'ssid=|psk=|mode=2' /etc/wpa_supplicant.conf` and
  `wifi_config_mode` (source `lib-network`).

### Rescue AP does not start

1. Check PSK state: `/usr/sbin/rescue-psk check`; if nonzero,
   `/etc/rescue.psk` is missing or its stored shadow hash no longer matches
   `/etc/shadow`. Fix by logging into the regular WebUI as root (refreshes
   PSK) or running `passwd`/`chpasswd` to set the root password again
   (wrappers regenerate).
2. Check password length: `thingino` + root password must be 8..63 characters
   (root password <= 55).
3. Check logs for `rescue PSK unavailable or stale` or
   `Rescue AP did not come up`.
4. Check hardware/interface: `ip link show wlan0`, `dmesg | grep -i wifi`.
5. AP auto-trigger may be disabled by config `rescue.enabled=false`, by
   wi-fi mode `portal`/`ap`, or suppressed by `/etc/netcfg/pending` in
   `checking` state.
6. `rescue status` shows latch/mode/uplink.
7. Check `wpa_supplicant` AP start:
   `/run/wpa_supplicant.rescue.conf` must exist mode 600 and contain a
   64-hex `psk=`; logs from `wpa_supplicant` go to syslog with tag
   `wpa_supplicant`.

### Camera rolled back unexpectedly after a network save

- That is apply-confirm: the new config did not pass the health check within
  `network.apply_timeout`. Look for `netcfg` log lines:
  `checking new network configuration`, `network configuration healthy,
  commit`, or `network configuration unhealthy ... rolling back`.
- Check gateway reachability from the new config; if the router drops ICMP,
  ARP fallback should still pass as long as the interface has a default route
  and the gateway is on-link. Set `network.probe_target` if needed.

### Apply-confirm shows pending forever or aborts

- `/usr/sbin/netcfg status` prints `none`, `staged`, or `checking`.
- `staged` is normal between a WebUI save and reboot.
- `checking` means a boot health check is running; a subsequent save resets
  it to `staged` so the current check aborts and the next boot evaluates the
  newest config.
- If `/etc/netcfg/prev.tar` is unreadable, rollback refuses and removes the
  marker (logged), leaving the current config in place.

### Wired cable unplugged/replugged while I'm on rescue AP

- The rescue watcher checks `uplink_present` every 5 s. If a wired uplink
  appears while rescue is auto-cycling, it leaves rescue and resumes normal
  wireless. If the trigger was explicit/latched, the AP stays until reboot
  or `rescue off`.

### `S40network` and `S41ifplugd` both start the manager

- That is intentional and safe; `ifplugd_running` checks PID files, and the
  second start only adds instances for interfaces that appeared in between.

---

## 13. CLI and debugging cookbook

```sh
# Show arbiter / link manager / rescue / netcfg decisions
logread | grep -E 'netarbiter|ifplugd|S40network|S41ifplugd|net-wifi|netcfg|rescue'

# List ifplugd instances
/etc/init.d/S41ifplugd list

# Force a re-evaluation of wired/wireless policy
/usr/sbin/netarbiter manual

# Rescue state and manual control
/usr/sbin/rescue status
/usr/sbin/rescue on
/usr/sbin/rescue off
/usr/sbin/wlan reset            # alias of rescue on (wlanreset too)

# Rescue PSK
/usr/sbin/rescue-psk check
/usr/sbin/rescue-psk get
/usr/sbin/rescue-psk ensure

# Apply-confirm
/usr/sbin/netcfg status
/usr/sbin/netcfg health
/usr/sbin/netcfg check           # usually started by S42netcfg at boot
# do not call rollback casually: it restores and reboots

# Interface/link checks
ip -o link show
ip -4 addr show
ip route show default
ip -6 route show default
ip neigh show
cat /sys/class/net/<iface>/carrier
cat /sys/class/net/<iface>/uevent

# Static interface cycle after editing config
ifdown eth0; ifup eth0

# Trigger a single ifplugd action manually (for testing)
/etc/ifplugd/ifplugd.action eth0 up
/etc/ifplugd/ifplugd.action eth0 down

# Show current config modes
grep -E 'ssid=|psk=|mode=2' /etc/wpa_supplicant.conf
ls -l /run/portal_mode /run/wlan_ap_mode /run/rescue_mode /run/netcfg
```

Simulating a late boot/locked network without waiting 3 minutes:
set `rescue.timeout` and `network.apply_timeout` to small values temporarily
(`jct /etc/thingino.json set rescue.timeout 30`), or use `rescue on` directly.
Remember to reset them.

---

## 14. Migration notes: what changed from the old flow

| Old | New |
|---|---|
| `S40network` ran `ifup -v -a` once | `S40network` starts the manager; interfaces are brought up by link events |
| `S41ifplugd` wrapped a single `eth0` with `-M -l` | per-interface instances, `-M -f -I -q`, dynamic discovery |
| `S40wired-gateway` polled with 10/50 s sleeps | removed; `netarbiter` is event-driven |
| wired found -> stop Wi-Fi with `rmmod` + `mmc 1 -r` | default `coexist` keeps both up and prefers wired by metric; `yield` restores the old teardown semantics |
| `usb0` assumed gadget, `eth0` assumed wired | interface class from sysfs, gadget via `DEVTYPE=gadget`, names never used for policy |
| no retry for late USB enumeration | `ifplugd -M` + mdev net events + transient stanzas |
| DNS last writer wins | per-interface files, wired-first composition |
| static route metrics unmanaged | `if-up.d/metric` normalizes 100/200 |
| portal only for unconfigured | portal still only for unconfigured; configured loss of connectivity uses secured rescue AP |
| 5 s reset: `wlan reset; reboot` | 7 s chime / 8 s `rescue on`; `wlan reset` also calls `rescue on` |
| `wlan reset` deleted `/overlay/etc/wpa_supplicant.conf` | `wlan reset` triggers rescue AP; factory reset clears config |
| no rollback of network changes | apply-confirm snapshot + boot health check + rollback |
| network config writes in scripts could touch `/overlay/...` | new code writes normal overlayfs paths only (`/etc/...`, `/run/...`) |

Old scripts that referenced `S40wired-gateway` (`ifplugd.action`,
`sysupgrade` stop-services list, etc.) were updated; the file is removed.
The open captive portal remains in `S38wpa_supplicant` for the initial
unconfigured case only.

---

## 15. Design rationale / FAQ

**Why `ifplugd` instead of a shell polling loop?**
`ifplugd` already uses netlink for interface appearance/disappearance and
has tested link detection for MII/ethtool/IFF. One small process per
non-wireless interface is cheaper and less racy than a shell loop calling
`ip` every second, and `-M` natively solves "interface not there yet".

**Why an mdev hook if `ifplugd -M` already waits for declared interfaces?**
Declared names (`eth0`, `usb0` from the camera profile/usbnet package) are
covered by `ifplugd -M`. An undeclared second adapter (`eth1`, `usb1`) has no
stanza and no instance; the mdev hook is what turns its appearance into a
transient DHCP stanza plus an instance.

**Why not a single supervisor daemon?**
The event sources are already kernel-driven (`ifplugd` netlink, mdev uevents,
DHCP hooks). The arbiter is a small idempotent script that can be called from
any of them, with `flock` for serialization and a short-lived action worker
for radio changes. No long-running state machine besides the rescue watcher.

**Why a serial suffix in the rescue SSID?**
The PMK is PBKDF2(passphrase, SSID, 4096), so it is bound to the SSID. The
rescue SSID uses the same four-hex serial tail as the default hostname
(`THINGINO-RESCUE-<suffix>`), which distinguishes multiple cameras in rescue
without depending on MAC assignment or a customized hostname. `rescue-psk`
derives the PMK for the current SSID and stores it in `/etc/rescue.psk`; if
the SSID changes, `check` fails closed until the next password update/login
refreshes the file.

**Why store PMK + shadow hash instead of the plaintext passphrase?**
Storing the PMK is enough for `wpa_supplicant` (`psk=<hex>`) and avoids
putting `thingino<root password>` on disk. The shadow hash comparison makes
a stale key fail closed instead of broadcasting with an old password.

**Why wrap `chpasswd` and `passwd`?**
The root password is only stored as a SHA-512 hash in `/etc/shadow`; the PMK
cannot be recomputed from it at boot. Hooks at the plaintext-change paths are
the only way to derive `thingino<new password>` without storing plaintext.
`login.cgi` is an additional refresh point for hashed-only paths.

**Why route metrics instead of stopping Wi-Fi when wired appears?**
The old teardown (`rmmod`, SDIO remove) is slow, fragile and loses Wi-Fi
failover. Route metrics give deterministic wired preference while keeping
the wireless default route ready. `yield` remains available for users who
need the old power/behavior semantics.

**Why does apply-confirm not ask the user to click "Keep"?**
The device has no independent channel to the user's browser, and a lockout
that blocks inbound WebUI could never be confirmed. A local health check
(uplink + gateway/probe) rolls back wrong credentials, wrong addresses and
wrong gateways automatically; the rescue AP covers inbound firewall or other
cases the health check cannot see. The UX stays unchanged (save -> Restart).

**Why ARP fallback in the health check?**
Some routers drop ICMP pings. After a ping attempt, an `ip neigh` entry in
`REACHABLE`/`STALE`/`DELAY`/`PROBE`/`PERMANENT` state proves the gateway is
on-link and answering ARP; without this, a healthy network with a
ping-filtering router would roll back repeatedly.

**Why no `ifup -a`?**
`ifup -a` is a one-shot snapshot of whatever interfaces exist at that
instant. The new flow uses `ifup <iface>` on actual link-up events and only
enumerates configured interfaces to start watchers, so late hardware and
link transitions are handled correctly.

**Why `resume-wireless` after rescue instead of `start-wireless`?**
Rescue never unloads the WLAN module or removes the SDIO card. Re-running
`S36wireless start` would re-toggle GPIO / re-insert SDIO on a live radio.
`resume-wireless` only runs `S36wireless` if the STA netdev is missing, then
restarts the supplicant and brings the STA interface up.

**Why write normal paths instead of `/overlay/...`?**
On newer kernels and overlayfs layouts, direct writes into `/overlay` bypass
the merged view and can desynchronise files or be prohibited. The merged `/`
is overlayfs, so `/etc/...` writes persist automatically in the upper layer.

**Why does `S40network` still touch `/run/network.ready`?**
To suppress mdev netdev handling during early boot before `/run` exists and
before the manager has scanned existing interfaces. After that point, mdev
events are authoritative for new netdevs.

**Why are there two "uplink" functions?**
A wired uplink drives Wi-Fi policy; a connected gadget or WiFi STA still
means the camera is connected, so the rescue timer should not arm. Keeping
the predicates separate avoids treating a USB gadget `usb0` as a wired
uplink that would tear down Wi-Fi in `yield` mode.

---

## 16. Validation checklist for a new board

Before shipping a camera profile:

1. Boot with a wired adapter present from power-on: `eth0` gets its address
   through `ifplugd`; `logread | grep ifplugd` shows the up action.
2. Boot with the adapter absent, plug it in after 30 s: ifplugd sees netdev
   creation and brings it up; `ifstate` contains the interface.
3. Plug a second USB adapter (`eth1`): transient stanza appears in
   `/run/interfaces.d/`; ifplugd instance starts; address obtained; unplug
   removes the stanza and DNS entry.
4. With Wi-Fi credentials set, verify `ip route show default` has wired 100
   and wireless 200; unplug wired and confirm traffic moves to wireless
   without restarting wpa_supplicant.
5. Set `network.wired_policy=yield`, plug wired: Wi-Fi module unloads and
   `wlan0` disappears; unplug: Wi-Fi returns and reconnects.
6. Save wrong Wi-Fi credentials in the WebUI, reboot: after
   `network.apply_timeout` the previous credentials are restored and the
   camera reconnects.
7. Unplug all uplinks (or use a wrong static config from CLI) and wait
   `rescue.timeout`: `THINGINO-RESCUE-<suffix>` appears; connect with
   `thingino<root password>`, open `http://thingino.local/` (or
   `http://172.16.1.1/`), log in with root.
8. Hold the reset button 8 s: rescue AP appears immediately without reboot.
9. Change the root password via WebUI and via `passwd`/`chpasswd`: verify
   `/usr/sbin/rescue-psk check` passes and the rescue passphrase matches the
   new password.
10. After rescue cycle timeout, verify STA retry and re-entry work without a
    reboot.
