#!/usr/bin/env python3
"""Back up a UVision SigmaStar camera's OEM flash over the network, before you
install Thingino.

Covers both OEM families these boards ship with:

  --family mc  the Anjvision V3 firmware (the ANJOY888 web upgrade page):
               MCF46D, MCA85, MCL12D2, MC800S5 and their rebrands.
  --family n   the nsd firmware (the ABUF web upgrade page): N801B, N803.

It reads every flash partition over the network and md5-verifies each against
the camera's own md5sum, so you keep a copy of the parts that belong to your
unit -- its bootloader, its environment and MAC, and the OEM kernel, rootfs and
config.

The MC family writes nothing to flash. The N family's only root path is a small
telnetd launcher the tool uploads to the `/customer` flash partition; the launcher
deletes itself the moment it runs (so an interrupted run cannot leave a persistent
root shell -- the next boot runs the launcher once and it deletes itself), and the
tool removes it again before it reads that partition and stops the telnet
shell when it is done, so the live `/customer` filesystem is left clean. Its raw
image can still carry the removed launcher as a deleted jffs2 node until garbage
collection, which manifest.json records. Opening the N root shell **reboots the
camera once**; it returns on its OEM firmware.

There is no vendor endpoint that reads flash, so it uses each firmware's own
documented debug behaviour, with your admin credentials, to open a short-lived
root shell on tcp/2323 and `dd | base64` each partition:

  mc:  GET /cgi-bin/getuid, GET /cgi-bin/console.cgi?enable=1 (debug service on
       tcp/9999), then the debug service's `SetUpdateSvrIp` passes its argument
       through a shell, so a trailing command starts telnetd on tcp/2323.
  n:   POST /cgi/event.cgi?act=upload_file writes /customer/third_service.sh
       (a self-removing script that starts telnetd on tcp/2323); a reboot runs it.

These are documented, publicly reported weaknesses of the Anjvision ODM firmware
family, used here on a camera you own with your own login; the tool is not a
change to any firmware. Isolate these cameras from untrusted networks regardless.

  uvision-oem-backup.py --family mc --ip <camera-ip>
  uvision-oem-backup.py --family n  --ip <camera-ip> --out <dir>

Credentials default to the factory admin / 123456; override with --user /
--password or the CAM_USER / CAM_PASSWORD environment variables.

Needs python3 and the requests package on the host.
"""

from __future__ import annotations

import argparse
import base64
import hashlib
import json
import os
import re
import socket
import sys
import time
from datetime import datetime
from pathlib import Path

import requests
from requests.auth import HTTPDigestAuth

SHELL_PORT = 2323
DBG_PORT = 9999
BLOCK = 4096
BLOCKS_PER_CHUNK = 8  # 32 KB per shell round-trip
B64 = set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/=")


def strip_iac(data: bytes, pending: bytearray) -> tuple[bytes, bytes]:
    """Split telnet IAC negotiation out of a byte stream, refusing every option.
    `pending` carries a partial IAC sequence over a recv boundary."""
    data = bytes(pending) + data
    pending.clear()
    out = bytearray()
    resp = bytearray()
    i = 0
    n = len(data)
    while i < n:
        if data[i] != 0xFF:
            out.append(data[i])
            i += 1
            continue
        if i + 1 >= n:                       # lone IAC at the end: hold it
            pending += data[i:]
            break
        cmd = data[i + 1]
        if cmd == 0xFA:                      # SB ... SE subnegotiation
            j = data.find(b"\xff\xf0", i + 2)
            if j < 0:
                pending += data[i:]          # SE not here yet
                break
            i = j + 2
        elif cmd in (0xFB, 0xFD, 0xFC, 0xFE):  # WILL/DO/WONT/DONT <opt>
            if i + 2 >= n:
                pending += data[i:]
                break
            opt = data[i + 2]
            if cmd == 0xFD:
                resp += bytes([0xFF, 0xFC, opt])
            elif cmd == 0xFB:
                resp += bytes([0xFF, 0xFE, opt])
            i += 3
        else:                                # other 2-byte IAC (NOP, etc.)
            i += 2
    return bytes(out), bytes(resp)


