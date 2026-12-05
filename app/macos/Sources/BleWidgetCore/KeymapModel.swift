// Copyright (c) 2026 The TOTEM ZMK Contributors
// SPDX-License-Identifier: MIT

import Foundation

public enum BehaviorID: UInt8, Equatable, Codable {
    case kp          = 0x01
    case mt          = 0x02
    case lt          = 0x03
    case mo          = 0x04
    case to          = 0x05
    case tog         = 0x06
    case sl          = 0x07
    case sk          = 0x08
    case trans       = 0x09
    case none        = 0x0A
    case keyRepeat   = 0x0B
    case gresc       = 0x0C
    case capsWord    = 0x0D
    case kt          = 0x0E
    case td          = 0x10
    case macro       = 0x11
    case modMorph    = 0x12
    case bt          = 0x20
    case out         = 0x21
    case reset       = 0x22
    case bootloader  = 0x23
    case mkp         = 0x30
    case rgb         = 0x40
    case bl          = 0x41
    case extPower    = 0x42
    case softOff     = 0x43
    case studioUnlock = 0x44
    case unknown     = 0xFF
}

public struct KeyEntry: Equatable, Codable {
    public let x: Int16
    public let y: Int16
    public let w: UInt8
    public let h: UInt8
    public let r: Int16
    public let rx: Int16
    public let ry: Int16

    public init(x: Int16, y: Int16, w: UInt8, h: UInt8, r: Int16, rx: Int16, ry: Int16) {
        self.x = x; self.y = y; self.w = w; self.h = h
        self.r = r; self.rx = rx; self.ry = ry
    }
}

public struct BindingEntry: Equatable, Codable {
    public let behaviorID: BehaviorID
    public let param1: UInt16
    public let param2: UInt16

    public init(behaviorID: BehaviorID, param1: UInt16, param2: UInt16) {
        self.behaviorID = behaviorID
        self.param1 = param1
        self.param2 = param2
    }

    public func displayLabel(layerNames: [String]) -> String {
        switch behaviorID {
        case .kp:
            return kpLabel()
        case .mt:
            return "\(modLabel(param1))/\(hid(param2))"
        case .lt:
            let name = layerNames.indices.contains(Int(param1)) ? layerNames[Int(param1)] : "L\(param1)"
            return "\(name)/\(hid(param2))"
        case .mo:
            return "MO(\(param1))"
        case .to:
            return "TO(\(param1))"
        case .tog:
            return "TOG(\(param1))"
        case .sl:
            return "SL(\(param1))"
        case .sk:
            return "SK(\(hid(param1)))"
        case .trans:
            return "▽"
        case .none:
            return "∅"
        case .keyRepeat:
            return "⟳"
        case .gresc:
            return "⎋/`"
        case .capsWord:
            return "CAPS"
        case .kt:
            return "KT(\(hid(param1)))"
        case .td:
            return "TD"
        case .macro:
            return "▶M"
        case .modMorph:
            return "MM"
        case .bt:
            return btLabel(param1)
        case .out:
            return param1 == 1 ? "USB" : param1 == 2 ? "BLE" : "OUT"
        case .reset:
            return "RST"
        case .bootloader:
            return "BOOT"
        case .mkp:
            return mkpLabel()
        case .rgb:
            return "RGB"
        case .bl:
            return "BL"
        case .extPower:
            return "PWR"
        case .softOff:
            return "OFF"
        case .studioUnlock:
            return "STU"
        case .unknown:
            return "?"
        }
    }

    private func hid(_ code: UInt16) -> String {
        HIDKeyLabel.label(for: code)
    }

    /// KBP >= 1.4.4 packs `(mods << 8) | page` into `param2` for `&kp`.
    /// Older firmware sends 0, so fall back to guessing from the usage alone.
    private func kpLabel() -> String {
        guard param2 != 0 else { return HIDKeyLabel.label(for: param1) }
        return HIDKeyLabel.label(usage: param1,
                                 page: UInt8(param2 & 0xFF),
                                 mods: UInt8((param2 >> 8) & 0xFF))
    }

    /// ZMK `&mkp` carries a mouse-button bitmask: bit 0 = MB1 (left click)
    /// through bit 4 = MB5. Combinations render as `MKP1+MKP3`.
    private func mkpLabel() -> String {
        let buttons = (0..<5).compactMap { bit in
            param1 & (UInt16(1) << UInt16(bit)) != 0 ? "MKP\(bit + 1)" : nil
        }
        return buttons.isEmpty ? "MKP" : buttons.joined(separator: "+")
    }

