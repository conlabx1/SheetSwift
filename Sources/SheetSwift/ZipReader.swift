// Copyright (c) 2026 Sooho Jang
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.
//
// SPDX-License-Identifier: MPL-2.0

import Foundation
import zlib

internal struct ZipEntry: Sendable {
    let name: String
    let method: UInt16
    let compressedSize: Int
    let uncompressedSize: Int
    let localHeaderOffset: Int
    let dataOffset: Int
    let crc32: UInt32
}

internal final class ZipBudget: @unchecked Sendable {
    private let lock = NSLock()
    private var remainingValue: Int

    init(limits: SheetLimits) {
        remainingValue = limits.maxTotalUncompressedBytes
    }

    init(remaining: Int) {
        remainingValue = max(0, remaining)
    }

    var remaining: Int {
        lock.withLock { remainingValue }
    }

    func consume(_ bytes: Int) throws {
        try lock.withLock {
            guard bytes <= remainingValue else {
                throw SheetError.resourceLimitExceeded("Total uncompressed size exceeds limit")
            }
            remainingValue -= bytes
        }
    }
}

internal enum ZipReader {
    private static let eocdSignature: UInt32 = 0x0605_4b50
    private static let zip64LocatorSignature: UInt32 = 0x0706_4b50
    private static let zip64EOCDSignature: UInt32 = 0x0606_4b50
    private static let centralHeaderSignature: UInt32 = 0x0201_4b50
    private static let localHeaderSignature: UInt32 = 0x0403_4b50

    static func readEntries(in data: Data, limits: SheetLimits) throws -> [ZipEntry] {
        let eocd = try findEOCD(in: data)
        var rawEntryCount = UInt64(try readU16(data, eocd + 10))
        var rawCDSize = UInt64(try readU32(data, eocd + 12))
        var rawCDOffset = UInt64(try readU32(data, eocd + 16))
        var headerBound = eocd

        if eocd >= 20, try readU32(data, eocd - 20) == zip64LocatorSignature {
            let zip64Offset = try toInt(readU64(data, eocd - 12))
            guard try add(zip64Offset, 56) <= eocd - 20,
                try readU32(data, zip64Offset) == zip64EOCDSignature
            else {
                throw SheetError.invalidArchive("Invalid Zip64 end of central directory")
            }
            rawEntryCount = try readU64(data, zip64Offset + 32)
            rawCDSize = try readU64(data, zip64Offset + 40)
            rawCDOffset = try readU64(data, zip64Offset + 48)
            headerBound = zip64Offset
        }

        let entryCount = try toInt(rawEntryCount)
        let cdSize = try toInt(rawCDSize)
        let cdOffset = try toInt(rawCDOffset)
        guard entryCount <= limits.maxArchiveEntries else {
            throw SheetError.resourceLimitExceeded("Archive has \(entryCount) entries")
        }
        let cdEnd = try add(cdOffset, cdSize)
        guard cdEnd <= headerBound else {
            throw SheetError.invalidArchive("Central directory out of bounds")
        }

        var entries: [ZipEntry] = []
        var spans: [(start: Int, end: Int)] = []
        var names = Set<String>()
        var cursor = cdOffset
        for _ in 0..<entryCount {
            let parsed = try parseCentralHeader(in: data, at: cursor, cdOffset: cdOffset, cdEnd: cdEnd)
            guard names.insert(parsed.entry.name).inserted else {
                throw SheetError.duplicateEntry(parsed.entry.name)
            }
            entries.append(parsed.entry)
            spans.append((parsed.entry.localHeaderOffset, parsed.dataEnd))
            cursor = parsed.next
        }

        spans.sort { $0.start < $1.start }
        for index in spans.indices.dropFirst() where spans[index].start < spans[index - 1].end {
            throw SheetError.corruptArchive("Overlapping archive entries")
        }
        return entries
    }

    static func openStream(
        for entry: ZipEntry, in data: Data, limits: SheetLimits,
        maxUncompressedBytes: Int, budget: ZipBudget?
    ) throws -> ZipEntryStream {
        try ZipEntryStream(
            entry: entry, data: data, limits: limits,
            maxUncompressedBytes: maxUncompressedBytes, budget: budget)
    }

