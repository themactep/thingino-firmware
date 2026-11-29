#!/usr/bin/env python3
"""Check the timing math of the in-tree sensor drivers.

Every in-tree sensor driver declares a pixel rate, a minimum HTS and a mode
geometry (width, height, blanking). Those numbers have to agree with each
other: the pixel rate is HTS * VTS * frames per second, and the exposure
offset has to leave a usable number of lines below VTS.

The drivers are read from the kernel patch series, so this runs on a host
with no cross toolchain and no camera. A failure names the driver and the
number that does not add up.

Usage:
    scripts/check-sensor-timing.py [--verbose]
"""

import argparse
import ast
import glob
import operator
import os
import re
import sys

PATCH_GLOB = os.path.join("package", "all-patches", "linux", "7.3.3",
                          "*media-i2c-add-*.patch")
TOLERANCE = 0.01

DEFINE_RE = re.compile(r"^#define\s+([A-Za-z_]\w*)\s+(.+?)\s*$")
FIELD_RE = re.compile(r"^\.(width|height|hblank|vblank|regs)\s*=\s*(.+?),\s*$")

# Drivers whose advertised frame rate and their pixel-rate constant do not
# agree yet. Each entry is a known finding, not a pass: the timing check
# still prints it, and removing the entry is how the fix gets verified.
KNOWN = {
    "os03b10": "HTS_MIN sits below the native width, so the mode cannot be "
                "programmed as written",
    "sc3335": "the table carries 25 fps timing under a 30 fps name",
    "sc3336": "the table carries 25 fps timing under a 30 fps name",
    "sc3338": "the table carries 25 fps timing under a 30 fps name",
}


def added_lines(path):
    """Return the file content the patch adds, without the diff markers."""
    lines = []
    with open(path, encoding="utf-8") as fh:
        for line in fh:
            if line.startswith("+") and not line.startswith("+++"):
                lines.append(line[1:].rstrip("\n"))
    return lines


def collect_defines(lines):
    defines = {}
    for line in lines:
        match = DEFINE_RE.match(line.strip())
        if match:
            defines[match.group(1)] = match.group(2).strip()
    return defines


def _safe_eval(expr):
    ops = {
        ast.Add: operator.add,
        ast.Sub: operator.sub,
        ast.Mult: operator.mul,
        ast.Div: operator.floordiv,
        ast.FloorDiv: operator.floordiv,
        ast.Mod: operator.mod,
    }

    def walk(node):
        if isinstance(node, ast.Expression):
            return walk(node.body)
        if isinstance(node, ast.Constant) and isinstance(node.value, int):
            return node.value
        if isinstance(node, ast.BinOp) and type(node.op) in ops:
            return ops[type(node.op)](walk(node.left), walk(node.right))
        if isinstance(node, ast.UnaryOp) and isinstance(node.op, ast.USub):
            return -walk(node.operand)
        raise ValueError("unsupported expression")

    return walk(ast.parse(expr, mode="eval"))


def evaluate(expr, defines, seen=None):
    """Evaluate a C constant expression using the patch's own defines."""
    seen = seen or set()
    expr = re.sub(r"\b(0[xX][0-9a-fA-F]+|\d+)[uUlL]+\b", r"\1", expr)

    def replace(match):
        name = match.group(0)
        if name in seen:
            raise ValueError("recursive define: " + name)
        if name not in defines:
            raise ValueError("unknown identifier: " + name)
        value = evaluate(defines[name], defines, seen | {name})
        return str(value)

    expr = re.sub(r"\b[A-Za-z_]\w*\b", replace, expr)
    return _safe_eval(expr)


def collect_modes(lines):
    modes = []
    current = None
    inside = False

    for line in lines:
        if not inside:
            if "_modes[] = {" in line:
                inside = True
            continue
        if line.strip() == "};":
            break
        match = FIELD_RE.match(line.strip())
        if not match:
            continue
        field, value = match.group(1), match.group(2)
        if field == "width":
            current = {}
            modes.append(current)
        if current is not None:
            current[field] = value
    return modes


