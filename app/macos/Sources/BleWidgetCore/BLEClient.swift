// Copyright (c) 2026 The TOTEM ZMK Contributors
// SPDX-License-Identifier: MIT

import Foundation
import CoreBluetooth

public enum BLEConnectionState {
    case connecting
    case connected
    case notConnected
    case unavailable
}

public protocol BLEClientDelegate: AnyObject {
    func bleClient(_ client: BLEClient, didUpdate status: KeyboardStatus)
    func bleClient(_ client: BLEClient, didChangeState state: BLEConnectionState)
    func bleClient(_ client: BLEClient, didChangeActiveKeyboard keyboard: CompatibleKeyboard?)
    func bleClient(_ client: BLEClient, didUpdateCandidates keyboards: [CompatibleKeyboard])
    /// A KeyBeacon-family keyboard was found whose protocol version this app does
    /// not support (unknown/newer service UUID). It is NOT connected/parsed; the
    /// host surfaces a clear "unsupported protocol version" message (FR-014, SC-007).
    func bleClient(_ client: BLEClient, didDetectUnsupported keyboards: [CompatibleKeyboard])
    /// KBP 1.1 Connectivity characteristic update (optional characteristic;
    /// delegate receives this only when the keyboard exposes `AA440AA2-…`).
    func bleClient(_ client: BLEClient, didUpdateConnectivity status: ConnectivityStatus)
    /// KBP 1.1 Battery characteristic update (optional characteristic;
    /// delegate receives this only when the keyboard exposes `AA440AA3-…`).
    func bleClient(_ client: BLEClient, didUpdateBattery status: BatteryStatus)
    /// `AA440AA2-…` is not present on the connected keyboard — host MUST hide
    /// the entire 1.1 UI card (invariant IV-X1 / U-5). This is a one-shot
    /// callback fired at characteristic-discovery time.
    func bleClient(_ client: BLEClient, didDetermineKBPMinor minor: KBPMinor)
    /// Per-link host context update (spec 005, KBP 1.2): the derived five-state
    /// status answering "is this keyboard in use *on this computer*?". Fired on
    /// every relevant input change (AA2 notify, AA4 read, connect/disconnect).
    /// `nil` means the keyboard exposes no `AA440AA4-…` (old firmware) or the
    /// link is down → the host hides the per-link row (no new UI, CF-8).
    func bleClient(_ client: BLEClient, didUpdateHostStatus status: LocalHostStatus?)
    func bleClient(_ client: BLEClient, didUpdateKeymapAvailability supported: Bool)
}

public extension BLEClientDelegate {
    func bleClient(_ client: BLEClient, didChangeActiveKeyboard keyboard: CompatibleKeyboard?) {}
    func bleClient(_ client: BLEClient, didUpdateCandidates keyboards: [CompatibleKeyboard]) {}
    func bleClient(_ client: BLEClient, didDetectUnsupported keyboards: [CompatibleKeyboard]) {}
    func bleClient(_ client: BLEClient, didUpdateConnectivity status: ConnectivityStatus) {}
    func bleClient(_ client: BLEClient, didUpdateBattery status: BatteryStatus) {}
    func bleClient(_ client: BLEClient, didDetermineKBPMinor minor: KBPMinor) {}
    func bleClient(_ client: BLEClient, didUpdateHostStatus status: LocalHostStatus?) {}
    func bleClient(_ client: BLEClient, didUpdateKeymapAvailability supported: Bool) {}
}

/// Declared MINOR of the currently connected keyboard, derived from GATT
/// characteristic presence (per protocol/README.md §14.5).
public enum KBPMinor: Equatable {
    case onePointZero
    case onePointOne(hasBattery: Bool)
    case onePointTwo
    case onePointThree
    case unknown
}

