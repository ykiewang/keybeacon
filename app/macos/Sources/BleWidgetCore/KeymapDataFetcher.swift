// Copyright (c) 2026 The TOTEM ZMK Contributors
// SPDX-License-Identifier: MIT

import Foundation
import CoreBluetooth

public final class KeymapDataFetcher {
    public static let keymapMetaUUID = CBUUID(string: "AA440AA5-F5ED-4C48-84A1-8062D20D3D55")
    public static let keymapDataUUID = CBUUID(string: "AA440AA6-F5ED-4C48-84A1-8062D20D3D55")
    public static let keymapCursorUUID = CBUUID(string: "AA440AA7-F5ED-4C48-84A1-8062D20D3D55")

    public typealias Completion = (Result<KeymapSnapshot, Error>) -> Void

    public enum FetchError: Error {
        case noPeripheral
        case noCharacteristic
        case readFailed(Error)
        case parseFailed
        /// A paged read finished with fewer bytes than `KeymapMeta` promised.
        case truncated(actual: Int, expected: Int)
    }

    private weak var peripheral: CBPeripheral?
    private var metaCharacteristic: CBCharacteristic?
    private var dataCharacteristic: CBCharacteristic?
    private var cursorCharacteristic: CBCharacteristic?

    private var activeHandler: AnyObject?

    public init(peripheral: CBPeripheral?,
                metaCharacteristic: CBCharacteristic?,
                dataCharacteristic: CBCharacteristic?,
                cursorCharacteristic: CBCharacteristic? = nil) {
        self.peripheral = peripheral
        self.metaCharacteristic = metaCharacteristic
        self.dataCharacteristic = dataCharacteristic
        self.cursorCharacteristic = cursorCharacteristic
    }

    /// `KeymapData` is too large for one ATT attribute value (the Bluetooth Core
    /// Spec caps a single value at 512 octets; TOTEM needs 1216). KBP 1.4 adds a
    /// WRITE-only page cursor at AA440AA7: write a byte offset, read AA6, repeat.
    /// Firmware without AA7 falls back to the single truncated read KBP 1.3 had.
    private var supportsPaging: Bool { cursorCharacteristic != nil }

    public func fetch(ignoreCache: Bool = false,
                      keyboardID: UUID,
                      settings: AppSettings,
                      completion: @escaping Completion) {
        guard let peripheral else {
            completion(.failure(FetchError.noPeripheral))
            return
        }
        guard let metaChar = metaCharacteristic else {
            completion(.failure(FetchError.noCharacteristic))
            return
        }

        readFull(peripheral: peripheral, characteristic: metaChar) { [weak self] result in
            guard let self else { return }
            switch result {
            case .failure(let err):
                completion(.failure(FetchError.readFailed(err)))
            case .success(let metaData):
                guard let meta = KeymapMeta.parse(metaData) else {
                    completion(.failure(FetchError.parseFailed))
                    return
                }
                if !ignoreCache,
                   let cached = settings.keymapSnapshot(for: keyboardID, crc32: meta.crc32) {
                    completion(.success(cached))
                    return
                }
                guard let dataChar = self.dataCharacteristic else {
                    completion(.failure(FetchError.noCharacteristic))
                    return
                }
                let expectedLength = Int(meta.keyCount) * 12
                    + Int(meta.layerCount) * Int(meta.keyCount) * 5

                let finish: (Result<Data, Error>) -> Void = { dataResult in
                    switch dataResult {
                    case .failure(let err):
                        completion(.failure(FetchError.readFailed(err)))
                    case .success(let rawData):
                        guard rawData.count >= expectedLength else {
                            completion(.failure(FetchError.truncated(
                                actual: rawData.count, expected: expectedLength)))
                            return
                        }
                        guard let snapshot = KeymapSnapshot.parse(meta: meta, data: rawData) else {
                            completion(.failure(FetchError.parseFailed))
                            return
                        }
                        settings.setKeymapSnapshot(snapshot, for: keyboardID, crc32: meta.crc32)
                        completion(.success(snapshot))
                    }
                }

                if let cursorChar = self.cursorCharacteristic {
                    self.readPaged(peripheral: peripheral,
                                   dataCharacteristic: dataChar,
                                   cursorCharacteristic: cursorChar,
                                   expectedLength: expectedLength,
                                   completion: finish)
                } else {
                    self.readFull(peripheral: peripheral,
                                  characteristic: dataChar,
                                  expectedLength: expectedLength,
                                  completion: finish)
                }
            }
        }
    }

    private func readFull(peripheral: CBPeripheral,
                          characteristic: CBCharacteristic,
                          expectedLength: Int? = nil,
                          completion: @escaping (Result<Data, Error>) -> Void) {
        let handler = ReadBlobHandler(peripheral: peripheral,
                                      characteristic: characteristic,
                                      expectedLength: expectedLength,
                                      completion: { [weak self] result in
            self?.activeHandler = nil
            completion(result)
        })
        activeHandler = handler
        handler.start()
    }

    private func readPaged(peripheral: CBPeripheral,
                           dataCharacteristic: CBCharacteristic,
                           cursorCharacteristic: CBCharacteristic,
                           expectedLength: Int,
                           completion: @escaping (Result<Data, Error>) -> Void) {
        let handler = PagedReadHandler(peripheral: peripheral,
                                       dataCharacteristic: dataCharacteristic,
                                       cursorCharacteristic: cursorCharacteristic,
                                       expectedLength: expectedLength,
                                       completion: { [weak self] result in
            self?.activeHandler = nil
            completion(result)
        })
        activeHandler = handler
        handler.start()
    }
}

