#!/usr/bin/env python3
"""Tests for qemu-dev's `up`: python3 -m unittest test_dev (from this
directory). The guest's shell is the host's, with stub commands."""

import contextlib
import io
import os
import subprocess
import tempfile
import types
import unittest
from unittest import mock

from qemutest import dev


class GuestSensor(unittest.TestCase):
    def tell(self, model, stub):
        """set_guest_sensor() against a stub fw_setenv: its status, what
        it said, and every command the guest ran."""
        ran = []

        def guest_run(s, timeout, cmd):
            ran.append(cmd)
            p = subprocess.run(["sh", "-c", cmd], text=True,
                               stdout=subprocess.PIPE,
                               stderr=subprocess.STDOUT,
                               env={"PATH": f"{tmp}:{os.environ['PATH']}"})
            return p.returncode, p.stdout, False

        err = io.StringIO()
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "fw_setenv")
            with open(path, "w") as f:
                f.write(f"#!/bin/sh\n{stub}\n")
            os.chmod(path, 0o755)
            with mock.patch.object(dev, "guest_run", guest_run), \
                    contextlib.redirect_stderr(err):
                rc = dev.set_guest_sensor(types.SimpleNamespace(name="cam"),
                                          model, 5)
        return rc, err.getvalue(), ran

    def test_env_only(self):
        """raptor is left alone: a restart here lost the video when the
        old rvd still held the ISP."""
        rc, err, ran = self.tell("imx307", '[ "$*" = "sensor imx307" ]')
        self.assertEqual((rc, err), (0, ""))
        self.assertNotIn("raptor", " ".join(ran))

    def test_failure_is_said(self):
        rc, err, _ = self.tell("imx307", "echo no env; exit 3")
        self.assertEqual(rc, 3)
        self.assertIn("cam: telling the guest its sensor failed (exit 3): "
                      "no env", err)


if __name__ == "__main__":
    unittest.main()