public final class BLEClient: NSObject {
    public static let serviceUUID = CBUUID(
        string: "AA440AA0-F5ED-4C48-84A1-8062D20D3D55"
    )
    public static let characteristicUUID = CBUUID(
        string: "AA440AA1-F5ED-4C48-84A1-8062D20D3D55"
    )
    public static let connectivityCharacteristicUUID = CBUUID(
        string: "AA440AA2-F5ED-4C48-84A1-8062D20D3D55"
    )
    public static let batteryCharacteristicUUID = CBUUID(
        string: "AA440AA3-F5ED-4C48-84A1-8062D20D3D55"
    )
    public static let linkSlotCharacteristicUUID = CBUUID(
        string: "AA440AA4-F5ED-4C48-84A1-8062D20D3D55"
    )
    public static let keymapMetaCharacteristicUUID = CBUUID(
        string: "AA440AA5-F5ED-4C48-84A1-8062D20D3D55"
    )
    public static let keymapDataCharacteristicUUID = CBUUID(
        string: "AA440AA6-F5ED-4C48-84A1-8062D20D3D55"
    )
    public static let keymapCursorCharacteristicUUID = CBUUID(
        string: "AA440AA7-F5ED-4C48-84A1-8062D20D3D55"
    )
    private static let hidServiceUUID = CBUUID(string: "1812")

    public weak var delegate: BLEClientDelegate?

    private let settings = AppSettings()
    private var central: CBCentralManager!

    // Committed (active) connection.
    private var peripheral: CBPeripheral?
    private var characteristic: CBCharacteristic?
    private var connectivityCharacteristic: CBCharacteristic?
    private var batteryCharacteristic: CBCharacteristic?
    private var linkSlotCharacteristic: CBCharacteristic?
    private var keymapMetaCharacteristic: CBCharacteristic?
    private var keymapDataCharacteristic: CBCharacteristic?
    private var keymapCursorCharacteristic: CBCharacteristic?
    private var activeKeyboard: CompatibleKeyboard?

    // Cache of the current CapabilityMatrix for the active keyboard (parsed
    // from the first Connectivity payload). Needed to decide Battery payload
    // length (invariants C-B1 / C-B2).
    private var cachedCapability: CapabilityMatrix?

    // Latest parsed AA2 snapshot + AA4 link slot, cached so the per-link host
    // status (spec 005 / KBP 1.2) can be re-derived whenever either side
    // changes. Cleared on disconnect so a stale in-use claim never persists.
    private var latestConnectivity: ConnectivityStatus?
    // Session-scoped AA4 cache + learnedAt (US2 / T033). AA4 is READ-only, so
    // the slot is re-read on reconnect, on active-profile change, when an open
    // profile closes, and on a fallback timer — then re-learned here.
    private var linkSlotCache = LinkSlotCache()

    // Last per-link status pushed to the delegate, so degrade diagnostics
    // (hostlink.unresolved / hostlink.cannot_determine) fire exactly once per
    // transition, not on every recompute (FR-013).
    private var lastHostStatus: LocalHostStatus?

    // Discovery scan: connect each potential, confirm the custom service via
    // GATT, and keep only genuinely compatible keyboards (identity by service,
    // not by name). Compatible peripherals stay connected through the scan so
    // the chosen one is activated in place — no disconnect/reconnect race.
    private var scanQueue: [CBPeripheral] = []
    private var confirmedCompatible: [CBPeripheral] = []
    private var detectedUnsupported: [CBPeripheral] = []
    private var probeTarget: CBPeripheral?

    private var reconnectTimer: Timer?
    private let reconnectInterval: TimeInterval = 3

    // US2 (T031): AA4 has no NOTIFY, so a low-frequency fallback re-read keeps
    // the per-link slot fresh even if every event-driven trigger is missed
    // (e.g. a slot that was unresolved at connect time resolves later).
    private var linkReadTimer: Timer?
    private let linkReadFallbackInterval: TimeInterval = 60

