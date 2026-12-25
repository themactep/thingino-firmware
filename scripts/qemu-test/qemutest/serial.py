"""Serial console channel to the guest."""

import codecs
import os
import re
import select
import time

# A match split between two reads is found again from this much text before
# the new data. It covers the longest thing waited for: a shell prompt
# (root@, a host name of up to 64 characters, the directory, "# ") with room
# for colour codes in it.
SCAN_OVERLAP = 256
LOGIN_MIN = 15
CTTY_WAIT = 3

ESC = re.compile(r"\x1b(?:\[[0-9;?]*[A-Za-z]|[78])")
ESC_OPEN = re.compile(r"\x1b(?:\[[0-9;?]*)?\Z")
PROMPT = r"root@[\w.-]+ \S*# "


class Scan:
    """Console text to wait on, without escape codes or CRs (raw keeps
    them). Patterns are searched in the newest read and the overlap before
    it, so a wait costs what arrives, not all that was seen. keep holds
    the whole text for a pattern that may anchor to its start; otherwise
    win is that window alone, and cut says text was dropped before it."""

    def __init__(self, keep=False, raw=False):
        self.win = ""
        self.cut = False
        self.keep = keep
        self.raw = raw
        self._open = ""
        self._pos = 0

    def feed(self, text):
        if not self.raw:
            text = self._open + text
            m = ESC_OPEN.search(text)
            self._open = text[m.start():] if m else ""
            if m:
                text = text[:m.start()]
            text = ESC.sub("", text).replace("\r", "")
        if self.keep:
            self._pos = max(0, len(self.win) - SCAN_OVERLAP)
            self.win += text
        else:
            self.cut = self.cut or len(self.win) > SCAN_OVERLAP
            self.win = self.win[-SCAN_OVERLAP:] + text

    def search(self, rx):
        return rx.search(self.win, self._pos)

    def skip(self, m):
        """Text up to the match is spent: no later search sees it."""
        self.win = self.win[m.end():]
        self.cut = False
        self._pos = 0