def port_open(ip: str, port: int, to: float = 2.0) -> bool:
    try:
        socket.create_connection((ip, port), timeout=to).close()
        return True
    except OSError:
        return False


def _b64_decode(out: str) -> bytes:
    b64 = "".join(c for c in out if c in B64)
    if not b64:
        raise RuntimeError(f"empty read: {out[:200]!r}")
    return base64.b64decode(b64)


# -- MC family: Anjvision V3 debug service (console.cgi -> tcp/9999) ----------

class McTransport:
    """Persistent root shell on tcp/2323 via the Anjvision V3 debug service."""

    def __init__(self, ip: str, user: str, password: str):
        self.ip, self.user, self.password = ip, user, password
        self.sock: socket.socket | None = None

    def _dbg(self, cmd: str, wait: float = 1.0) -> None:
        s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        s.settimeout(5.0)
        try:
            s.connect((self.ip, DBG_PORT))
            s.send((cmd + "\n").encode())
            time.sleep(wait)
            s.settimeout(1.5)
            deadline = time.time() + 5.0
            try:
                while time.time() < deadline and s.recv(4096):
                    pass
            except socket.timeout:
                pass
        finally:
            s.close()

    def _uid(self) -> str | None:
        for params in (None, {"username": self.user, "password": self.password}):
            t = requests.get(f"http://{self.ip}/cgi-bin/getuid", params=params, timeout=10).text
            m = re.search(r"<uid>([0-9A-Fa-f]+)</uid>", t)
            if m:
                return m.group(1)
        return None

    def open_root(self) -> None:
        if not port_open(self.ip, SHELL_PORT):
            uid = self._uid()
            if not uid:
                raise SystemExit("[!] could not read <uid> from /cgi-bin/getuid")
            print(f"[*] uid {uid}; enabling debug service, opening tcp/{SHELL_PORT}")
            requests.get(f"http://{self.ip}/cgi-bin/console.cgi",
                         params={"uid": uid, "enable": 1}, timeout=10)
            time.sleep(1.0)
            self._dbg(f"SetUpdateSvrIp 1.2.3.4`telnetd -l /bin/sh -p {SHELL_PORT} &`")
            time.sleep(1.5)
            if not port_open(self.ip, SHELL_PORT):
                raise SystemExit(f"[!] tcp/{SHELL_PORT} did not open")
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        self.sock.settimeout(1.5)
        self.sock.connect((self.ip, SHELL_PORT))
        pending = bytearray()
        iac = b""
        try:
            while True:
                chunk = self.sock.recv(256)
                iac += chunk
                if len(chunk) < 256:
                    break
        except socket.timeout:
            pass
        _, reply = strip_iac(iac, pending)
        if reply:
            self.sock.send(reply)
        self.sock.settimeout(8.0)
        self.sock.send(b"stty -echo 2>/dev/null; export PS1='' PS2='' PROMPT_COMMAND=''; echo __READY__\n")
        deadline = time.time() + 5.0
        buf = b""
        while time.time() < deadline:
            try:
                buf += self.sock.recv(4096)
            except socket.timeout:
                continue
            if b"__READY__" in buf:
                break
        self.sock.settimeout(60.0)

    def run(self, cmd: str, timeout: float = 30.0) -> str:
        assert self.sock is not None
        marker = f"END_{int(time.time()*1000):x}"[-12:]
        end = f"==__{marker}__==".encode()
        self.sock.send(f'M={marker}; ({cmd}) 2>&1; echo "==__${{M}}__=="\n'.encode())
        buf = b""
        pending = bytearray()
        deadline = time.time() + timeout
        while time.time() < deadline:
            try:
                chunk = self.sock.recv(131072)
            except socket.timeout:
                continue
            if not chunk:
                break
            clean, reply = strip_iac(chunk, pending)   # OEM telnetd may negotiate mid-stream
            buf += clean
            if reply:
                self.sock.send(reply)
            if end in buf:
                break
        text = buf.split(end, 1)[0].decode("utf-8", "replace")
        idx = text.rfind("${M}")
        if idx >= 0:
            nl = text.find("\n", idx)
            text = text[nl + 1:] if nl >= 0 else ""
        return re.sub(r"\x1b\[[0-9;]*[a-zA-Z]", "", text)

    def close(self) -> None:
        if self.sock is not None:          # open_root may have failed before the shell existed
            try:
                self.run("killall telnetd 2>/dev/null; true", timeout=8)
            except OSError:
                pass
            try:
                self.sock.close()
            except OSError:
                pass
        try:
            self._dbg("SetUpdateSvrIp 0.0.0.0")
            uid = self._uid()
            if uid:
                requests.get(f"http://{self.ip}/cgi-bin/console.cgi",
                             params={"uid": uid, "enable": 0}, timeout=10)
            print("[*] telnet shell stopped; SetUpdateSvrIp reset to 0.0.0.0 and debug service disabled")
        except requests.RequestException:
            print("[*] could not fully restore debug service (harmless; clears on reboot)")


