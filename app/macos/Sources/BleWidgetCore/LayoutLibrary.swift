// Copyright (c) 2026 The KeyBeacon Contributors
// SPDX-License-Identifier: MIT

import Foundation

/// One known keyboard's physical geometry, keyed for lookup by BLE device
/// name keyword + exact key count. Coordinates use the same units as the
/// KBP 1.4 `key_entry` (x/y 0.01u, w/h 0.1u, r/rx/ry 0.01°).
public struct LayoutEntry: Equatable, Codable {
    public let id: String
    public let displayName: String
    public let keywords: [String]
    public let keyCount: Int
    public let keys: [KeyEntry]

    public init(id: String, displayName: String, keywords: [String], keyCount: Int, keys: [KeyEntry]) {
        self.id = id
        self.displayName = displayName
        self.keywords = keywords
        self.keyCount = keyCount
        self.keys = keys
    }

    func matches(deviceName: String, keyCount: Int) -> Bool {
        guard keyCount == self.keyCount else { return false }
        let lowered = deviceName.lowercased()
        return keywords.contains { lowered.contains($0) }
    }
}

/// Where the rendered geometry came from.
public enum LayoutSource: Equatable, Codable {
    case firmware
    case library(LayoutEntry)
    case linearUnknown
}

public struct LayoutLibrary {
    public static let shared = LayoutLibrary(entries: LayoutLibraryData.entries)

    private let entries: [LayoutEntry]

    public init(entries: [LayoutEntry]) {
        self.entries = entries
    }

    /// First entry whose keyword is contained in `deviceName` (case-insensitive)
    /// AND whose expected key count matches exactly.
    public func lookup(deviceName: String, keyCount: Int) -> LayoutEntry? {
        entries.first { $0.matches(deviceName: deviceName, keyCount: keyCount) }
    }

    /// The exact pattern the firmware's synthetic fallback writes when the
    /// shield has no `zmk,physical-layout` node: every key at y=0, no
    /// rotation, x = index * 100.
    public static func isLinearFallback(_ keys: [KeyEntry]) -> Bool {
        guard keys.count > 1 else { return false }
        for (i, k) in keys.enumerated() {
            if k.y != 0 || k.r != 0 || k.rx != 0 || k.ry != 0 { return false }
            if k.x != Int16(i * 100) { return false }
        }
        return true
    }
}