class QemuSerial:
    """Interact with a QEMU guest over a serial pty. Everything read is
    teed to a transcript file for post-mortem."""

    def __init__(self, proc, pty_path, log_path=None):
        self.proc = proc
        self.fd = os.open(pty_path, os.O_RDWR | os.O_NONBLOCK)
        self.log = open(log_path, "wb", buffering=0) if log_path else None
        self._dsr_tail = b""
        self._utf8 = codecs.getincrementaldecoder("utf-8")(errors="replace")
        # Where the guest is: "boot" until the first login, "shell" once a
        # prompt is confirmed, "rebooting" from a reboot request until the
        # next confirmed prompt. Commands only go out in "shell".
        self.state = "boot"

    def _take(self, timeout):
        """What has arrived within timeout, at most one read of it; "" when
        nothing did or QEMU closed its end (the pty stays readable then,
        so waiting on it would spin)."""
        if not select.select([self.fd], [], [], timeout)[0]:
            return ""
        try:
            chunk = os.read(self.fd, 65536)
        except OSError:
            return ""
        if self.log:
            self.log.write(chunk)
        # The shell profile probes terminal size with ESC[6n and
        # reads the reply from the tty; unanswered, that read eats
        # the next command we type. Answer every probe.
        scan = self._dsr_tail + chunk
        for _ in range(scan.count(b"\x1b[6n")):
            os.write(self.fd, b"\x1b[40;120R")
        self._dsr_tail = scan[-3:]
        return self._utf8.decode(chunk)

    def read(self, timeout=2.0):
        buf = ""
        while True:
            chunk = self._take(timeout)
            if not chunk:
                return buf
            buf += chunk
            timeout = 0.3

    def write(self, s):
        pace = float(os.environ.get("SERIAL_PACE_MS", "0") or 0)
        if pace > 0:
            for ch in s.encode():
                os.write(self.fd, bytes([ch]))
                time.sleep(pace / 1000.0)
        else:
            os.write(self.fd, s.encode())

    def cmd(self, c, wait=2):
        if self.state != "shell":
            return ""                       # never type into a dying shell
        self.write(c + "\n")
        time.sleep(wait)
        return self.read()

    def wait_for(self, pattern, timeout=120):
        m, buf = self.wait_for_re(re.escape(pattern), timeout)
        return bool(m), buf

    def wait_for_re(self, pattern, timeout=30):
        """(match, everything read): it returns as soon as pattern arrives."""
        rx = re.compile(pattern)
        buf, pos = "", 0
        deadline = time.time() + timeout
        while True:
            m = rx.search(buf, pos)
            if m:
                return m, buf
            pos = max(0, len(buf) - SCAN_OVERLAP)
            left = deadline - time.time()
            if left <= 0:
                return None, buf
            buf += self._take(min(left, 1.0))

    def _await(self, rx, scan, end):
        """The match of rx in scan's text, reading until it comes or the
        time end passes (None)."""
        while True:
            m = scan.search(rx)
            if m:
                scan.skip(m)
                return m
            left = end - time.time()
            if left <= 0:
                return None
            scan.feed(self._take(min(left, 1.0)))

    def login(self, timeout=120, passwords=("root",)):
        """Reach a root shell; True moves the state to "shell"."""
        ok = self._login(timeout, passwords)
        if ok:
            self.state = "shell"
        return ok

    def _login(self, timeout, passwords):
        # Test images set U-Boot env debug=1: the console getty spawns a
        # root shell directly, so a prompt may arrive instead of login:.
        scan = Scan()
        prompt = re.compile(PROMPT)
        got_login = False
        deadline = time.time() + timeout
        # After a reboot the shell echoes one more prompt before it starts
        # tearing down; matching that stale prompt returns "logged in" while
        # the machine is actually on its way down (and any command we then
        # type lands in the next boot's U-Boot autoboot). While rebooting,
        # gate on a genuine reset banner so only a post-reboot prompt counts.
        booted = self.state != "rebooting"
        banner = re.compile(r"Restarting system|U-Boot SPL|Starting kernel")
        login = re.compile("login:")
        while time.time() < deadline:
            scan.feed(self._take(1.0))
            # qemu-dev's console is not given the QEMU process to watch
            proc = getattr(self, "proc", None)
            if proc is not None and proc.poll() is not None:
                print(f"  QEMU exited with status {proc.returncode} "
                      "during boot")
                return False
            if not booted:
                m = scan.search(banner)
                if m:
                    booted = True
                    scan.skip(m)
                else:
                    continue
            if scan.search(prompt):
                time.sleep(1)
                self.read()
                return True
            m = scan.search(login)
            if m:
                scan.skip(m)
                got_login = True
                break
        if not got_login:
            return False
        # The answers come as the guest asks for them, however slowly it
        # gets there: the exchange has what is left of the timeout, and
        # LOGIN_MIN at least
        end = max(deadline, time.time() + LOGIN_MIN)
        # no password asked for: any shell's prompt will do here (an SDK
        # image's is "[root@Ingenic-uc1_1:~]# "), a kernel message will not
        rx = re.compile(r"Password:|" + PROMPT +
                        r"|(?:^|\n)(?!\[ *\d)[^\n]{0,80}[#$] ")
        result = re.compile(r"(change your password|Login incorrect|[#\$] )")
        for pw in passwords:
            self.write("root\n")
            m = self._await(rx, scan, end)
            if not m:
                return False
            if m.group(0) != "Password:":       # no password asked for
                time.sleep(1)
                self.read()
                return True
            self.write(pw + "\n")
            m = self._await(result, scan, end)
            if m and "change your password" in m.group(1):
                if not self._await(re.compile("Password:"), scan, end):
                    return False
                return self._skip_chpasswd(scan, end)
            if m and m.group(1) != "Login incorrect":
                # Let the shell profile finish (its size probe reads the
                # tty); typing into that window loses the first command.
                time.sleep(1)
                self.read()
                return True
            # wrong password: wait for the next login prompt and retry
            self._await(login, scan, end)
        return False

    def _skip_chpasswd(self, scan, end):
        """Leave the first-login password change (/etc/profile.d/chpasswd),
        at its first Password: prompt; True once the shell has its prompt.
        Ctrl-C ends it where the console is the shell's controlling
        terminal; where getty could not make it one, ^C is just a character
        to the prompt, so empty answers run its attempts out instead. Each
        answer waits for the prompt it is for: typed before it, it is
        flushed away and the prompt keeps waiting."""
        rx = re.compile(r"Interrupted!|No more attempts|(" + PROMPT +
                        r")|Password: |Confirm: ")
        self.write("\x03")
        m = self._await(rx, scan, min(time.time() + CTTY_WAIT, end))
        if not m:
            self.write("\n")
        while True:
            m = m or self._await(rx, scan, end)
            if not m:
                return False
            if m.group(1):
                break
            if m.group(0).endswith(": "):
                self.write("\n")
            m = None
        time.sleep(3)
        self.read()
        return True

    def close(self):
        os.close(self.fd)
        if self.log:
            self.log.close()