    public override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
    }

    public func makeKeymapFetcher() -> KeymapDataFetcher {
        KeymapDataFetcher(
            peripheral: peripheral,
            metaCharacteristic: keymapMetaCharacteristic,
            dataCharacteristic: keymapDataCharacteristic,
            cursorCharacteristic: keymapCursorCharacteristic
        )
    }

    public func start() {
        attemptConnect()
    }

    /// Explicit user selection from the menu-bar chooser (FR-014/FR-015/FR-016):
    /// persist the choice and switch the single active connection to it.
    public func select(_ identifier: UUID) {
        settings.selectedKeyboardIdentifier = identifier
        if let current = peripheral, current.identifier != identifier {
            central.cancelPeripheralConnection(current)
            peripheral = nil
            characteristic = nil
            connectivityCharacteristic = nil
            batteryCharacteristic = nil
            linkSlotCharacteristic = nil
            keymapMetaCharacteristic = nil
            keymapDataCharacteristic = nil
            keymapCursorCharacteristic = nil
            cachedCapability = nil
            latestConnectivity = nil
            linkSlotCache.reset()
            lastHostStatus = nil
            activeKeyboard = nil
        }
        cancelScan()
        attemptConnect()
    }

    private func attemptConnect() {
        guard central.state == .poweredOn else { return }
        guard peripheral == nil, probeTarget == nil else { return }

        let potentials = central.retrieveConnectedPeripherals(
            withServices: [Self.hidServiceUUID, Self.serviceUUID]
        )
        releaseConfirmed()
        detectedUnsupported = []
        guard !potentials.isEmpty else {
            publishCandidates()
            delegate?.bleClient(self, didChangeState: .notConnected)
            scheduleReconnect()
            return
        }
        scanQueue = potentials
        delegate?.bleClient(self, didChangeState: .connecting)
        probeNext()
    }

    private func probeNext() {
        guard peripheral == nil, probeTarget == nil else { return }
        guard !scanQueue.isEmpty else { finishScan(); return }
        let p = scanQueue.removeFirst()
        probeTarget = p
        p.delegate = self
        central.connect(p, options: nil)
    }

    private func finishScan() {
        publishCandidates()
        let ids = confirmedCompatible.map { $0.identifier }
        guard let chosen = CompatibleKeyboard.resolveSelection(
                  candidates: ids, remembered: settings.selectedKeyboardIdentifier
              ),
              let target = confirmedCompatible.first(where: { $0.identifier == chosen })
        else {
            // Zero compatible → keep retrying; ≥2 compatible and none remembered
            // → await an explicit choice. Release the held probe connections.
            let onlyUnsupported = confirmedCompatible.isEmpty && !detectedUnsupported.isEmpty
            releaseConfirmed()
            if onlyUnsupported {
                let list = detectedUnsupported.map { p in
                    CompatibleKeyboard(
                        identifier: p.identifier,
                        name: p.name,
                        state: .notConnected,
                        isCompatible: false
                    )
                }
                delegate?.bleClient(self, didDetectUnsupported: list)
            }
            delegate?.bleClient(self, didChangeState: .notConnected)
            scheduleReconnect()
            return
        }

        settings.selectedKeyboardIdentifier = chosen
        // Drop the other held compatibles; keep the chosen one connected.
        for other in confirmedCompatible where other.identifier != chosen {
            central.cancelPeripheralConnection(other)
        }
        peripheral = target
        activate(target)
    }

    /// Activate a keyboard that is already connected (its custom service was
    /// confirmed during the scan): discover the characteristic in place.
    private func activate(_ p: CBPeripheral) {
        p.delegate = self
        if let service = p.services?.first(where: { $0.uuid == Self.serviceUUID }) {
            p.discoverCharacteristics(
                [
                    Self.characteristicUUID,
                    Self.connectivityCharacteristicUUID,
                    Self.batteryCharacteristicUUID,
                    Self.linkSlotCharacteristicUUID,
                    Self.keymapMetaCharacteristicUUID,
                    Self.keymapDataCharacteristicUUID,
                    Self.keymapCursorCharacteristicUUID,
                    Self.keymapCursorCharacteristicUUID,
                ],
                for: service
            )
        } else {
            p.discoverServices([Self.serviceUUID])
        }
    }

    private func publishCandidates() {
        let active = activeKeyboard?.identifier
        let list = confirmedCompatible.map { p in
            CompatibleKeyboard(
                identifier: p.identifier,
                name: p.name,
                state: p.identifier == active ? .connected : .notConnected,
                isCompatible: true
            )
        }
        delegate?.bleClient(self, didUpdateCandidates: list)
    }

    private func scheduleReconnect() {
        reconnectTimer?.invalidate()
        reconnectTimer = Timer.scheduledTimer(
            withTimeInterval: reconnectInterval, repeats: false
        ) { [weak self] _ in
            self?.attemptConnect()
        }
    }

    /// US2 (T031): schedule the low-frequency AA4 fallback re-read. AA4 has no
    /// NOTIFY, so this guards against a slot that was unresolved at connect time
    /// resolving later with no AA2 activity to trigger an event-driven re-read.
    private func startLinkReadFallback() {
        linkReadTimer?.invalidate()
        guard linkSlotCharacteristic != nil else { return }
        linkReadTimer = Timer.scheduledTimer(
            withTimeInterval: linkReadFallbackInterval, repeats: true
        ) { [weak self] _ in
            self?.readLinkSlot()
        }
    }

    private func cancelScan() {
        if let p = probeTarget {
            central.cancelPeripheralConnection(p)
        }
        probeTarget = nil
        scanQueue = []
        releaseConfirmed()
    }

    private func releaseConfirmed() {
        let active = peripheral?.identifier
        for p in confirmedCompatible where p.identifier != active {
            central.cancelPeripheralConnection(p)
        }
        confirmedCompatible = []
    }

    private func dropActiveConnection() {
        peripheral = nil
        characteristic = nil
        connectivityCharacteristic = nil
        batteryCharacteristic = nil
        linkSlotCharacteristic = nil
        keymapMetaCharacteristic = nil
        keymapDataCharacteristic = nil
        keymapCursorCharacteristic = nil
        cachedCapability = nil
        latestConnectivity = nil
        linkSlotCache.reset()
        lastHostStatus = nil
        activeKeyboard = nil
        linkReadTimer?.invalidate()
        linkReadTimer = nil
        delegate?.bleClient(self, didChangeState: .notConnected)
        delegate?.bleClient(self, didChangeActiveKeyboard: nil)
        // Per-link host row hides on disconnect (the global panel already shows
        // the disconnected state); a stale in-use claim MUST NOT survive (FR-009).
        // One structured diagnostic marks the link going down (FR-013).
        DiagnosticsLogger.connection.stateChanged(connected: false, reasonRaw: 0)
        delegate?.bleClient(self, didUpdateHostStatus: nil)
        publishCandidates()
    }

    private func tearDown() {
        cancelScan()
        if let p = peripheral {
            central.cancelPeripheralConnection(p)
        }
        peripheral = nil
        characteristic = nil
        connectivityCharacteristic = nil
        batteryCharacteristic = nil
        linkSlotCharacteristic = nil
        keymapMetaCharacteristic = nil
        keymapDataCharacteristic = nil
        keymapCursorCharacteristic = nil
        cachedCapability = nil
        latestConnectivity = nil
        linkSlotCache.reset()
        lastHostStatus = nil
        activeKeyboard = nil
        reconnectTimer?.invalidate()
        linkReadTimer?.invalidate()
        linkReadTimer = nil
    }

    // MARK: - KBP 1.1 handlers

    /// Decode a Connectivity payload (byte-level contract in protocol/README §14.3).
    private func handleConnectivityUpdate(_ data: Data) {
        guard let status = ConnectivityStatus.parse(from: data) else {
            DiagnosticsLogger.connection.connectivityShortPayload(length: data.count)
            return
        }
        // Consumer rules C-C3 / C-C6 / C-C7: enforce invariants, drop bits that
        // violate them, log capability.inconsistent.
        var effective = status.capability
        if !effective.isConsistent {
            let reasons = inconsistencyReasons(for: effective)
            DiagnosticsLogger.capability.inconsistent(
                byte: effective.rawByte,
                reason: reasons.joined(separator: " | ")
            )
            effective = sanitize(effective)
        }

        // Detect hot-reload (capability byte changed between notifies).
        if let previous = cachedCapability, previous.rawByte != effective.rawByte {
            DiagnosticsLogger.capability.mutated(
                fromByte: previous.rawByte, toByte: effective.rawByte
            )
        } else if cachedCapability == nil {
            DiagnosticsLogger.capability.discovered(
                byte: effective.rawByte,
                isSplit: effective.isSplit,
                hasHostConnection: effective.hasHostConnection,
                hasProfile: effective.hasProfile,
                hasSplitLink: effective.hasSplitLink,
                hasOutputEndpoint: effective.hasOutputEndpoint,
                hasLeftCharging: effective.hasLeftCharging,
                hasRightCharging: effective.hasRightCharging
            )
        }
        cachedCapability = effective

        // Log connection state changes (host_state.connected bit flip).
        DiagnosticsLogger.connection.stateChanged(
            connected: status.link.connected,
            reasonRaw: status.link.lastDisconnectReason.rawValue
        )

        // Clamp profile_index > profile_max_slots → diagnostic log; UI is
        // responsible for the clamping of displayed index.
        if effective.hasProfile,
           status.profile.maxSlots > 0,
           status.profile.index > status.profile.maxSlots {
            DiagnosticsLogger.profile.outOfRange(
                rawIndex: status.profile.index,
                maxSlots: status.profile.maxSlots
            )
        }

        delegate?.bleClient(self, didUpdateConnectivity: status)

        // Cache the AA2 snapshot and re-derive the per-link host status (spec
        // 005): active profile / output / connected all feed the five-state.
        let previous = latestConnectivity
        latestConnectivity = status
        recomputeHostStatus(connected: true)

        // US2 (T031): AA4 is READ-only — re-read it when the active profile
        // changed, or when an open/unassigned profile just became assigned.
        // This re-learns a slot that was unresolved at connect time (peer
        // address not yet matched to a bond) or after a re-pair, satisfying the
        // ≤1 s refresh requirement (FR-006) without a reconnect.
        let activeChanged = previous?.profile.index != status.profile.index
        let openClosed = (previous?.profile.isOpen == true) && !status.profile.isOpen
        if activeChanged || openClosed {
            readLinkSlot()
        }
    }

    /// Decode a Battery payload. Requires that `cachedCapability.isSplit` is
    /// known (set by `handleConnectivityUpdate`); otherwise defers to the
    /// payload length as a weak heuristic.
    private func handleBatteryUpdate(_ data: Data) {
        let isSplit = cachedCapability?.isSplit ?? (data.count == 2)
        guard let status = BatteryStatus.parse(from: data, isSplit: isSplit) else {
            DiagnosticsLogger.battery.lengthMismatch(
                expected: isSplit ? 2 : 1,
                got: data.count,
                isSplit: isSplit
            )
            return
        }
        // Log out-of-range raw bytes per C-B3.
        switch status.kind {
        case .overall(let reading):
            logBatteryOutOfRange(reading, side: "overall")
        case .split(let left, let right):
            logBatteryOutOfRange(left, side: "left")
            logBatteryOutOfRange(right, side: "right")
        }
        delegate?.bleClient(self, didUpdateBattery: status)
    }

    private func logBatteryOutOfRange(_ reading: BatteryStatus.BatteryReading, side: String) {
        if case .unavailable(let raw, let outOfRange) = reading, outOfRange {
            DiagnosticsLogger.battery.outOfRange(rawByte: raw, side: side)
        }
    }

    // MARK: - KBP 1.2 handler (per-link host status, spec 005)

    /// Re-read the AA4 Link-slot characteristic on demand (US2 / T030). AA4 has
    /// no NOTIFY, so every refresh is an explicit READ. No-op when the keyboard
    /// exposes no AA4 or the link is down. The response arrives asynchronously
    /// in `didUpdateValueFor` → `handleLinkSlotRead`.
    public func readLinkSlot() {
        guard let peripheral, let linkSlotCharacteristic else { return }
        peripheral.readValue(for: linkSlotCharacteristic)
    }

    /// Decode an AA4 READ (Link-slot). Because AA4 is READ-only, the value is
    /// always the slot for *this* BLE connection — no READ/NOTIFY frame
    /// disambiguation needed (contract CF-2). The parsed slot is cached with a
    /// `learnedAt` stamp (T033); a read-back that differs from the previously
    /// cached slot emits one `hostlink.read_back_slot` diagnostic (T034).
    private func handleLinkSlotRead(_ data: Data) {
        let parsed = LinkSlot.parse(from: data)
        let previousSlot = linkSlotCache.slot?.slot
        let changed = linkSlotCache.learn(parsed, at: Date())
        if changed, let parsed {
            DiagnosticsLogger.connection.hostLinkReadBackSlot(
                from: previousSlot ?? 0, to: parsed.slot
            )
        }
        recomputeHostStatus(connected: true)
    }

    /// Re-derive the five-state per-link host status from the current cached
    /// inputs and notify the delegate (spec 005 §6.1 `deriveLocalHostStatus`).
    /// Called on every relevant input change: AA2 notify, AA4 read, and
    /// connect/disconnect transitions.
    ///
    /// Emits `nil` (hide the per-link row) when the keyboard exposes no AA4 or
    /// the link is down — old firmware shows no new UI (CF-8). When AA4 is
    /// present but a slot cannot yet be resolved, the derived `.cannotDetermine`
    /// is emitted (honest, not hidden).
    private func recomputeHostStatus(connected: Bool) {
        guard connected, linkSlotCharacteristic != nil else {
            lastHostStatus = nil
            delegate?.bleClient(self, didUpdateHostStatus: nil)
            return
        }
        let status = deriveLocalHostStatus(
            hasAA4: true,
            connected: true,
            capability: cachedCapability,
            activeProfile: latestConnectivity?.profile,
            localSlot: linkSlotCache.slot,
            output: latestConnectivity?.output
        )
        // Emit degrade diagnostics only on transition into the degraded state
        // (exactly one per event, FR-013).
        if status != lastHostStatus {
            emitHostStatusDiagnostics(for: status)
            lastHostStatus = status
        }
        delegate?.bleClient(self, didUpdateHostStatus: status)
    }

    /// Emit exactly one structured diagnostic when the per-link status becomes
    /// `.cannotDetermine`, distinguishing "firmware returned slot 0"
    /// (`hostlink.unresolved`) from host-side insufficiency
    /// (`hostlink.cannot_determine`, with the missing input category).
    private func emitHostStatusDiagnostics(for status: LocalHostStatus) {
        guard status == .cannotDetermine else { return }
        if let slot = linkSlotCache.slot, slot.slot == 0 {
            DiagnosticsLogger.connection.hostLinkUnresolved()
            return
        }
        let missing: String
        if latestConnectivity == nil {
            missing = "connectivity_unknown"
        } else if linkSlotCache.slot == nil {
            missing = "link_slot_unread"
        } else if !(cachedCapability?.hasProfile ?? false) {
            missing = "no_profile_capability"
        } else if latestConnectivity?.profile.isOpen == true {
            missing = "profile_open"
        } else if latestConnectivity?.profile.index == 0 {
            missing = "active_index_zero"
        } else {
            missing = "unknown"
        }
        DiagnosticsLogger.connection.hostLinkCannotDetermine(missing: missing)
    }

    private func inconsistencyReasons(for m: CapabilityMatrix) -> [String] {
        var reasons: [String] = []
        if m.hasSplitLink && !m.isSplit {
            reasons.append("IV-C1 has_split_link without is_split")
        }
        if m.hasRightCharging && !m.isSplit {
            reasons.append("IV-C3 has_right_charging without is_split")
        }
        if m.hasRightCharging && !m.hasLeftCharging {
            reasons.append("IV-C3 has_right_charging without has_left_charging")
        }
        return reasons
    }

    private func sanitize(_ m: CapabilityMatrix) -> CapabilityMatrix {
        CapabilityMatrix(
            isSplit: m.isSplit,
            hasHostConnection: m.hasHostConnection,
            hasProfile: m.hasProfile,
            hasSplitLink: m.hasSplitLink && m.isSplit,
            hasOutputEndpoint: m.hasOutputEndpoint,
            hasLeftCharging: m.hasLeftCharging,
            hasRightCharging: m.hasRightCharging && m.isSplit && m.hasLeftCharging,
            reserved7: m.reserved7
        )
    }
}

