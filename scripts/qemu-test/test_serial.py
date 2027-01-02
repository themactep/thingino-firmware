#!/usr/bin/env python3
"""Replay tests for the console waits: python3 -m unittest test_serial
(from this directory). A scripted guest answers what login() types, and
every text it sends is cut at every byte position, so each prompt gets
split between two reads."""

import re
import select
import socket
import time
import unittest
from unittest import mock

from qemutest import serial
from qemutest.dev import Console
from qemutest.serial import QemuSerial, Scan

BOOT = ("U-Boot SPL 2013.07\r\nStarting kernel ...\r\n" +
        "".join(f"[{i / 7:10.6f}] \x1b[38;5;240mdriver {i} ok\x1b[0m\r\n"
                for i in range(40)) + "\r\nthingino login: ")
PROMPT = "\x1b[1;32mroot@cam\x1b[0m \x1b[1;34m~\x1b[0m# "
FIRST = ("\r\nIt's your first login.\r\nYou are required to change your "
         "password!\r\n\r\nPassword: ")


class Guest(QemuSerial):
    """A console that never reads a pty: _take hands out what the
    script queued, split once at cut, and write() queues the reply."""

    def __init__(self, chpasswd=None, ctty=True, cut=None, password="root"):
        self.proc = None
        self.log = None
        self.state = "boot"
        self.q = [BOOT]
        self.typed = []
        self.cut = cut
        self.chpasswd = chpasswd
        self.ctty = ctty
        self.password = password
        self.mode = "login"
        self.attempts = 0

    def _queue(self, text):
        self.q.append(text)

    def _take(self, timeout):
        if not self.q:
            time.sleep(min(timeout, 0.01))
            return ""
        text = self.q.pop(0)
        if self.cut is not None:
            at = self.cut if self.cut > 0 else len(text) + self.cut
            if 0 < at < len(text):
                self.q.insert(0, text[at:])
                text = text[:at]
        return text

    def write(self, s):
        self.typed.append(s)
        if self.mode == "login" and s == "root\n":
            self.mode = "pw"
            self._queue("root\r\nPassword: ")
        elif self.mode == "pw":
            self.mode = "login"
            if s.rstrip("\n") != self.password:
                self._queue("\r\nLogin incorrect\r\nthingino login: ")
            elif self.chpasswd:
                self.mode = "ask1"
                self._queue("\r\n" + FIRST)
            else:
                self._queue("\r\n" + PROMPT)
        elif self.mode.startswith("ask"):
            if s == "\x03" and self.ctty:
                self.mode = "done"
                self._queue("\r\nInterrupted!\r\nYou will be reminded "
                            "again the next time you login.\r\n\r\n" + PROMPT)
            elif s == "\x03":
                pass
            elif self.mode == "ask1":
                self.mode = "ask2"
                self._queue("\r\nConfirm: ")
            else:
                self.attempts += 1
                if self.attempts < 3:
                    self.mode = "ask1"
                    self._queue("\r\nPasswords mismatch.\r\nPlease try "
                                "again.\r\n\r\nPassword: ")
                else:
                    self.mode = "done"
                    self._queue("\r\nNo more attempts left.\r\n\r\n" + PROMPT)


# split points counted from the start and from the end of each text
CUTS = [*range(1, 40), *range(-1, -40, -1)]


