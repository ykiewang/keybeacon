#!/usr/bin/env python3
# Copyright (c) 2026 The TOTEM ZMK Contributors / KeyBeacon Contributors
# SPDX-License-Identifier: MIT
#
# KBP 1.3 Keymap ground-truth probe — macOS / CoreBluetooth.
#
# Unlike the bleak scanner, this finds the keyboard even while it is CONNECTED
# as a HID peripheral (retrieveConnectedPeripheralsWithServices:), so you do NOT
# have to quit the app or unpair. It reads the raw KeymapMeta (AA5) and
# KeymapData (AA6) characteristics, hexdumps them, parses them exactly like the
# macOS app, and prints a one-line verdict telling you whether a blank panel is
# the firmware's fault (empty/short/zero-size bytes) or the app's.
#
# Usage:
#   conformance/.venv/bin/python conformance/keymap_probe_macos.py [--timeout SEC]
#
# Exit codes:
#   0  read a non-empty, full-length keymap (bytes good → app-side bug if blank)
#   1  connected but payload empty/short/zero-size (firmware-side bug)
#   2  environment error (BT off, no keyboard, keymap chars absent)

import argparse
import struct
import sys

try:
    import objc
    from Foundation import NSObject
    import CoreBluetooth as CB
    from PyObjCTools import AppHelper
except Exception as exc:  # pragma: no cover
    sys.stderr.write("environment error: PyObjC CoreBluetooth unavailable: %s\n" % exc)
    raise SystemExit(2)

SERVICE_UUID = CB.CBUUID.UUIDWithString_("AA440AA0-F5ED-4C48-84A1-8062D20D3D55")
META_UUID = CB.CBUUID.UUIDWithString_("AA440AA5-F5ED-4C48-84A1-8062D20D3D55")
DATA_UUID = CB.CBUUID.UUIDWithString_("AA440AA6-F5ED-4C48-84A1-8062D20D3D55")
CURSOR_UUID = CB.CBUUID.UUIDWithString_("AA440AA7-F5ED-4C48-84A1-8062D20D3D55")
HID_UUID = CB.CBUUID.UUIDWithString_("1812")
POWERED_ON = 5
PAGE_SIZE = 512


def _bytes(nsdata):
    if nsdata is None:
        return b""
    return bytes(nsdata)


def _uuid_eq(a, b):
    return a.UUIDString().lower() == b.UUIDString().lower()


def hexdump(data, width=16):
    out = []
    for off in range(0, len(data), width):
        chunk = data[off:off + width]
        out.append("  %04x  %s" % (off, " ".join("%02x" % c for c in chunk)))
    return "\n".join(out) if out else "  (empty)"


def parse_meta(data):
    if len(data) < 7:
        return None
    crc = struct.unpack_from("<I", data, 0)[0]
    layer_count = data[4]
    key_count = struct.unpack_from("<H", data, 5)[0]
    names = [n.decode("utf-8", "replace") for n in data[7:].split(b"\x00")] if len(data) > 7 else []
    return {"crc32": crc, "layer_count": layer_count, "key_count": key_count, "layer_names": names}


def parse_keys(data, key_count):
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


def _looks_synthetic(keys):
    """True when the coordinates match keybeacon.c's synthetic-grid fallback.

    That branch emits x = index*100, y = 0, w = h = 10, r = rx = ry = 0. A real
    physical layout always carries w = h = width/100 = 1 (DTS uses 100) and a
    non-uniform x/y, so a full match here is conclusive.
    """
    if len(keys) < 2:
        return False
    for i, (x, y, w, h, r, rx, ry) in enumerate(keys):
        if not (x == i * 100 and y == 0 and w == 10 and h == 10
                and r == 0 and rx == 0 and ry == 0):
            return False
    return True


def _fail(msg, code=2):
    sys.stderr.write(msg + "\n")
    AppHelper.stopEventLoop()
    globals()["_EXIT"] = code