    private func modLabel(_ mods: UInt16) -> String {
        HIDKeyLabel.modifierLabel(UInt8(truncatingIfNeeded: mods))
    }

    private func btLabel(_ cmd: UInt16) -> String {
        switch cmd {
        case 0: return "BT CLR"
        case 1: return "BT NXT"
        case 2: return "BT PRV"
        default: return "BT\(cmd)"
        }
    }
}

public struct KeymapMeta: Equatable, Codable {
    public let crc32: UInt32
    public let layerCount: UInt8
    public let keyCount: UInt16
    public let layerNames: [String]

    public init(crc32: UInt32, layerCount: UInt8, keyCount: UInt16, layerNames: [String]) {
        self.crc32 = crc32
        self.layerCount = layerCount
        self.keyCount = keyCount
        self.layerNames = layerNames
    }

    public static func parse(_ data: Data) -> KeymapMeta? {
        guard data.count >= 7 else { return nil }
        let crc = data.withUnsafeBytes { ptr in
            ptr.loadUnaligned(fromByteOffset: 0, as: UInt32.self).littleEndian
        }
        let layerCount = data[4]
        let keyCount = UInt16(data[5]) | (UInt16(data[6]) << 8)
        var names: [String] = []
        if data.count > 7 {
            let nameData = data.subdata(in: 7..<data.count)
            let parts = nameData.split(separator: 0, omittingEmptySubsequences: false)
            names = parts.compactMap { String(bytes: $0, encoding: .utf8) }
        }
        return KeymapMeta(crc32: crc, layerCount: layerCount, keyCount: keyCount, layerNames: names)
    }
}

public struct KeymapSnapshot: Equatable, Codable {
    public let meta: KeymapMeta
    public let keys: [KeyEntry]
    public let bindings: [[BindingEntry]]
    public let layoutSource: LayoutSource

    public init(meta: KeymapMeta, keys: [KeyEntry], bindings: [[BindingEntry]],
                layoutSource: LayoutSource = .firmware) {
        self.meta = meta
        self.keys = keys
        self.bindings = bindings
        self.layoutSource = layoutSource
    }

    private enum CodingKeys: String, CodingKey {
        case meta, keys, bindings, layoutSource
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        meta = try c.decode(KeymapMeta.self, forKey: .meta)
        keys = try c.decode([KeyEntry].self, forKey: .keys)
        bindings = try c.decode([[BindingEntry]].self, forKey: .bindings)
        layoutSource = try c.decodeIfPresent(LayoutSource.self, forKey: .layoutSource) ?? .firmware
    }

    /// Replace a synthetic linear layout with a known geometry from the
    /// bundled `LayoutLibrary`, keyed by BLE device name. Bindings are
    /// untouched; only the geometry changes.
    public func applyingLibraryLayout(
        deviceName: String,
        library: LayoutLibrary = .shared
    ) -> KeymapSnapshot {
        guard LayoutLibrary.isLinearFallback(keys) else { return self }
        guard let entry = library.lookup(deviceName: deviceName,
                                          keyCount: keys.count) else {
            return KeymapSnapshot(meta: meta, keys: keys, bindings: bindings,
                                  layoutSource: .linearUnknown)
        }
        return KeymapSnapshot(meta: meta, keys: entry.keys, bindings: bindings,
                              layoutSource: .library(entry))
    }

    public static func parse(meta: KeymapMeta, data: Data) -> KeymapSnapshot? {
        let keyCount = Int(meta.keyCount)
        let layerCount = Int(meta.layerCount)
        let keyBlockSize = keyCount * 12
        let bindingBlockSize = layerCount * keyCount * 5
        guard data.count >= keyBlockSize + bindingBlockSize else { return nil }

        var keys: [KeyEntry] = []
        for i in 0..<keyCount {
            let off = i * 12
            let x  = Int16(bitPattern: UInt16(data[off])     | UInt16(data[off+1]) << 8)
            let y  = Int16(bitPattern: UInt16(data[off+2])   | UInt16(data[off+3]) << 8)
            let w  = data[off+4]
            let h  = data[off+5]
            let r  = Int16(bitPattern: UInt16(data[off+6])   | UInt16(data[off+7]) << 8)
            let rx = Int16(bitPattern: UInt16(data[off+8])   | UInt16(data[off+9]) << 8)
            let ry = Int16(bitPattern: UInt16(data[off+10])  | UInt16(data[off+11]) << 8)
            keys.append(KeyEntry(x: x, y: y, w: w, h: h, r: r, rx: rx, ry: ry))
        }

        var bindings: [[BindingEntry]] = []
        for l in 0..<layerCount {
            var row: [BindingEntry] = []
            for k in 0..<keyCount {
                let off = keyBlockSize + (l * keyCount + k) * 5
                let bid = BehaviorID(rawValue: data[off]) ?? .unknown
                let p1 = UInt16(data[off+1]) | UInt16(data[off+2]) << 8
                let p2 = UInt16(data[off+3]) | UInt16(data[off+4]) << 8
                row.append(BindingEntry(behaviorID: bid, param1: p1, param2: p2))
            }
            bindings.append(row)
        }

        return KeymapSnapshot(meta: meta, keys: keys, bindings: bindings)
    }
}