# -- N family: nsd firmware (event.cgi upload_file -> reboot -> tcp/2323) -----

class NTransport:
    """Root shell on tcp/2323 via the nsd firmware; opening it reboots once.
    The launcher removes itself the moment it runs (so a run interrupted before
    cleanup leaves nothing persistent), and the tool removes it again before any
    partition is read."""

    TGT = "/customer/third_service.sh"
    # Self-removing: the OEM run.sh execs this on every boot and does not delete
    # it, so the launcher deletes itself first, then starts telnetd. A run that
    # dies after the upload (reboot that never returns, read-back abort, Ctrl-C)
    # therefore cannot leave a permanent root shell -- the next boot clears it.
    PAYLOAD = b"#!/bin/sh\nrm -f /customer/third_service.sh\ntelnetd -l /bin/sh -p 2323 &\n"

    def __init__(self, ip: str, user: str, password: str):
        self.ip = ip
        self.s = requests.Session()
        self.s.auth = HTTPDigestAuth(user, password)

    def _xml(self, fn: str) -> str:
        return f"<?xml version='1.0'?><root><file filename='{fn}' /></root>"

    def open_root(self) -> None:
        if not port_open(self.ip, SHELL_PORT):
            print(f"[*] upload_file -> {self.TGT}, verify, reboot, wait for tcp/{SHELL_PORT}")
            self.s.post(f"http://{self.ip}/cgi/event.cgi",
                        params={"act": "upload_file", "data": self._xml(self.TGT)},
                        data=self.PAYLOAD, headers={"Content-Type": "multipart/form-data"}, timeout=12)
            r = self.s.get(f"http://{self.ip}/cgi/event.cgi",
                           params={"act": "download_file", "data": self._xml(self.TGT)}, timeout=8)
            if self.PAYLOAD not in r.content:
                self._warn_residue()
                raise SystemExit("[!] upload read-back did not contain the launcher -- aborting (not rebooting)")
            print("    launcher read back OK; the camera will reboot once")
            self.s.get(f"http://{self.ip}/cgi/devicemanage.cgi", params={"act": "reboot"}, timeout=8)
            t0 = time.time()
            while time.time() - t0 < 200:
                if port_open(self.ip, SHELL_PORT):
                    print(f"    tcp/{SHELL_PORT} open after {int(time.time() - t0)}s")
                    break
                time.sleep(4)
            else:
                self._warn_residue()
                raise SystemExit(f"[!] tcp/{SHELL_PORT} never opened within 200s")
        else:
            print(f"[*] tcp/{SHELL_PORT} already open; reusing root shell")
        # Remove the launcher from /customer now, while the running telnetd keeps
        # the shell up, so the /customer dump below is taken after it is gone.
        # (It also deletes itself at boot, so this is belt-and-suspenders.)
        self.run("rm -f " + self.TGT)

    def _warn_residue(self) -> None:
        print(f"[!] WARNING: {self.TGT} may still be on the camera's /customer flash. "
              f"It removes itself the next time the camera boots (opening a root shell "
              f"on tcp/{SHELL_PORT} once during that boot). To clear it now, power-cycle "
              f"the camera and run this tool again.")

    def run(self, cmd: str, timeout: float = 30.0) -> str:
        c = socket.create_connection((self.ip, SHELL_PORT), timeout=timeout)
        c.settimeout(1.0)
        pending = bytearray()
        time.sleep(0.4)
        try:
            _, reply = strip_iac(c.recv(4096), pending)
            if reply:
                c.sendall(reply)
        except socket.timeout:
            pass
        marker = f"{int(time.time()*1000):x}"[-10:]
        start = f"@@{marker}@@"
        end = f"@@{marker}="
        # The terminal echoes the typed line with `${M}` literal; the run output
        # has the expanded marker. Extracting after the expanded start marker
        # drops the echoed command, whether or not the OEM telnetd echoes.
        c.sendall(f'M={marker}; echo "@@${{M}}@@"; ({cmd}) 2>&1; echo "@@${{M}}=$?@@"\n'.encode())
        buf = bytearray()
        t0 = time.time()
        while time.time() - t0 < timeout:
            try:
                d = c.recv(65536)
                if not d:
                    break
                clean, reply = strip_iac(d, pending)
                buf += clean
                if reply:
                    c.sendall(reply)
                if end.encode() in bytes(buf) and start.encode() in bytes(buf):
                    break
            except socket.timeout:
                if end.encode() in bytes(buf):
                    break
        try:
            c.close()
        except OSError:
            pass
        text = re.sub(r"\x1b\[[0-9;]*[a-zA-Z]", "", bytes(buf).decode("utf-8", "replace"))
        i = text.find(start)
        if i < 0:
            return ""
        return text[i + len(start):].split(end, 1)[0]

    def close(self) -> None:
        try:
            self.run("rm -f " + self.TGT + "; killall telnetd 2>/dev/null; true", timeout=8)
            print("[*] launcher removed from /customer; telnet shell stopped")
        except OSError:
            print(f"[*] no shell to clean up; {self.TGT} (if written) self-removes on the next boot")