extension BLEClient: CBCentralManagerDelegate {
    public func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            attemptConnect()
        case .poweredOff, .unauthorized, .unsupported, .resetting:
            tearDown()
            delegate?.bleClient(self, didChangeState: .unavailable)
        default:
            break
        }
    }

    public func centralManager(
        _ central: CBCentralManager,
        didConnect peripheral: CBPeripheral
    ) {
        // Discover ALL services so an unknown KeyBeacon-family service (an
        // unsupported MAJOR) is visible for classification, not just our own.
        peripheral.discoverServices(nil)
    }

    public func centralManager(
        _ central: CBCentralManager,
        didDisconnectPeripheral peripheral: CBPeripheral,
        error: Error?
    ) {
        guard self.peripheral === peripheral else { return }
        dropActiveConnection()
        scheduleReconnect()
    }

    public func centralManager(
        _ central: CBCentralManager,
        didFailToConnect peripheral: CBPeripheral,
        error: Error?
    ) {
        if probeTarget === peripheral {
            probeTarget = nil
            probeNext()
            return
        }
        guard self.peripheral === peripheral else { return }
        dropActiveConnection()
        scheduleReconnect()
    }
}

extension BLEClient: CBPeripheralDelegate {
    public func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverServices error: Error?
    ) {
        let discovered = (peripheral.services ?? []).map { $0.uuid }
        let classification = KBPCompatibility.classify(discoveredServices: discovered)

        if probeTarget === peripheral {
            switch classification {
            case .supported:
                confirmedCompatible.append(peripheral)  // keep connected
            case .unsupportedVersion:
                // KeyBeacon-family but a MAJOR we don't support: remember it so the
                // host can report "unsupported protocol version"; never parse it.
                if !detectedUnsupported.contains(where: { $0.identifier == peripheral.identifier }) {
                    detectedUnsupported.append(peripheral)
                }
                central.cancelPeripheralConnection(peripheral)
            case .notAKeyboard:
                central.cancelPeripheralConnection(peripheral)
            }
            probeTarget = nil
            probeNext()
            return
        }

        guard self.peripheral === peripheral else { return }
        guard classification == .supported,
              let service = peripheral.services?.first(
                  where: { $0.uuid == Self.serviceUUID }
              )
        else {
            central.cancelPeripheralConnection(peripheral)
            dropActiveConnection()
            scheduleReconnect()
            return
        }
        peripheral.discoverCharacteristics(
            [
                Self.characteristicUUID,
                Self.connectivityCharacteristicUUID,
                Self.batteryCharacteristicUUID,
                Self.linkSlotCharacteristicUUID,
                Self.keymapMetaCharacteristicUUID,
                Self.keymapDataCharacteristicUUID,
            ],
            for: service
        )
    }

    public func peripheral(
        _ peripheral: CBPeripheral,
        didDiscoverCharacteristicsFor service: CBService,
        error: Error?
    ) {
        guard self.peripheral === peripheral else { return }
        let chars = service.characteristics ?? []
        let statusChar = chars.first { $0.uuid == Self.characteristicUUID }
        let connChar = chars.first { $0.uuid == Self.connectivityCharacteristicUUID }
        let battChar = chars.first { $0.uuid == Self.batteryCharacteristicUUID }
        let linkChar = chars.first { $0.uuid == Self.linkSlotCharacteristicUUID }
        let keymapMetaChar = chars.first { $0.uuid == Self.keymapMetaCharacteristicUUID }
        let keymapDataChar = chars.first { $0.uuid == Self.keymapDataCharacteristicUUID }
        let keymapCursorChar = chars.first { $0.uuid == Self.keymapCursorCharacteristicUUID }

        // The 1.0 characteristic is REQUIRED; without it this is not a
        // conformant keyboard.
        guard let statusChar = statusChar else {
            // Discovery anomaly: service present but AA1 missing.
            if connChar != nil {
                DiagnosticsLogger.connection.discoveryAnomaly(
                    reason: "AA440AA2-… present but AA440AA1-… missing"
                )
            }
            return
        }
        characteristic = statusChar
        peripheral.readValue(for: statusChar)
        peripheral.setNotifyValue(true, for: statusChar)

        // 1.1 characteristics are OPTIONAL. Subscribe only if present.
        connectivityCharacteristic = connChar
        if let connChar = connChar {
            peripheral.readValue(for: connChar)
            peripheral.setNotifyValue(true, for: connChar)
        }
        batteryCharacteristic = battChar
        if let battChar = battChar {
            peripheral.readValue(for: battChar)
            peripheral.setNotifyValue(true, for: battChar)
        }

        // KBP 1.2 Link-slot (AA4) is OPTIONAL and READ-only (no NOTIFY / no CCC).
        // Read once now; the per-connection response drives the five-state host
        // status (spec 005). Absence → old firmware → host never fabricates
        // in-use/elsewhere (C-L2).
        linkSlotCharacteristic = linkChar
        if let linkChar = linkChar {
            peripheral.readValue(for: linkChar)
            // US2 (T031): low-frequency fallback re-read keeps the slot fresh
            // even if every event-driven trigger is missed.
            startLinkReadFallback()
            // US3 (T037): AA4 without AA2 is an anomalous wire — the per-link
            // status has no active-profile input to compare against, so it can
            // only ever be `.cannotDetermine`. Surface it once for diagnosis.
            if connChar == nil {
                DiagnosticsLogger.connection.discoveryAnomaly(
                    reason: "AA440AA4-… present but AA440AA2-… missing"
                )
            }
        }

        let keyboard = CompatibleKeyboard(
            identifier: peripheral.identifier,
            name: peripheral.name,
            state: .connected,
            isCompatible: true
        )
        activeKeyboard = keyboard
        if !confirmedCompatible.contains(where: { $0.identifier == peripheral.identifier }) {
            confirmedCompatible.append(peripheral)
        }
        delegate?.bleClient(self, didChangeState: .connected)
        delegate?.bleClient(self, didChangeActiveKeyboard: keyboard)

        keymapMetaCharacteristic = keymapMetaChar
        keymapDataCharacteristic = keymapDataChar
        keymapCursorCharacteristic = keymapCursorChar

        let minor: KBPMinor
        if keymapMetaChar != nil {
            minor = .onePointThree
        } else if connChar != nil {
            minor = .onePointOne(hasBattery: battChar != nil)
        } else if linkChar != nil {
            minor = .onePointTwo
        } else {
            minor = .onePointZero
        }
        delegate?.bleClient(self, didDetermineKBPMinor: minor)
        delegate?.bleClient(self, didUpdateKeymapAvailability: keymapMetaChar != nil)

        publishCandidates()

        // Emit an initial per-link host status now that we are connected; the
        // async AA2/AA4 reads will refine it as they arrive (spec 005).
        recomputeHostStatus(connected: true)
    }

    public func peripheral(
        _ peripheral: CBPeripheral,
        didUpdateValueFor characteristic: CBCharacteristic,
        error: Error?
    ) {
        guard error == nil, let data = characteristic.value else { return }
        switch characteristic.uuid {
        case Self.characteristicUUID:
            guard let status = KeyboardStatus.parse(data) else { return }
            delegate?.bleClient(self, didUpdate: status)
        case Self.connectivityCharacteristicUUID:
            handleConnectivityUpdate(data)
        case Self.batteryCharacteristicUUID:
            handleBatteryUpdate(data)
        case Self.linkSlotCharacteristicUUID:
            handleLinkSlotRead(data)
        default:
            break
        }
    }
}