@mock.patch.object(serial, "CTTY_WAIT", 0.05)
@mock.patch("time.sleep", lambda s: None)
class Login(unittest.TestCase):
    def run_login(self, **kw):
        g = Guest(**{k: v for k, v in kw.items() if k != "timeout"})
        return g, g.login(kw.get("timeout", 10))

    def test_every_split(self):
        for chpasswd, ctty in ((False, True), (True, True), (True, False)):
            for cut in CUTS:
                g, ok = self.run_login(chpasswd=chpasswd, ctty=ctty, cut=cut)
                self.assertTrue(ok, (chpasswd, ctty, cut, g.typed))
                self.assertEqual(g.state, "shell")
                self.assertEqual(g.mode in ("done", "login"), True)

    def test_first_login_answers_follow_prompts(self):
        g, ok = self.run_login(chpasswd=True, ctty=False)
        self.assertTrue(ok)
        self.assertEqual(g.typed[:2], ["root\n", "root\n"])
        self.assertEqual(g.mode, "done")
        # one empty answer per prompt, none typed ahead of it
        self.assertEqual(g.typed[2:], ["\x03"] + ["\n"] * 6)

    def test_wrong_password_then_right(self):
        g = Guest(password="root")
        self.assertTrue(g.login(10, passwords=("nope", "root")))
        self.assertEqual(g.typed, ["root\n", "nope\n", "root\n", "root\n"])

    def test_prompt_without_login(self):
        g = Guest()
        g.q = ["boot\r\n" + PROMPT]
        self.assertTrue(g.login(10))

    def test_sdk_prompt_without_password(self):
        g = Guest()
        g.q = ["boot\r\nIngenic-uc1_1 login: ",
               "root\r\r\nJan  1 00:00:05 login[547]: root login on "
               "'console'\r\n[    0.780680] ##### gmac\r\n"
               "[root@Ingenic-uc1_1:~]# [    4.622346] vde\r\n"]
        t0 = time.time()
        self.assertTrue(g.login(10))
        self.assertLess(time.time() - t0, 5)

    def test_prompt_first_after_reboot_needs_banner(self):
        g = Guest()
        g.state = "rebooting"
        g.q = ["root@cam:~# reboot\r\n" + PROMPT, "going down\r\n"]
        self.assertFalse(g.login(1))
        g = Guest(cut=-4)
        g.state = "rebooting"
        g.q = [PROMPT, "Restarting system\r\n", BOOT]
        self.assertTrue(g.login(10))
        self.assertIn("root\n", g.typed)

    def test_prompt_after_banner_in_one_read(self):
        g = Guest()
        g.state = "rebooting"
        g.q = ["Restarting system\r\n" + PROMPT]
        self.assertTrue(g.login(10))

    @mock.patch.object(serial, "LOGIN_MIN", 1)
    def test_timeouts(self):
        g = Guest()
        g.q = ["Starting kernel\r\nno console yet\r\n"]
        t0 = time.time()
        self.assertFalse(g.login(1))
        self.assertLess(time.time() - t0, 2.5)
        g = Guest()
        g.write = lambda s: g.typed.append(s)       # never answers
        t0 = time.time()
        self.assertFalse(g.login(1))
        self.assertLess(time.time() - t0, 3)

    @mock.patch.object(serial, "LOGIN_MIN", 1)
    def test_slow_guest_follows_overall_timeout(self):
        g = Guest(chpasswd=True)
        take = g._take
        t0 = time.time()

        def slow(timeout):
            # the first-login Password: comes 3 s after the answer
            if g.mode == "ask1" and time.time() - t0 < 4:
                time.sleep(0.05)
                return ""
            return take(timeout)
        g._take = slow
        with mock.patch("time.sleep", time.sleep):
            self.assertTrue(g.login(8))


class Scanning(unittest.TestCase):
    def test_bounded(self):
        sc = Scan()
        for _ in range(200):
            sc.feed("x" * 65536)
        self.assertLessEqual(len(sc.win), serial.SCAN_OVERLAP + 65536)

    def test_split_escape_and_cr(self):
        sc = Scan()
        sc.feed("a\x1b[3")
        sc.feed("8;5;240mb\r\nc\x1b")
        sc.feed("[0md")
        self.assertEqual(sc.win.replace("\n", ""), "abcd")

    def test_match_across_reads(self):
        rx = re.compile(r"root@[\w.-]+ \S*# ")
        text = "x" * 3000 + "root@cam ~# "
        for cut in range(3000, len(text)):
            sc = Scan()
            sc.feed(text[:cut])
            self.assertIsNone(sc.search(rx))
            sc.feed(text[cut:])
            self.assertTrue(sc.search(rx))

    def test_keep_anchors_at_the_start(self):
        sc = Scan(keep=True)
        rx = re.compile(r"^go", re.M)
        sc.feed("a" * 1000)
        sc.feed("go")
        self.assertIsNone(sc.search(rx))
        sc.feed("\ngo")
        self.assertTrue(sc.search(rx))


class Idle(unittest.TestCase):
    def test_console_waits_without_spinning(self):
        a, b = socket.socketpair()
        con = Console(a)
        con._kick_at = time.time() - 10           # kicking is not asked for
        calls = []
        real = select.select

        def counted(*args):
            calls.append(1)
            return real(*args)
        with mock.patch("select.select", counted):
            t0 = time.time()
            self.assertEqual(con._take(0.4), "")
        self.assertGreaterEqual(time.time() - t0, 0.39)
        self.assertLessEqual(len(calls), 2)
        a.close()
        b.close()


if __name__ == "__main__":
    unittest.main()