public enum HIDKeyLabel {
    /// HID usage pages a ZMK `&kp` keycode can carry.
    public enum Page {
        public static let genericDesktop: UInt8 = 0x01
        public static let keyboard: UInt8 = 0x07
        public static let consumer: UInt8 = 0x0C
    }

    /// Legacy entry point: KBP <= 1.3 truncated the keycode to 16 bits, so the
    /// usage page is gone. Prefer the keyboard page, then fall back to the
    /// consumer page for usages only defined there (`C_VOL_UP` = 0xE9) or where
    /// the consumer meaning is the realistic one on a keyboard
    /// (`C_PLAY_PAUSE` = 0xCD collides with keypad space).
    public static func label(for code: UInt16) -> String {
        if legacyConsumerFirst.contains(code), let name = consumerPage[code] {
            return name
        }
        if let name = keyboardPage[code] { return name }
        if let name = consumerPage[code] { return name }
        return String(format: "0x%02X", code)
    }

    /// Label for a keycode that still carries its usage page (KBP >= 1.4.4
    /// packs `(mods << 8) | page` into `binding_entry.param2`) plus the implicit
    /// modifiers ZMK folds into the keycode (`LC(...)`, `LS(...)`).
    public static func label(usage: UInt16, page: UInt8, mods: UInt8 = 0) -> String {
        let base = name(usage: usage, page: page)
        guard mods != 0 else { return base }
        return modifierLabel(mods) + base
    }

    private static func name(usage: UInt16, page: UInt8) -> String {
        switch page {
        case Page.keyboard:
            if let name = keyboardPage[usage] { return name }
            return String(format: "0x%02X", usage)
        case Page.consumer:
            if let name = consumerPage[usage] { return name }
            return String(format: "C 0x%02X", usage)
        case Page.genericDesktop:
            if let name = genericDesktopPage[usage] { return name }
            return String(format: "GD 0x%02X", usage)
        default:
            return String(format: "P%02X 0x%02X", page, usage)
        }
    }

    /// HID keyboard-report modifier bits: 0-3 are left Ctrl/Shift/Alt/GUI,
    /// 4-7 the right-hand pair (ZMK's `MOD_*` constants use the same order).
    public static func modifierLabel(_ mods: UInt8) -> String {
        var parts: [String] = []
        if mods & 0x01 != 0 { parts.append("⌃") }
        if mods & 0x02 != 0 { parts.append("⇧") }
        if mods & 0x04 != 0 { parts.append("⌥") }
        if mods & 0x08 != 0 { parts.append("⌘") }
        if mods & 0x10 != 0 { parts.append("⌃") }
        if mods & 0x20 != 0 { parts.append("⇧") }
        if mods & 0x40 != 0 { parts.append("⌥") }
        if mods & 0x80 != 0 { parts.append("⌘") }
        return parts.isEmpty ? "MOD" : parts.joined()
    }

    /// Legacy collisions where the consumer-page reading wins. Modifier usages
    /// (0xE0-0xE7) are deliberately excluded: `&kp LALT` must stay ⌥ even
    /// though 0xE2 is also C_MUTE.
    static let legacyConsumerFirst: Set<UInt16> = [0xB4, 0xB6, 0xB7, 0xCD]