    static func extract(
        _ entry: ZipEntry, from data: Data, limits: SheetLimits,
        maxUncompressedBytes: Int, budget: ZipBudget?
    ) throws -> Data {
        let stream = try openStream(
            for: entry, in: data, limits: limits,
            maxUncompressedBytes: maxUncompressedBytes, budget: budget)
        var output = Data()
        while let chunk = try stream.readNextChunk() {
            output.append(chunk)
        }
        return output
    }

    private static func findEOCD(in data: Data) throws -> Int {
        guard data.count >= 22 else {
            throw SheetError.invalidArchive("File too small")
        }
        let lowest = max(0, data.count - 65_557)
        for position in stride(from: data.count - 22, through: lowest, by: -1) {
            guard try readU32(data, position) == eocdSignature else { continue }
            if Int(try readU16(data, position + 20)) == data.count - position - 22 {
                return position
            }
        }
        throw SheetError.invalidArchive("End of central directory not found")
    }

    private static func parseCentralHeader(
        in data: Data, at offset: Int, cdOffset: Int, cdEnd: Int
    ) throws -> (entry: ZipEntry, dataEnd: Int, next: Int) {
        guard try add(offset, 46) <= cdEnd, try readU32(data, offset) == centralHeaderSignature else {
            throw SheetError.invalidArchive("Invalid central directory header")
        }
        let flags = try readU16(data, offset + 8)
        guard flags & 0x0001 == 0 else {
            throw SheetError.invalidArchive("Encrypted entries are not supported")
        }
        let method = try readU16(data, offset + 10)
        let crc = try readU32(data, offset + 16)
        var compressed = UInt64(try readU32(data, offset + 20))
        var uncompressed = UInt64(try readU32(data, offset + 24))
        var localOffset = UInt64(try readU32(data, offset + 42))
        let nameLength = Int(try readU16(data, offset + 28))
        let extraLength = Int(try readU16(data, offset + 30))
        let commentLength = Int(try readU16(data, offset + 32))

        let nameStart = offset + 46
        let extraStart = nameStart + nameLength
        let next = extraStart + extraLength + commentLength
        guard next <= cdEnd else {
            throw SheetError.invalidArchive("Central directory header overruns directory")
        }

        let nameBytes = data.subdata(in: data.startIndex + nameStart..<data.startIndex + extraStart)
        guard let name = String(data: nameBytes, encoding: .utf8) else {
            throw SheetError.invalidArchive("Entry name is not valid UTF-8")
        }
        try validatePath(name)

        let sentinel: UInt64 = 0xFFFF_FFFF
        let needed = [uncompressed, compressed, localOffset].filter { $0 == sentinel }.count
        if needed > 0 {
            var values = try zip64Values(in: data, from: extraStart, to: extraStart + extraLength, count: needed)
            if uncompressed == sentinel { uncompressed = values.removeFirst() }
            if compressed == sentinel { compressed = values.removeFirst() }
            if localOffset == sentinel { localOffset = values.removeFirst() }
        }

        let compressedSize = try toInt(compressed)
        let uncompressedSize = try toInt(uncompressed)
        let localHeaderOffset = try toInt(localOffset)

        guard try add(localHeaderOffset, 30) <= cdOffset,
            try readU32(data, localHeaderOffset) == localHeaderSignature
        else {
            throw SheetError.invalidArchive("Invalid local file header for \(name)")
        }
        let localNameLength = Int(try readU16(data, localHeaderOffset + 26))
        let localExtraLength = Int(try readU16(data, localHeaderOffset + 28))
        let dataOffset = localHeaderOffset + 30 + localNameLength + localExtraLength
        let dataEnd = try add(dataOffset, compressedSize)
        guard dataEnd <= cdOffset else {
            throw SheetError.corruptArchive("Entry data overruns central directory: \(name)")
        }

        let entry = ZipEntry(
            name: name, method: method, compressedSize: compressedSize,
            uncompressedSize: uncompressedSize, localHeaderOffset: localHeaderOffset,
            dataOffset: dataOffset, crc32: crc)
        return (entry, dataEnd, next)
    }