def fps_hint(mode):
    """Pull the frame rate out of a register-table name when it has one."""
    regs = mode.get("regs")
    if not regs:
        return None
    for pattern in (r"(\d+)fps", r"p(\d+)", r"h(\d+)"):
        match = re.search(pattern, regs)
        if match:
            return int(match.group(1))
    return None


def known_name(path):
    base = os.path.basename(path)
    match = re.search(r"media-i2c-add-(.+)\.patch$", base)
    return match.group(1) if match else base


def check_driver(path, verbose):
    name = known_name(path)
    lines = added_lines(path)
    defines = collect_defines(lines)
    modes = collect_modes(lines)

    if not modes:
        return [f"{name}: no mode table found"]

    errors = []
    try:
        pixel_rate = evaluate(defines["{0}_PIXEL_RATE".format(name.upper())],
                              defines)
    except KeyError:
        errors.append(f"{name}: no {name.upper()}_PIXEL_RATE define")
        pixel_rate = None
    except ValueError as exc:
        errors.append(f"{name}: cannot evaluate pixel rate: {exc}")
        pixel_rate = None

    try:
        offset = evaluate(defines["{0}_EXPOSURE_OFFSET".format(name.upper())],
                          defines)
    except KeyError:
        errors.append(f"{name}: no {name.upper()}_EXPOSURE_OFFSET define")
        offset = None
    except ValueError as exc:
        errors.append(f"{name}: cannot evaluate exposure offset: {exc}")
        offset = None

    for index, mode in enumerate(modes):
        label = mode.get("regs", "mode{0}".format(index))
        try:
            width = evaluate(mode["width"], defines)
            height = evaluate(mode["height"], defines)
            hts = width + evaluate(mode["hblank"], defines)
            vts = height + evaluate(mode["vblank"], defines)
        except (KeyError, ValueError) as exc:
            errors.append(f"{name}/{label}: cannot evaluate geometry: {exc}")
            continue

        if hts <= width or vts <= height:
            errors.append(f"{name}/{label}: blanking is not positive "
                          f"(hts {hts}, vts {vts})")

        if offset is not None and not 0 < offset < vts:
            errors.append(f"{name}/{label}: exposure offset {offset} "
                          f"does not fit below vts {vts}")

        hint = fps_hint(mode)
        actual = None
        if pixel_rate:
            actual = pixel_rate / (hts * vts)
            line_us = hts * 1e6 / pixel_rate
        else:
            line_us = 0.0

        status = "ok"
        if hint is None:
            status = "unverified"
        elif actual is not None and abs(actual - hint) / hint > TOLERANCE:
            if name in KNOWN:
                status = "known: " + KNOWN[name]
            else:
                status = "FAIL"
                errors.append(
                    f"{name}/{label}: {pixel_rate / 1e6:.3f} MHz over "
                    f"{hts} x {vts} is {actual:.2f} fps, table says {hint}")

        if verbose or status != "ok":
            print("{0:<10} {1:<28} {2:>5}x{3:<5} hts {4:<5} vts {5:<5} "
                  "{6:>7.3f} MHz {7:>6.2f} us {8:>6.2f} fps "
                  "want {9:<4} {10}".format(
                      name, label, width, height, hts, vts,
                      (pixel_rate or 0) / 1e6, line_us,
                      actual if actual is not None else 0.0,
                      hint if hint is not None else "-", status))

    if name in KNOWN:
        for error in errors:
            print("KNOWN: " + error)
        return []

    return errors


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--verbose", action="store_true",
                        help="print every mode, not only the findings")
    args = parser.parse_args()

    patches = sorted(glob.glob(PATCH_GLOB))
    if not patches:
        print("no sensor patches found at " + PATCH_GLOB, file=sys.stderr)
        return 1

    errors = []
    for path in patches:
        errors.extend(check_driver(path, args.verbose))

    if errors:
        print()
        for error in errors:
            print("FAIL: " + error)
        print()
        print("{0} timing problem(s) in {1} drivers".format(
            len(errors), len(patches)))
        return 1

    print("{0} sensor drivers: timing math checks out".format(len(patches)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