final class ReadBlobHandler: NSObject, CBPeripheralDelegate {
    private let peripheral: CBPeripheral
    private let characteristic: CBCharacteristic
    private let expectedLength: Int?
    private let completion: (Result<Data, Error>) -> Void
    private var accumulated = Data()
    private var previousDelegate: CBPeripheralDelegate?

    init(peripheral: CBPeripheral,
         characteristic: CBCharacteristic,
         expectedLength: Int? = nil,
         completion: @escaping (Result<Data, Error>) -> Void) {
        self.peripheral = peripheral
        self.characteristic = characteristic
        self.expectedLength = expectedLength
        self.completion = completion
    }

    func start() {
        previousDelegate = peripheral.delegate
        peripheral.delegate = self
        peripheral.readValue(for: characteristic)
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didUpdateValueFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard characteristic.uuid == self.characteristic.uuid else { return }
        if let error {
            peripheral.delegate = previousDelegate
            completion(.failure(error))
            return
        }
        guard let chunk = characteristic.value else {
            peripheral.delegate = previousDelegate
            completion(.success(accumulated))
            return
        }
        if expectedLength == nil {
            peripheral.delegate = previousDelegate
            completion(.success(chunk))
            return
        }
        let previousChunk = accumulated
        accumulated.append(chunk)
        if let expected = expectedLength, accumulated.count >= expected {
            peripheral.delegate = previousDelegate
            completion(.success(accumulated))
        } else if chunk == previousChunk {
            peripheral.delegate = previousDelegate
            completion(.success(accumulated))
        } else {
            peripheral.readValue(for: characteristic)
        }
    }
}

/// Reads `KeymapData` in 512-byte pages driven by the KBP 1.4 cursor at AA440AA7.
///
/// Each page is one ATT write (offset) followed by one ATT read. CoreBluetooth
/// performs the Read Blob sequence the server needs to hand back a full 512-byte
/// value, so a page arrives whole even though the MTU is far smaller.
final class PagedReadHandler: NSObject, CBPeripheralDelegate {
    static let pageSize = 512

    private let peripheral: CBPeripheral
    private let dataCharacteristic: CBCharacteristic
    private let cursorCharacteristic: CBCharacteristic
    private let expectedLength: Int
    private let completion: (Result<Data, Error>) -> Void

    private var accumulated = Data()
    private var pageOffset = 0
    private var previousDelegate: CBPeripheralDelegate?
    private var finished = false

    init(peripheral: CBPeripheral,
         dataCharacteristic: CBCharacteristic,
         cursorCharacteristic: CBCharacteristic,
         expectedLength: Int,
         completion: @escaping (Result<Data, Error>) -> Void) {
        self.peripheral = peripheral
        self.dataCharacteristic = dataCharacteristic
        self.cursorCharacteristic = cursorCharacteristic
        self.expectedLength = expectedLength
        self.completion = completion
    }

    func start() {
        previousDelegate = peripheral.delegate
        peripheral.delegate = self
        writeCursor(offset: 0)
    }

    private func finish(_ result: Result<Data, Error>) {
        guard !finished else { return }
        finished = true
        peripheral.delegate = previousDelegate
        completion(result)
    }

    private func writeCursor(offset: Int) {
        guard offset <= Int(UInt16.max) else {
            finish(.failure(KeymapDataFetcher.FetchError.readFailed(
                PagingError.offsetOutOfRange(offset))))
            return
        }
        var le = UInt16(offset).littleEndian
        let payload = withUnsafeBytes(of: &le) { Data($0) }
        peripheral.writeValue(payload, for: cursorCharacteristic, type: .withResponse)
    }

    enum PagingError: Error {
        case offsetOutOfRange(Int)
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didWriteValueFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard characteristic.uuid == cursorCharacteristic.uuid else { return }
        if let error {
            finish(.failure(error))
            return
        }
        peripheral.readValue(for: dataCharacteristic)
    }

    func peripheral(_ peripheral: CBPeripheral,
                    didUpdateValueFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard characteristic.uuid == dataCharacteristic.uuid else { return }
        if let error {
            finish(.failure(error))
            return
        }

        let page = characteristic.value ?? Data()
        guard !page.isEmpty else {
            // Empty page: the firmware cursor sits at the end of the payload.
            finish(accumulated.count >= expectedLength
                   ? .success(accumulated)
                   : .failure(KeymapDataFetcher.FetchError.truncated(
                        actual: accumulated.count, expected: expectedLength)))
            return
        }

        let before = accumulated.count
        accumulated.append(page)

        if accumulated.count >= expectedLength {
            finish(.success(accumulated))
            return
        }
        // A short page is the last page. Without this the loop would rely on a
        // follow-up empty read, which not every stack delivers.
        if page.count < Self.pageSize {
            finish(accumulated.count >= expectedLength
                   ? .success(accumulated)
                   : .failure(KeymapDataFetcher.FetchError.truncated(
                        actual: accumulated.count, expected: expectedLength)))
            return
        }
        // Defensive: a full page that added nothing would loop forever.
        guard accumulated.count > before else {
            finish(.failure(KeymapDataFetcher.FetchError.truncated(
                actual: accumulated.count, expected: expectedLength)))
            return
        }

        pageOffset += Self.pageSize
        writeCursor(offset: pageOffset)
    }
}
