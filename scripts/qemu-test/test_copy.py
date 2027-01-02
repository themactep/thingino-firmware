#!/usr/bin/env python3
"""Tests for qemu-dev's file copies over the console: python3 -m unittest
test_copy (from this directory). The guest is a stub that applies the
commands to a dict, and garbles chosen transfers the way a busy console
does."""

import base64
import hashlib
import os
import re
import subprocess
import unittest
from unittest import mock

from qemutest import dev


class Guest:
    """The console's far end: types come in as writes, the answers wait
    for wait_for_re. garble: which attempts (counted from 0) of an upload
    get a byte flipped on its way."""

    def __init__(self, garble=(), cut=False):
        self.garble = set(garble)
        self.cut = cut
        self.files = {}
        self.out = ""
        self.attempt = -1
        self.timeout_ok = True

    def drain(self):
        self.out = ""

    def kicking(self):
        return mock.MagicMock()

    def write(self, text):
        for line in text.splitlines():
            self.line(line)

    def say(self, tag, rest):
        """tag + rest as a marker; with cut, a kernel line is in it"""
        if self.cut:
            tag += "[   12.345678] noise\r\n"
        self.out += tag + rest

    def line(self, line):
        m = re.match(r"stty -echo; printf '%s%s\\n' (QD\w+) S$", line)
        if m:
            self.attempt += 1
            self.say(m.group(1), "S\n")
            return
        m = re.match(r"printf %s (\S+) >> (\S+); printf '%s%s\\n' "
                     r"(QD\w+) K(\d+)$", line)
        if m:
            chunk = m.group(1)
            if self.attempt in self.garble and m.group(4) == "0":
                chunk = "A" + chunk[1:] if chunk[0] != "A" else "B" + chunk[1:]
            self.files[m.group(2)] = self.files.get(m.group(2), "") + chunk
            self.say(m.group(3), f"K{m.group(4)}\n")
            return
        m = re.match(r"base64 -d (\S+) > (\S+); r=\$\?; "
                     r"\[ \"\$\(md5sum < \S+\)\" = '(\w+)  -' \] && "
                     r"v=same \|\| v=other; "
                     r"printf '%s%s %s %s\\n' (QD\w+) E \$r \$v$", line)
        if m:
            raw = base64.b64decode(self.files[m.group(1)])
            self.files[m.group(2)] = raw
            same = hashlib.md5(raw).hexdigest() == m.group(3)
            self.say(m.group(4), f"E 0 {'same' if same else 'other'}\n")
            return
        m = re.match(r"rm -f (\S+); stty echo; printf '%s%s\\n' (QD\w+) Z$",
                     line)
        if m:
            self.files.pop(m.group(1), None)
            self.say(m.group(2), "Z\n")

    def wait_for_re(self, pattern, timeout):
        m = re.search(pattern, self.out)
        if not m:
            return None, self.out
        buf, self.out = self.out, self.out[m.end():]
        return m, buf


class Upload(unittest.TestCase):
    def put(self, garble, data=b"\x00hello\xff" * 500):
        con = Guest(garble)
        rc = dev.serial_upload(con, data, "/tmp/f", 30)
        return rc, con.files.get("/tmp/f"), data

    def test_clean(self):
        rc, got, data = self.put(())
        self.assertEqual((rc, got), (0, data))

    def test_wrong_transfer_is_repeated(self):
        with mock.patch("sys.stderr"):
            rc, got, data = self.put({0, 1})
        self.assertEqual((rc, got), (0, data))

    def test_kernel_line_in_a_marker(self):
        con = Guest(cut=True)
        data = b"abc" * 2000
        self.assertEqual(dev.serial_upload(con, data, "/tmp/f", 30), 0)
        self.assertEqual(con.files["/tmp/f"], data)

    def test_lost_line_is_given_up_at_once(self):
        con = Guest()
        con.wait_for_re = mock.Mock(return_value=(None, ""))
        with mock.patch("sys.stderr"):
            self.assertEqual(dev.serial_upload(con, b"x", "/tmp/f", 30), 124)
        self.assertEqual(con.wait_for_re.call_count, dev.SERIAL_TRIES)

    def test_fails_loudly(self):
        with mock.patch("sys.stderr") as err:
            rc, _, _ = self.put({0, 1, 2})
        self.assertEqual(rc, 1)
        self.assertIn("came out wrong", "".join(
            c.args[0] for c in err.write.call_args_list))


