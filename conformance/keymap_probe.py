#!/usr/bin/env python3
# Copyright (c) 2026 The TOTEM ZMK Contributors / KeyBeacon Contributors
# SPDX-License-Identifier: MIT
#
# KBP 1.3 Keymap ground-truth probe.
#
# Connects to a KeyBeacon keyboard by service UUID alone, reads the raw
# KeymapMeta (AA5) and KeymapData (AA6) characteristics, hexdumps them, and
# parses them exactly like the macOS app does — so we can tell, in ONE run and
# with zero human eyeballing, whether a blank keymap panel is the firmware's
# fault (wrong/empty bytes on the wire) or the app's (bytes fine, parse/render
# wrong).
#
# Usage:
#   python3 conformance/keymap_probe.py [--timeout SEC] [--json]
#
# Exit codes:
#   0  read + parsed a non-empty keymap
#   1  connected but the payload is empty/short/malformed (firmware suspect)
#   2  environment error (no bleak, BT off, no keyboard found)

import argparse
import asyncio
import struct
import sys

SERVICE_UUID = "AA440AA0-F5ED-4C48-84A1-8062D20D3D55"
META_UUID = "AA440AA5-F5ED-4C48-84A1-8062D20D3D55"
DATA_UUID = "AA440AA6-F5ED-4C48-84A1-8062D20D3D55"

try:
    from bleak import BleakClient, BleakScanner
except Exception as exc:  # pragma: no cover
    sys.stderr.write("environment error: bleak unavailable: %s\n" % exc)
    raise SystemExit(2)


def hexdump(data: bytes, width: int = 16) -> str:
    lines = []
    for off in range(0, len(data), width):
        chunk = data[off:off + width]
        hexs = " ".join("%02x" % b for b in chunk)
        lines.append("  %04x  %-*s" % (off, width * 3 - 1, hexs))
    return "\n".join(lines) if lines else "  (empty)"


def parse_meta(data: bytes):
    if len(data) < 7:
        return None
    crc = struct.unpack_from("<I", data, 0)[0]
    layer_count = data[4]
    key_count = struct.unpack_from("<H", data, 5)[0]
    names = []
    if len(data) > 7:
        names = [n.decode("utf-8", "replace") for n in data[7:].split(b"\x00")]
    return {"crc32": crc, "layer_count": layer_count,
            "key_count": key_count, "layer_names": names}


def parse_keys(data: bytes, key_count: int):
    keys = []
    for i in range(key_count):
        off = i * 12
        if off + 12 > len(data):
            break
        x, y = struct.unpack_from("<hh", data, off)
        w, h = data[off + 4], data[off + 5]
        r, rx, ry = struct.unpack_from("<hhh", data, off + 6)
        keys.append((x, y, w, h, r, rx, ry))
    return keys


async def find_keyboard(timeout: float):
    found = {}

    def cb(device, adv):
        uuids = [u.lower() for u in (adv.service_uuids or [])]
        if SERVICE_UUID.lower() in uuids and device.address not in found:
            found[device.address] = (device, adv)

    scanner = BleakScanner(detection_callback=cb)
    await scanner.start()
    await asyncio.sleep(timeout)
    await scanner.stop()
    if found:
        return list(found.values())[0][0]

    # Fallback: a keyboard already connected as a HID peripheral may not
    # advertise. Try the CoreBluetooth "connected peripherals" path via bleak's
    # backend if available (macOS), else just report nothing found.
    try:
        devices = await BleakScanner.discover(timeout=timeout,
                                              service_uuids=[SERVICE_UUID])
        if devices:
            return devices[0]
    except Exception:
        pass
    return None


async def main_async(args):
    print("scanning for KeyBeacon service %s (%.0fs)…" % (SERVICE_UUID, args.timeout))
    device = await find_keyboard(args.timeout)
    if device is None:
        sys.stderr.write(
            "environment error: no KeyBeacon keyboard found by service UUID.\n"
            "  - make sure the keyboard is on and in BLE range\n"
            "  - if the macOS app currently holds the connection, quit it first\n")
        return 2

    print("found: %s [%s]" % (device.name or "?", device.address))
    async with BleakClient(device) as client:
        print("connected. reading characteristics…\n")

        meta_raw = bytes(await client.read_gatt_char(META_UUID))
        print("== KeymapMeta (AA5) — %d bytes ==" % len(meta_raw))
        print(hexdump(meta_raw))
        meta = parse_meta(meta_raw)
        if meta is None:
            print("\n!! meta too short to parse (<7 bytes) — firmware suspect")
            return 1
        print("\n  crc32       = 0x%08X" % meta["crc32"])
        print("  layer_count = %d" % meta["layer_count"])
        print("  key_count   = %d" % meta["key_count"])
        print("  layer_names = %r" % meta["layer_names"])

        data_raw = bytes(await client.read_gatt_char(DATA_UUID))
        expected = meta["key_count"] * 12 + meta["layer_count"] * meta["key_count"] * 5
        print("\n== KeymapData (AA6) — %d bytes (expected %d) ==" % (len(data_raw), expected))
        print(hexdump(data_raw[:192]) + ("\n  …(truncated)" if len(data_raw) > 192 else ""))

        keys = parse_keys(data_raw, meta["key_count"])
        print("\n  parsed key_entries = %d" % len(keys))
        for i, k in enumerate(keys[:5]):
            print("    key[%d] x=%d y=%d w=%d h=%d r=%d rx=%d ry=%d" % (i, *k))

        print("\n== VERDICT ==")
        if meta["key_count"] == 0:
            print("  FIRMWARE BUG: key_count=0 → no physical layout exposed.")
            print("  (app can render nothing; fix is firmware-side.)")
            return 1
        if len(data_raw) < expected:
            print("  FIRMWARE/TRANSPORT BUG: KeymapData shorter than expected "
                  "(%d < %d) → truncated read or payload." % (len(data_raw), expected))
            return 1
        if all(k[2] == 0 and k[3] == 0 for k in keys):
            print("  SUSPECT: every key has w=h=0 → would render as zero-size "
                  "(invisible) rects. Check width/height scaling in firmware.")
            return 1
        print("  BYTES LOOK GOOD: key_count=%d, full-length payload, non-zero "
              "sizes.\n  If the panel is still blank, the bug is APP-SIDE "
              "(parse/render)." % meta["key_count"])
        return 0


def main():
    ap = argparse.ArgumentParser(description="KBP 1.3 keymap ground-truth probe")
    ap.add_argument("--timeout", type=float, default=12.0)
    args = ap.parse_args()
    try:
        return asyncio.run(main_async(args))
    except Exception as exc:
        sys.stderr.write("error: %s\n" % exc)
        return 2


if __name__ == "__main__":
    raise SystemExit(main())
