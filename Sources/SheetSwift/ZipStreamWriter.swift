// Copyright (c) 2026 Sooho Jang
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.
//
// SPDX-License-Identifier: MPL-2.0

import Foundation
import zlib

internal final class ZipStreamWriter {
    private struct Entry {
        let name: [UInt8]
        let offset: Int
        let time: UInt16
        let date: UInt16
        var crc: uLong = 0
        var compressed = 0
        var uncompressed = 0
    }

    private static let chunkSize = 64 * 1024
    private static let utf8Flag: UInt16 = 0x0800

    private let limits: SheetLimits
    private var file: AtomicTempFile?
    private var buffer = Data()
    private var offset = 0
    private var entries: [Entry] = []
    private var current: Entry?
    private let zstream: UnsafeMutablePointer<z_stream>
    private var streamOpen = false
    private var closed = false

    init(limits: SheetLimits = .default) {
        self.limits = limits
        self.zstream = UnsafeMutablePointer<z_stream>.allocate(capacity: 1)
        self.zstream.initialize(to: z_stream())
    }

    init(to url: URL, limits: SheetLimits = .default) throws {
        self.limits = limits
        self.zstream = UnsafeMutablePointer<z_stream>.allocate(capacity: 1)
        self.zstream.initialize(to: z_stream())
        file = try AtomicTempFile(destination: url)
    }

    deinit {
        close()
        zstream.deinitialize(count: 1)
        zstream.deallocate()
    }