class Probe(NSObject):
    def initWithTimeout_(self, timeout):
        self = objc.super(Probe, self).init()
        if self is None:
            return None
        self.timeout = timeout
        self.peripheral = None
        self.meta_char = None
        self.data_char = None
        self.cursor_char = None
        self.meta = None
        self.candidates = []
        self.cand_i = 0
        self.reading_meta = True
        self.accumulated = bytearray()
        self.page_offset = 0
        return self

    def centralManagerDidUpdateState_(self, central):
        if central.state() != POWERED_ON:
            _fail("environment error: Bluetooth not powered on (state=%s)" % central.state())
            return
        conn = central.retrieveConnectedPeripheralsWithServices_([HID_UUID, SERVICE_UUID])
        self.candidates = list(conn)
        if self.candidates:
            print("found %d connected candidate(s): %s"
                  % (len(self.candidates), [str(p.name()) for p in self.candidates]))
            self._try_next()
        else:
            print("no connected candidate; scanning by service UUID (%.0fs)…" % self.timeout)
            central.scanForPeripheralsWithServices_options_([SERVICE_UUID], None)
            AppHelper.callLater(self.timeout, self._scan_timeout)

    def _scan_timeout(self):
        if self.peripheral is None:
            _fail("environment error: no KeyBeacon keyboard found. Turn it on, bring it "
                  "in range, keep it connected to THIS Mac, and retry.")

    def _try_next(self):
        if self.cand_i >= len(self.candidates):
            _fail("environment error: none of the connected peripherals expose service "
                  "AA440AA0 (not a KeyBeacon keyboard).")
            return
        p = self.candidates[self.cand_i]
        self.cand_i += 1
        self.peripheral = p
        p.setDelegate_(self)
        print("connecting to %s…" % (p.name() or p.identifier().UUIDString()))
        self.manager.connectPeripheral_options_(p, None)
        AppHelper.callLater(self.timeout, self._connect_timeout)

    def _connect_timeout(self):
        if self.meta_char is None and self.peripheral is not None:
            print("  connect/discovery slow; still waiting…")

    def centralManager_didDiscoverPeripheral_advertisementData_RSSI_(self, central, p, adv, rssi):
        central.stopScan()
        self.candidates = [p]
        self.cand_i = 0
        self._try_next()

    def centralManager_didConnectPeripheral_(self, central, peripheral):
        print("connected; discovering service…")
        peripheral.discoverServices_([SERVICE_UUID])

    def centralManager_didFailToConnectPeripheral_error_(self, central, peripheral, error):
        print("failed to connect: %s" % error)
        self._try_next()

    def peripheral_didDiscoverServices_(self, peripheral, error):
        if error is not None:
            _fail("environment error: service discovery failed: %s" % error)
            return
        svc = next((s for s in (peripheral.services() or []) if _uuid_eq(s.UUID(), SERVICE_UUID)), None)
        if svc is None:
            self._try_next()
            return
        peripheral.discoverCharacteristics_forService_([META_UUID, DATA_UUID, CURSOR_UUID], svc)

    def peripheral_didDiscoverCharacteristicsForService_error_(self, peripheral, service, error):
        if error is not None:
            _fail("environment error: characteristic discovery failed: %s" % error)
            return
        chars = service.characteristics() or []
        self.meta_char = next((c for c in chars if _uuid_eq(c.UUID(), META_UUID)), None)
        self.data_char = next((c for c in chars if _uuid_eq(c.UUID(), DATA_UUID)), None)
        self.cursor_char = next((c for c in chars if _uuid_eq(c.UUID(), CURSOR_UUID)), None)
        if self.meta_char is None or self.data_char is None:
            print("\n== VERDICT ==")
            print("  FIRMWARE: KeymapMeta/KeymapData characteristics ABSENT "
                  "(meta=%s data=%s)." % (self.meta_char is not None, self.data_char is not None))
            print("  → the keymap feature is not compiled into this firmware "
                  "(CONFIG_ZMK_KEYBEACON_KEYMAP) or you flashed an old build.")
            _fail("", 1)
            return
        if self.cursor_char is None:
            print("note: AA7 page cursor ABSENT → firmware is pre-KBP-1.4, "
                  "AA6 will be truncated at 512 bytes")
        else:
            print("page cursor AA7 present → reading KeymapData in %d-byte pages" % PAGE_SIZE)
        print("reading KeymapMeta (AA5)…")
        peripheral.readValueForCharacteristic_(self.meta_char)

    def peripheral_didWriteValueForCharacteristic_error_(self, peripheral, characteristic, error):
        if not _uuid_eq(characteristic.UUID(), CURSOR_UUID):
            return
        if error is not None:
            _fail("environment error: cursor write rejected: %s" % error)
            return
        peripheral.readValueForCharacteristic_(self.data_char)

    def _write_cursor(self, offset):
        self.page_offset = offset
        payload = offset.to_bytes(2, "little")
        print("\n  → page at offset %d (0x%04X)" % (offset, offset))
        self.peripheral.writeValue_forCharacteristic_type_(
            payload, self.cursor_char, 0  # CBCharacteristicWriteWithResponse
        )

    def peripheral_didUpdateValueForCharacteristic_error_(self, peripheral, characteristic, error):
        if error is not None:
            _fail("environment error: read failed: %s" % error)
            return
        data = _bytes(characteristic.value())
        if _uuid_eq(characteristic.UUID(), META_UUID):
            print("\n== KeymapMeta (AA5) — %d bytes ==" % len(data))
            print(hexdump(data))
            self.meta = parse_meta(data)
            if self.meta is None:
                print("\n!! meta <7 bytes — firmware suspect")
                _fail("", 1)
                return
            print("\n  crc32=0x%08X  layer_count=%d  key_count=%d  layer_names=%r"
                  % (self.meta["crc32"], self.meta["layer_count"],
                     self.meta["key_count"], self.meta["layer_names"]))
            print("\nreading KeymapData (AA6)…")
            if self.cursor_char is not None:
                self.accumulated = bytearray()
                self._write_cursor(0)
            else:
                peripheral.readValueForCharacteristic_(self.data_char)
            return

        # DATA page
        if self.cursor_char is None:
            self._report_data(data)
            return

        self.accumulated += data
        expected = self._expected_len()
        print("     got %d bytes (total %d / %d)" % (len(data), len(self.accumulated), expected))
        if len(self.accumulated) >= expected or len(data) < PAGE_SIZE:
            self._report_data(bytes(self.accumulated))
            return
        self._write_cursor(len(self.accumulated))

    def _expected_len(self):
        m = self.meta
        return m["key_count"] * 12 + m["layer_count"] * m["key_count"] * 5

    def _report_data(self, data):
        m = self.meta
        expected = self._expected_len()
        print("\n== KeymapData (AA6) — %d bytes (expected %d) ==" % (len(data), expected))
        print(hexdump(data[:192]) + ("\n  …(truncated)" if len(data) > 192 else ""))
        keys = parse_keys(data, m["key_count"])
        print("\n  parsed key_entries = %d" % len(keys))
        for i, k in enumerate(keys[:6]):
            print("    key[%d] x=%d y=%d w=%d h=%d r=%d rx=%d ry=%d" % (i, *k))
        print("\n== VERDICT ==")
        code = 0
        if m["key_count"] == 0:
            print("  FIRMWARE BUG: key_count=0 → no physical layout exposed; app renders nothing.")
            code = 1
        elif len(data) < expected:
            print("  FIRMWARE/TRANSPORT BUG: KeymapData truncated (%d < %d)." % (len(data), expected))
            if self.cursor_char is None:
                print("  → no AA7 page cursor: firmware is pre-KBP-1.4 and cannot exceed the "
                      "512-byte ATT attribute ceiling. Flash >= v1.4.0.")
            code = 1
        elif keys and all(k[2] == 0 and k[3] == 0 for k in keys):
            print("  FIRMWARE BUG: all keys w=h=0 → zero-size (invisible) rects.")
            code = 1
        elif _looks_synthetic(keys):
            print("  FIRMWARE BUG: coordinates are the SYNTHETIC GRID fallback, not a real "
                  "physical layout.")
            print("  → every key is w=h=10 spaced 100 apart, which only happens when "
                  "pick_keymap_layout() finds no layout with keys.")
            print("  → check that the shield does NOT choose zmk,matrix_transform alongside "
                  "zmk,physical-layout (ZMK ignores the layout in that case).")
            code = 1
        else:
            print("  BYTES GOOD: key_count=%d, full length, real physical layout." % m["key_count"])
            print("  → If the panel is still blank, the bug is APP-SIDE (parse/render).")
        AppHelper.stopEventLoop()
        globals()["_EXIT"] = code


def main():
    ap = argparse.ArgumentParser(description="KBP 1.3 keymap ground-truth probe (macOS)")
    ap.add_argument("--timeout", type=float, default=10.0)
    args = ap.parse_args()
    globals()["_EXIT"] = 2
    probe = Probe.alloc().initWithTimeout_(args.timeout)
    probe.manager = CB.CBCentralManager.alloc().initWithDelegate_queue_(probe, None)
    AppHelper.callLater(args.timeout * 3 + 5, AppHelper.stopEventLoop)
    AppHelper.runConsoleEventLoop(installInterrupt=True)
    return globals().get("_EXIT", 2)


if __name__ == "__main__":
    raise SystemExit(main())