# -- shared backup ------------------------------------------------------------

def read_mtd_table(tr) -> list[tuple[str, str, int]]:
    """Parse /proc/mtd into (device, filename, size) for every partition."""
    out = tr.run("cat /proc/mtd")
    parts = []
    used = set()
    for line in out.splitlines():
        m = re.match(r'^(mtd\d+):\s+([0-9a-fA-F]+)\s+[0-9a-fA-F]+\s+"([^"]*)"', line.strip())
        if m:
            dev, size_hex, name = m.group(1), m.group(2), m.group(3)
            safe = re.sub(r"[^A-Za-z0-9_.-]", "_", name) or dev
            fn = f"{safe}.bin"
            if fn in used:                 # two partitions share a label
                fn = f"{safe}-{dev}.bin"
            used.add(fn)
            parts.append((f"/dev/{dev}", fn, int(size_hex, 16)))
    return parts


def dump_partition(tr, mtd: str, path: Path, size: int) -> str:
    whole, rem = divmod(size, BLOCK)
    h = hashlib.md5()
    try:
        with open(path, "wb") as f:
            done = 0
            while done < whole:
                count = min(BLOCKS_PER_CHUNK, whole - done)
                data = _b64_decode(tr.run(
                    f"dd if={mtd} bs={BLOCK} skip={done} count={count} 2>/dev/null | base64"))
                if len(data) != count * BLOCK:
                    raise RuntimeError(f"{mtd} blk {done}: got {len(data)}, want {count*BLOCK}")
                f.write(data)
                h.update(data)
                done += count
                sys.stdout.write(f"\r    {mtd} {done*BLOCK:,}/{size:,} ({100*done*BLOCK/size:.0f}%)")
                sys.stdout.flush()
            if rem:  # a partition whose size is not a whole number of 4 KB blocks
                data = _b64_decode(tr.run(
                    f"dd if={mtd} bs={BLOCK} skip={whole} count=1 2>/dev/null | head -c {rem} | base64"))
                if len(data) != rem:
                    raise RuntimeError(f"{mtd} tail: got {len(data)}, want {rem}")
                f.write(data)
                h.update(data)
    except BaseException:
        path.unlink(missing_ok=True)   # never leave a partial dump behind
        raise
    print()
    return h.hexdigest()