    func beginEntry(named name: String, modifiedAt date: Date = Date()) throws {
        try ensureOpen()
        guard current == nil else { throw SheetError.invalidArchive("Entry already open") }
        guard entries.count < min(limits.maxArchiveEntries, Int(UInt16.max)) else {
            throw SheetError.resourceLimitExceeded("Too many archive entries")
        }
        let nameBytes = Array(name.utf8)
        guard nameBytes.count <= UInt16.max else { throw SheetError.resourceLimitExceeded("Entry name too long") }
        try checkU32(offset, "Archive offset")

        let (time, date) = Self.dosDateTime(date)
        let entry = Entry(name: nameBytes, offset: offset, time: time, date: date)
        let status = deflateInit2_(
            zstream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, -MAX_WBITS, 8, Z_DEFAULT_STRATEGY,
            ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard status == Z_OK else { throw SheetError.corruptArchive("deflateInit2 failed (\(status))") }
        streamOpen = true
        current = entry
        try emit(localHeader(entry))
    }

    func write(_ data: Data) throws {
        try ensureOpen()
        guard var entry = current else { throw SheetError.invalidArchive("No open entry") }
        guard !data.isEmpty else { return }
        entry.uncompressed += data.count
        try checkU32(entry.uncompressed, "Entry size")
        entry.crc = data.withUnsafeBytes { raw in
            crc32_z(entry.crc, raw.bindMemory(to: Bytef.self).baseAddress, raw.count)
        }
        entry.compressed += try deflateChunk(data, flush: Z_NO_FLUSH)
        try checkU32(entry.compressed, "Compressed entry size")
        current = entry
    }

    func endEntry() throws {
        try ensureOpen()
        guard var entry = current else { throw SheetError.invalidArchive("No open entry") }
        entry.compressed += try deflateChunk(Data(), flush: Z_FINISH)
        try checkU32(entry.compressed, "Compressed entry size")
        deflateEnd(zstream)
        streamOpen = false
        try patchHeader(entry)
        entries.append(entry)
        current = nil
    }

    func addEntry(named name: String, data: Data, modifiedAt date: Date = Date()) throws {
        try beginEntry(named: name, modifiedAt: date)
        try write(data)
        try endEntry()
    }

    @discardableResult
    func finish() throws -> Data? {
        try ensureOpen()
        guard current == nil else { throw SheetError.invalidArchive("Entry still open") }
        let cdOffset = offset
        try checkU32(cdOffset, "Central directory offset")
        for entry in entries {
            try emit(centralHeader(entry))
        }
        let cdSize = offset - cdOffset
        try checkU32(cdSize, "Central directory size")

        var eocd = Data()
        eocd.appendLE(UInt32(0x0605_4b50))
        eocd.appendLE(UInt32(0))
        eocd.appendLE(UInt16(entries.count))
        eocd.appendLE(UInt16(entries.count))
        eocd.appendLE(UInt32(cdSize))
        eocd.appendLE(UInt32(cdOffset))
        eocd.appendLE(UInt16(0))
        try emit(eocd)

        closed = true
        if let file {
            self.file = nil
            try file.commit()
            return nil
        }
        defer { buffer = Data() }
        return buffer
    }

    func close() {
        if streamOpen {
            deflateEnd(zstream)
            streamOpen = false
        }
        file?.discard()
        file = nil
        current = nil
        closed = true
    }

    private func ensureOpen() throws {
        guard !closed else { throw SheetError.fileIOFailed("ZIP writer is closed") }
    }

    private func checkU32(_ value: Int, _ what: String) throws {
        guard value < UInt32.max else { throw SheetError.resourceLimitExceeded("\(what) exceeds Zip32 limit") }
    }

    private func emit(_ data: Data) throws {
        if let file {
            try file.write(data)
        } else {
            buffer.append(data)
        }
        offset += data.count
    }

    private func deflateChunk(_ data: Data, flush: Int32) throws -> Int {
        var output = [UInt8](repeating: 0, count: Self.chunkSize)
        var total = 0
        try data.withUnsafeBytes { raw in
            zstream.pointee.next_in = UnsafeMutablePointer(mutating: raw.bindMemory(to: Bytef.self).baseAddress)
            zstream.pointee.avail_in = uInt(raw.count)
            // zlib must not keep pointers into `data` or `output` past this scope.
            defer {
                zstream.pointee.next_in = nil
                zstream.pointee.avail_in = 0
            }
            var status = Z_OK
            var produced = 0
            repeat {
                output.withUnsafeMutableBufferPointer { out in
                    zstream.pointee.next_out = out.baseAddress
                    zstream.pointee.avail_out = uInt(out.count)
                    status = deflate(zstream, flush)
                    produced = out.count - Int(zstream.pointee.avail_out)
                    zstream.pointee.next_out = nil
                    zstream.pointee.avail_out = 0
                }
                guard status == Z_OK || status == Z_STREAM_END || status == Z_BUF_ERROR else {
                    throw SheetError.corruptArchive("deflate failed (\(status))")
                }
                if produced > 0 {
                    try emit(Data(output[0..<produced]))
                    total += produced
                }
            } while flush == Z_FINISH ? status != Z_STREAM_END : produced == Self.chunkSize
        }
        return total
    }

    private func patchHeader(_ entry: Entry) throws {
        var bytes = Data()
        bytes.appendLE(UInt32(truncatingIfNeeded: entry.crc))
        bytes.appendLE(UInt32(entry.compressed))
        bytes.appendLE(UInt32(entry.uncompressed))
        let at = entry.offset + 14
        if let file {
            try file.seek(toOffset: UInt64(at))
            try file.write(bytes)
            try file.seek(toOffset: UInt64(offset))
        } else {
            buffer.replaceSubrange(at..<at + bytes.count, with: bytes)
        }
    }

    private func localHeader(_ entry: Entry) -> Data {
        var data = Data()
        data.appendLE(UInt32(0x0403_4b50))
        data.appendLE(UInt16(20))
        appendCommon(entry, to: &data)
        data.appendLE(UInt16(0))
        data.append(contentsOf: entry.name)
        return data
    }

    private func centralHeader(_ entry: Entry) -> Data {
        var data = Data()
        data.appendLE(UInt32(0x0201_4b50))
        data.appendLE(UInt16(20))
        data.appendLE(UInt16(20))
        appendCommon(entry, to: &data)
        data.appendLE(UInt16(0))
        data.appendLE(UInt16(0))
        data.appendLE(UInt16(0))
        data.appendLE(UInt16(0))
        data.appendLE(UInt32(0))
        data.appendLE(UInt32(entry.offset))
        data.append(contentsOf: entry.name)
        return data
    }

    private func appendCommon(_ entry: Entry, to data: inout Data) {
        data.appendLE(Self.utf8Flag)
        data.appendLE(UInt16(8))
        data.appendLE(entry.time)
        data.appendLE(entry.date)
        data.appendLE(UInt32(truncatingIfNeeded: entry.crc))
        data.appendLE(UInt32(entry.compressed))
        data.appendLE(UInt32(entry.uncompressed))
        data.appendLE(UInt16(entry.name.count))
    }

    private static func dosDateTime(_ date: Date) -> (UInt16, UInt16) {
        let parts = Calendar(identifier: .gregorian).dateComponents(
            in: TimeZone.current, from: date)
        let year = min(max((parts.year ?? 1980) - 1980, 0), 127)
        let time = (parts.hour ?? 0) << 11 | (parts.minute ?? 0) << 5 | (parts.second ?? 0) / 2
        let day = year << 9 | (parts.month ?? 1) << 5 | (parts.day ?? 1)
        return (UInt16(time), UInt16(day))
    }
}

extension Data {
    fileprivate mutating func appendLE<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.littleEndian) { append(contentsOf: $0) }
    }
}