    private static func zip64Values(in data: Data, from start: Int, to end: Int, count: Int) throws -> [UInt64] {
        var position = start
        while position + 4 <= end {
            let tag = try readU16(data, position)
            let fieldStart = position + 4
            let fieldEnd = fieldStart + Int(try readU16(data, position + 2))
            guard fieldEnd <= end else {
                throw SheetError.invalidArchive("Extra field overruns header")
            }
            if tag == 0x0001 {
                guard fieldStart + count * 8 <= fieldEnd else {
                    throw SheetError.invalidArchive("Zip64 extra field too short")
                }
                return try (0..<count).map { try readU64(data, fieldStart + $0 * 8) }
            }
            position = fieldEnd
        }
        throw SheetError.invalidArchive("Missing Zip64 extra field")
    }

    private static func validatePath(_ name: String) throws {
        guard !name.isEmpty, !name.contains("\0"), !name.contains("\\"), !name.hasPrefix("/") else {
            throw SheetError.unsafePath(name)
        }
        for component in name.split(separator: "/", omittingEmptySubsequences: false)
        where component == "." || component == ".." {
            throw SheetError.unsafePath(name)
        }
    }

    private static func readLE(_ data: Data, _ offset: Int, _ width: Int) throws -> UInt64 {
        guard offset >= 0, try add(offset, width) <= data.count else {
            throw SheetError.invalidArchive("Read past end of archive")
        }
        var value: UInt64 = 0
        for index in 0..<width {
            value |= UInt64(data[data.startIndex + offset + index]) << (8 * UInt64(index))
        }
        return value
    }

    private static func readU16(_ data: Data, _ offset: Int) throws -> UInt16 {
        UInt16(try readLE(data, offset, 2))
    }

    private static func readU32(_ data: Data, _ offset: Int) throws -> UInt32 {
        UInt32(try readLE(data, offset, 4))
    }

    private static func readU64(_ data: Data, _ offset: Int) throws -> UInt64 {
        try readLE(data, offset, 8)
    }

    static func add(_ lhs: Int, _ rhs: Int) throws -> Int {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        guard !overflow else {
            throw SheetError.corruptArchive("Archive offset overflow")
        }
        return sum
    }

    private static func toInt(_ value: UInt64) throws -> Int {
        guard let result = Int(exactly: value) else {
            throw SheetError.resourceLimitExceeded("Archive value \(value) is too large")
        }
        return result
    }
}

internal final class ZipEntryStream {
    private static let chunkSize = 64 * 1024

    private let data: Data
    private let entry: ZipEntry
    private let limits: SheetLimits
    private let maxUncompressedBytes: Int
    private let budget: ZipBudget?
    private var crc: uLong = 0
    private var actualUncompressed = 0
    private var compressedConsumed = 0
    private let stream: UnsafeMutablePointer<z_stream>
    private var streamOpen = false
    private var finished = false