class Run(unittest.TestCase):
    def test_kernel_line_in_the_end_marker(self):
        con = Guest(cut=True)
        con.timeout_ok = False

        def write(text):
            tag = re.search(r"(QD\w{8}) B", text).group(1)
            con.say("\n" + tag, "B\n")
            con.out += "output"
            con.say("\n" + tag, "E 7\n")
        con.write = write
        self.assertEqual(dev.serial_run(con, "true", 10), (7, "output"))


class Download(unittest.TestCase):
    def run_get(self, data, spoil):
        """serial_download against the host's own dd, base64 and md5sum;
        spoil(n, text) alters the text of the n-th block command."""
        seen = []

        def serial_run(con, cmd, timeout):
            p = subprocess.run(["sh", "-c", cmd.replace("/guest/f", "f")],
                               capture_output=True, text=True)
            out = p.stdout
            if "dd if=" in cmd:
                out = spoil(len(seen), out)
                seen.append(cmd)
            return p.returncode, out

        with mock.patch.object(dev, "serial_run", serial_run), \
                mock.patch.object(dev, "GET_BLOCK", 3000), \
                mock.patch("sys.stderr"):
            return dev.serial_download(None, "/guest/f", 30), len(seen)

    def setUp(self):
        self.dir = os.getcwd()
        import tempfile
        self.tmp = tempfile.TemporaryDirectory()
        os.chdir(self.tmp.name)
        self.data = bytes(range(256)) * 40
        with open("f", "wb") as f:
            f.write(self.data)

    def tearDown(self):
        os.chdir(self.dir)
        self.tmp.cleanup()

    def test_clean(self):
        (rc, data, _), n = self.run_get(self.data, lambda i, t: t)
        self.assertEqual((rc, data, n), (0, self.data, 4))

    def test_foreign_lines_between(self):
        def spoil(i, text):
            lines = text.split("\n")
            lines.insert(2, "rac: played 2.5s, 40000 samples")
            return "\n".join(lines)
        (rc, data, _), n = self.run_get(self.data, spoil)
        self.assertEqual((rc, data, n), (0, self.data, 4))

    def test_kernel_line_inside_the_size(self):
        def serial_run(con, cmd, timeout):
            out = subprocess.run(["sh", "-c", cmd.replace("/guest/f", "f")],
                                 capture_output=True, text=True).stdout
            if "dd if=" not in cmd:
                out = out[:-3] + "[  1.234567] msg\r\n" + out[-3:]
            return 0, out
        with mock.patch.object(dev, "serial_run", serial_run):
            rc, data, _ = dev.serial_download(None, "/guest/f", 30)
        self.assertEqual((rc, data), (0, self.data))

    def test_kernel_line_inside_a_line(self):
        def spoil(i, text):
            return (text[:100] + "[   12.345678] some kernel text\r\n" +
                    text[100:])
        (rc, data, _), n = self.run_get(self.data, spoil)
        self.assertEqual((rc, data, n), (0, self.data, 4))

    def test_line_cut_in_two_is_asked_again(self):
        def spoil(i, text):
            if i == 1:
                return text[:100] + "\nsome text\n" + text[100:]
            return text
        (rc, data, _), n = self.run_get(self.data, spoil)
        self.assertEqual((rc, data, n), (0, self.data, 5))

    def test_gives_up_loudly(self):
        (rc, data, _), n = self.run_get(
            self.data, lambda i, t: t[:100] + "\nx\n" + t[100:])
        self.assertEqual((rc, data, n), (1, b"", 3))


if __name__ == "__main__":
    unittest.main()