    static let keyboardPage: [UInt16: String] = [
        0x04: "A", 0x05: "B", 0x06: "C", 0x07: "D",
        0x08: "E", 0x09: "F", 0x0A: "G", 0x0B: "H",
        0x0C: "I", 0x0D: "J", 0x0E: "K", 0x0F: "L",
        0x10: "M", 0x11: "N", 0x12: "O", 0x13: "P",
        0x14: "Q", 0x15: "R", 0x16: "S", 0x17: "T",
        0x18: "U", 0x19: "V", 0x1A: "W", 0x1B: "X",
        0x1C: "Y", 0x1D: "Z", 0x1E: "1", 0x1F: "2",
        0x20: "3", 0x21: "4", 0x22: "5", 0x23: "6",
        0x24: "7", 0x25: "8", 0x26: "9", 0x27: "0",
        0x28: "↵", 0x29: "⎋", 0x2A: "⌫", 0x2B: "⇥",
        0x2C: "␣", 0x2D: "-", 0x2E: "=", 0x2F: "[",
        0x30: "]", 0x31: "\\", 0x32: "#", 0x33: ";",
        0x34: "'", 0x35: "`", 0x36: ",", 0x37: ".",
        0x38: "/", 0x39: "⇪", 0x3A: "F1", 0x3B: "F2",
        0x3C: "F3", 0x3D: "F4", 0x3E: "F5", 0x3F: "F6",
        0x40: "F7", 0x41: "F8", 0x42: "F9", 0x43: "F10",
        0x44: "F11", 0x45: "F12", 0x46: "PrtSc", 0x47: "ScrLk",
        0x48: "Pause", 0x49: "Ins", 0x4A: "Home", 0x4B: "PgUp",
        0x4C: "Del", 0x4D: "End", 0x4E: "PgDn", 0x4F: "→",
        0x50: "←", 0x51: "↓", 0x52: "↑", 0x53: "Num",
        0x54: "KP/", 0x55: "KP*", 0x56: "KP-", 0x57: "KP+",
        0x58: "KP↵", 0x59: "KP1", 0x5A: "KP2", 0x5B: "KP3",
        0x5C: "KP4", 0x5D: "KP5", 0x5E: "KP6", 0x5F: "KP7",
        0x60: "KP8", 0x61: "KP9", 0x62: "KP0", 0x63: "KP.",
        0x64: "\\", 0x65: "Menu", 0x66: "PWR", 0x67: "KP=",
        0x68: "F13", 0x69: "F14", 0x6A: "F15", 0x6B: "F16",
        0x6C: "F17", 0x6D: "F18", 0x6E: "F19", 0x6F: "F20",
        0x70: "F21", 0x71: "F22", 0x72: "F23", 0x73: "F24",
        0x74: "Exec", 0x75: "Help", 0x76: "Menu", 0x77: "Select",
        0x78: "Stop", 0x79: "Again", 0x7A: "Undo", 0x7B: "Cut",
        0x7C: "Copy", 0x7D: "Paste", 0x7E: "Find", 0x7F: "MUTE",
        0x80: "VOL+", 0x81: "VOL-", 0x82: "CapsLk", 0x83: "NumLk",
        0x84: "ScrLk", 0x85: "KP,", 0x86: "KP=", 0x87: "INT1",
        0x88: "INT2", 0x89: "INT3", 0x8A: "INT4", 0x8B: "INT5",
        0x8C: "INT6", 0x8D: "INT7", 0x8E: "INT8", 0x8F: "INT9",
        0x90: "LANG1", 0x91: "LANG2", 0x92: "LANG3", 0x93: "LANG4",
        0x94: "LANG5", 0x95: "LANG6", 0x96: "LANG7", 0x97: "LANG8",
        0x98: "LANG9", 0x99: "Erase", 0x9A: "SysReq", 0x9B: "Cancel",
        0x9C: "Clear", 0x9D: "Prior", 0x9E: "Return", 0x9F: "Sep",
        0xA0: "Out", 0xA1: "Oper", 0xA2: "ClrAgn", 0xA3: "CrSel",
        0xA4: "ExSel", 0xB4: "CurU", 0xB6: "(", 0xB7: ")",
        0xCD: "KP␣", 0xD8: "KPClr", 0xE0: "⌃", 0xE1: "⇧",
        0xE2: "⌥", 0xE3: "⌘", 0xE4: "⌃", 0xE5: "⇧",
        0xE6: "⌥", 0xE7: "⌘",
    ]