def main() -> int:
    ap = argparse.ArgumentParser(description="Back up a UVision SigmaStar camera's OEM flash")
    ap.add_argument("--family", required=True, choices=("mc", "n"),
                    help="mc: Anjvision V3 (MCF46D/MCA85/MCL12D2/MC800S5); n: nsd (N801B/N803)")
    ap.add_argument("--ip", required=True, help="the camera's current address")
    ap.add_argument("--out", default=None,
                    help="output dir (default ./uvision-oem-backup-<mac>-<date>)")
    ap.add_argument("--user", default=os.environ.get("CAM_USER", "admin"))
    ap.add_argument("--password", default=os.environ.get("CAM_PASSWORD", "123456"))
    a = ap.parse_args()

    tr = (McTransport if a.family == "mc" else NTransport)(a.ip, a.user, a.password)
    try:
        tr.open_root()   # inside the try so close() always runs, even if this raises
        raw = tr.run("cat /sys/class/net/eth0/address").strip()
        mac = raw.replace(":", "") if re.fullmatch(r"[0-9a-fA-F]{2}(:[0-9a-fA-F]{2}){5}", raw) else ""
        out = Path(a.out) if a.out else Path(
            f"uvision-oem-backup-{mac or 'unknown'}-{datetime.now():%Y%m%d}")
        out.mkdir(parents=True, exist_ok=True)
        print(f"== backup {a.ip} ({a.family}) -> {out}")

        partitions = read_mtd_table(tr)
        if not partitions:
            raise SystemExit("[!] could not read /proc/mtd")
        print("[*] partitions:")
        for mtd, name, size in partitions:
            print(f"      {mtd}  {size:>9,} B  -> {name}")

        manifest = {"ts": datetime.now().isoformat(timespec="seconds"),
                    "family": a.family, "partitions": []}
        if a.family == "n":
            manifest["note"] = (
                "The N root path writes /customer/third_service.sh to start telnetd and then "
                "removes it, so the live /customer filesystem is clean. Each partition is read "
                "after that step, so the raw customer (mtd:customer) image can still carry the "
                "removed launcher as a deleted jffs2 node until the filesystem's next garbage "
                "collection. Harmless to restore -- jffs2 ignores a deleted node -- but the "
                "customer image is not byte-identical to the pre-backup state.")
        ok = True
        for mtd, name, size in partitions:
            print(f"[*] {mtd} -> {name} ({size:,} B)")
            local_md5 = dump_partition(tr, mtd, out / name, size)
            remote = tr.run(f"md5sum {mtd}").split()
            remote_md5 = remote[0] if remote else "?"
            match = (local_md5 == remote_md5)
            ok = ok and match
            print(f"    md5 {local_md5} {'OK' if match else 'MISMATCH vs ' + remote_md5}")
            manifest["partitions"].append(
                {"mtd": mtd, "file": name, "size": size, "md5": local_md5,
                 "md5_remote": remote_md5, "ok": match})

        (out / "manifest.json").write_text(json.dumps(manifest, indent=2), encoding="utf-8")
        (out / "MD5SUMS").write_text(
            "".join(f"{p['md5']}  {p['file']}\n" for p in manifest["partitions"]), encoding="utf-8")
        print(f"\n{'all partitions verified' if ok else 'ONE OR MORE PARTITIONS FAILED'} -> {out}")
        return 0 if ok else 1
    finally:
        tr.close()


if __name__ == "__main__":
    sys.exit(main())