    init(entry: ZipEntry, data: Data, limits: SheetLimits, maxUncompressedBytes: Int, budget: ZipBudget?) throws {
        self.data = data
        self.entry = entry
        self.limits = limits
        self.maxUncompressedBytes = maxUncompressedBytes
        self.budget = budget
        self.stream = UnsafeMutablePointer<z_stream>.allocate(capacity: 1)
        self.stream.initialize(to: z_stream())

        guard entry.uncompressedSize <= maxUncompressedBytes else {
            throw SheetError.resourceLimitExceeded("Entry \(entry.name) exceeds \(maxUncompressedBytes) bytes")
        }
        guard entry.dataOffset >= 0, entry.compressedSize >= 0,
            try ZipReader.add(entry.dataOffset, entry.compressedSize) <= data.count
        else {
            throw SheetError.corruptArchive("Entry data out of bounds: \(entry.name)")
        }

        switch entry.method {
        case 0:
            guard entry.compressedSize == entry.uncompressedSize else {
                throw SheetError.corruptArchive("Stored entry size mismatch: \(entry.name)")
            }
        case 8:
            let status = inflateInit2_(stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
            guard status == Z_OK else {
                throw SheetError.corruptArchive("inflateInit2 failed (\(status))")
            }
            streamOpen = true
        default:
            throw SheetError.unsupportedCompression(entry.method)
        }
    }

    deinit {
        close()
        stream.deinitialize(count: 1)
        stream.deallocate()
    }

    func close() {
        if streamOpen {
            inflateEnd(stream)
            streamOpen = false
        }
    }

    func readNextChunk() throws -> Data? {
        guard !finished else { return nil }
        do {
            return try entry.method == 0 ? readStoredChunk() : readDeflateChunk()
        } catch {
            close()
            finished = true
            throw error
        }
    }

    private func readStoredChunk() throws -> Data? {
        let count = min(entry.compressedSize - compressedConsumed, Self.chunkSize)
        guard count > 0 else {
            try finish()
            return nil
        }
        let start = data.startIndex + entry.dataOffset + compressedConsumed
        let chunk = data.subdata(in: start..<start + count)
        compressedConsumed += count
        try accept(chunk)
        return chunk
    }

    private func readDeflateChunk() throws -> Data? {
        var output = [UInt8](repeating: 0, count: Self.chunkSize)
        while true {
            let inputStart = entry.dataOffset + compressedConsumed
            let inputCount = min(entry.compressedSize - compressedConsumed, Self.chunkSize)
            var status = Z_OK
            var leftover = 0
            var produced = 0

            output.withUnsafeMutableBufferPointer { out in
                data.withUnsafeBytes { raw in
                    guard let base = raw.bindMemory(to: Bytef.self).baseAddress, let outBase = out.baseAddress else {
                        status = Z_STREAM_ERROR
                        return
                    }
                    stream.pointee.next_in = UnsafeMutablePointer(mutating: base + inputStart)
                    stream.pointee.avail_in = uInt(inputCount)
                    stream.pointee.next_out = outBase
                    stream.pointee.avail_out = uInt(Self.chunkSize)
                    status = inflate(stream, Z_NO_FLUSH)
                    leftover = Int(stream.pointee.avail_in)
                    produced = Self.chunkSize - Int(stream.pointee.avail_out)
                    stream.pointee.next_in = nil
                    stream.pointee.avail_in = 0
                    stream.pointee.next_out = nil
                    stream.pointee.avail_out = 0
                }
            }

            let consumed = inputCount - leftover
            compressedConsumed += consumed
            guard status == Z_OK || status == Z_STREAM_END || status == Z_BUF_ERROR else {
                throw SheetError.corruptArchive("Inflate failed (\(status)) for \(entry.name)")
            }
            let chunk = Data(output[0..<produced])
            if produced > 0 {
                try accept(chunk)
            }
            if status == Z_STREAM_END {
                guard leftover == 0 else {
                    throw SheetError.corruptArchive("Trailing data after deflate stream: \(entry.name)")
                }
                try finish()
                return produced > 0 ? chunk : nil
            }
            if produced > 0 {
                return chunk
            }
            guard consumed > 0 else {
                throw SheetError.corruptArchive("Truncated deflate stream: \(entry.name)")
            }
        }
    }

    private func accept(_ chunk: Data) throws {
        let (total, overflow) = actualUncompressed.addingReportingOverflow(chunk.count)
        guard !overflow, total <= entry.uncompressedSize else {
            throw SheetError.corruptArchive("Entry data exceeds declared size: \(entry.name)")
        }
        guard total <= maxUncompressedBytes else {
            throw SheetError.resourceLimitExceeded("Entry \(entry.name) exceeds \(maxUncompressedBytes) bytes")
        }
        try budget?.consume(chunk.count)
        actualUncompressed = total
        if total >= limits.compressionRatioFloorBytes,
            Double(total) > Double(max(compressedConsumed, 1)) * limits.maxCompressionRatio
        {
            throw SheetError.resourceLimitExceeded("Compression ratio too high: \(entry.name)")
        }
        crc = chunk.withUnsafeBytes { raw in
            crc32_z(crc, raw.bindMemory(to: Bytef.self).baseAddress, numericCast(chunk.count))
        }
    }

    private func finish() throws {
        guard actualUncompressed == entry.uncompressedSize, compressedConsumed == entry.compressedSize else {
            throw SheetError.corruptArchive("Entry size mismatch: \(entry.name)")
        }
        guard UInt32(truncatingIfNeeded: crc) == entry.crc32 else {
            throw SheetError.corruptArchive("CRC mismatch: \(entry.name)")
        }
        close()
        finished = true
    }
}