    static let consumerPage: [UInt16: String] = [
        0x30: "PWR", 0x31: "RST", 0x32: "SLEEP", 0x34: "SLEEP",
        0x40: "MENU", 0x41: "PICK", 0x42: "MENU↑", 0x43: "MENU↓",
        0x44: "MENU←", 0x45: "MENU→", 0x46: "MENU⎋", 0x47: "MENU+",
        0x48: "MENU-", 0x60: "DATA", 0x61: "CC", 0x65: "SNAP",
        0x67: "PIP", 0x69: "RED", 0x6A: "GREEN", 0x6B: "BLUE",
        0x6C: "YELLOW", 0x6D: "ASPECT", 0x6F: "BRI+", 0x70: "BRI-",
        0x72: "BL", 0x73: "BRI MIN", 0x74: "BRI MAX", 0x75: "BRI AUTO",
        0x82: "STEP", 0x83: "RECALL", 0x88: "COMP", 0x89: "TV",
        0x8A: "WWW", 0x8B: "DVD", 0x8C: "PHONE", 0x8D: "GUIDE",
        0x8E: "VIDEO", 0x8F: "GAMES", 0x90: "MSG", 0x91: "CD",
        0x92: "VCR", 0x93: "TUNER", 0x94: "QUIT", 0x95: "HELP",
        0x96: "TAPE", 0x97: "CABLE", 0x98: "SAT", 0x9A: "HOME",
        0x9C: "CH+", 0x9D: "CH-", 0xA0: "VCR+", 0xB0: "▶",
        0xB1: "⏸", 0xB2: "⏺", 0xB3: "⏩", 0xB4: "⏪",
        0xB5: "NEXT", 0xB6: "PREV", 0xB7: "STOP", 0xB8: "EJECT",
        0xB9: "SHUF", 0xBC: "REPEAT", 0xBF: "SLOW", 0xCC: "STOP⏏",
        0xCD: "⏯", 0xCF: "VOICE", 0xE2: "MUTE", 0xE5: "BASS+",
        0xE9: "VOL+", 0xEA: "VOL-", 0xF5: "SLOW", 0x173: "ALT AUD+",
        0x183: "CCC", 0x184: "WORD", 0x185: "EDITOR", 0x186: "SHEET",
        0x187: "GRAPHICS", 0x188: "SLIDES", 0x189: "DB", 0x18A: "MAIL",
        0x18B: "NEWS", 0x18C: "VMAIL", 0x18D: "CONTACTS", 0x18E: "CAL",
        0x18F: "TASKS", 0x190: "JOURNAL", 0x191: "FINANCE", 0x192: "CALC",
        0x193: "CAPTURE", 0x194: "COMPUTER", 0x196: "WEB", 0x199: "CHAT",
        0x19C: "LOGOFF", 0x19E: "LOCK", 0x19F: "CTRLPANEL", 0x1A2: "SEL TASK",
        0x1A3: "NEXT TASK", 0x1A4: "PREV TASK", 0x1A6: "HELP", 0x1A7: "DOCS",
        0x1AB: "SPELL", 0x1AE: "KBD LAYOUT", 0x1B1: "SCREENSAVER", 0x1B4: "FILES",
        0x1B6: "IMAGES", 0x1B7: "AUDIO", 0x1B8: "MOVIES", 0x1BC: "IM",
        0x1BD: "OEM", 0x201: "NEW", 0x202: "OPEN", 0x203: "CLOSE",
        0x204: "EXIT", 0x207: "SAVE", 0x208: "PRINT", 0x209: "PROPS",
        0x21A: "UNDO", 0x21B: "COPY", 0x21C: "CUT", 0x21D: "PASTE",
        0x21F: "FIND", 0x221: "SEARCH", 0x222: "GOTO", 0x223: "HOME",
        0x224: "BACK", 0x225: "FWD", 0x226: "STOP", 0x227: "REFRESH",
        0x22A: "MARKS", 0x22D: "ZOOM+", 0x22E: "ZOOM-", 0x22F: "ZOOM",
        0x232: "VIEW", 0x233: "SCR+", 0x234: "SCR-", 0x23D: "EDIT",
        0x25F: "CANCEL", 0x269: "INSERT", 0x26A: "DEL", 0x279: "REDO",
        0x289: "REPLY", 0x28B: "FWD MAIL", 0x28C: "SEND", 0x29F: "SHOW ALL",
        0x2A2: "APPS", 0x2C7: "IA PREV", 0x2C8: "IA NEXT", 0x2C9: "IA GPREV",
        0x2CA: "IA GNEXT", 0x2CB: "IA OK", 0x2CC: "IA ESC",
    ]

    static let genericDesktopPage: [UInt16: String] = [
        0x81: "PWR", 0x82: "SLEEP", 0x83: "WAKE",
    ]
}
