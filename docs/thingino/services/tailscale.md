Tailscale
=========

Thingino can join a Tailscale network, or one run by a self-hosted Headscale
server, so the camera can be reached without port forwarding.

Prerequisites
-------------

- A custom build with Tailscale selected under VPN Selection
  (`BR2_PACKAGE_THINGINO_VPN_TAILSCALE`). It needs at least 16 MB of flash.
- 128 MB of RAM. Boards with 64 MB are likely to run out of memory.

Web UI
------

Open Settings, Tailscale VPN.

1. For Headscale, enter the server address under Login server and save.
2. Switch Tailscale on.
3. Press Log in, then open the link to approve the camera. With an auth key no
   approval is needed. The key is used once and not saved.
4. Turn on "Run Tailscale at boot" and save.

A new device name applies at once. To change the login server, log out, then
log in again. Logging in from the page resets options that were set with the
Tailscale CLI.

Command line
------------

Start the service without enabling it at boot, then log in:

    service force tailscale
    tailscale up --accept-dns=false --hostname=my-camera

The service waits up to five minutes for the clock to be set, because login
needs a valid time. If `tailscale up` cannot connect to `tailscaled`, wait and
try again.

Open the printed link to approve the camera. For Headscale, add
`--login-server=https://headscale.example.com`.

Start at boot
-------------

    jct /etc/tailscale.json set tailscale.enabled true

The login and server address are kept in `/etc/tailscale/tailscaled.state`.

That file and `/etc/tailscale.json` are listed in `/etc/cfg-backup.list`, so
`cfg-backup write` and `sysupgrade -f -B` save them. A plain `sysupgrade -f`
makes no backup, and the camera has to log in again. The state file holds
private keys, so treat copies of it like a password.

Settings
--------

| Key | Default | Meaning |
|-----|---------|---------|
| `tailscale.enabled` | `false` | Start at boot |
| `tailscale.hostname` | empty | Device name used by the Web UI login |
| `tailscale.login_server` | empty | Headscale address used by the Web UI login |
| `tailscale.tun` | `false` | Use a kernel TUN interface if one is available |

By default the service uses userspace networking, which needs no kernel
support. Other devices can reach the camera's services over TCP, but programs
on the camera cannot open connections to the tailnet. Set
RTSP clients to TCP.

Left out features
-----------------

To fit 16 MB of flash, Tailscale is built as one binary with fewer features.
Tailscale SSH, Serve and Funnel, Taildrop, exit nodes, subnet routes, MagicDNS
on the camera itself, the outbound proxy and auto-update are not included.
Other devices can still find the camera by its MagicDNS name. The list is in
`package/thingino-tailscale/thingino-tailscale.mk`.

Memory use
----------

On boards where Linux has less than 128 MB, the service limits the Go heap.
If memory still runs out, the kernel is told to stop Tailscale before the
streamer, and the service restarts it after 30 seconds.

Troubleshooting
---------------

    tailscale status
    logread | grep tailscaled
    dmesg | grep -iE 'oom|killed'

Log upload to Tailscale is turned off (`--no-logs-no-support`).
