// Copyright (c) 2026 Sooho Jang
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.
//
// SPDX-License-Identifier: MPL-2.0

import Foundation
import XCTest

@testable import SheetSwift

private struct SplitMix64 {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }

    mutating func index(_ upperBound: Int) -> Int {
        Int(next() % UInt64(upperBound))
    }

    mutating func bytes(count: Int) -> Data {
        Data((0..<count).map { _ in UInt8(truncatingIfNeeded: next()) })
    }

    mutating func mutate(_ seed: Data) -> Data {
        var data = seed
        for _ in 0...index(4) {
            let position = index(data.count)
            data[position] ^= 1 << index(8)
        }
        return data
    }
}

final class FuzzRobustnessTests: XCTestCase {
    private let limits = SheetLimits(
        maxArchiveEntries: 16, maxEntryUncompressedBytes: 4096, maxStreamedSheetBytes: 4096,
        maxTotalUncompressedBytes: 32_768, maxXMLDepth: 12, maxSharedStrings: 8, maxCells: 32, maxCSVBytes: 128)
    private var iterations: Int {
        guard let value = ProcessInfo.processInfo.environment["SHEETSWIFT_FUZZ_ITERATIONS"],
            let count = Int(value), count > 0
        else { return 1000 }
        return count
    }

    private func checkParser(
        _ iteration: Int, mustReject: Bool, file: StaticString = #filePath, line: UInt = #line,
        _ parse: () throws -> Void
    ) {
        do {
            try parse()
            if mustReject { XCTFail("Accepted invalid input at iteration \(iteration)", file: file, line: line) }
        } catch {
            XCTAssertTrue(
                error is SheetError, "Unexpected error at iteration \(iteration): \(error)", file: file, line: line)
        }
    }

    private func readWorkbook(_ data: Data) throws {
        let workbook = try XLSXWorkbook(data: data, limits: limits)
        for sheet in workbook.sheetNames { _ = try workbook.rows(in: sheet) }
    }

    func testZIPMutations() throws {
        var random = SplitMix64(state: 0x5A49_5001)
        let sample = RawZipBuilder.Entry(name: "value", data: Data("sample".utf8), deflate: true)
        let seeds = [RawZipBuilder(entries: [sample]).build(), RawZipBuilder(entries: WorkbookFixture.parts()).build()]
        try readWorkbook(seeds[1])
        for i in 0..<iterations {
            let seed = seeds[(i / 8) % seeds.count]
            let entry = RawZipBuilder.Entry(name: "part\(i)", data: random.bytes(count: random.index(64)))
            let data: Data
            var mustReject = true
            switch i % 8 {
            case 0:
                data = random.bytes(count: random.index(128))
                mustReject = false
            case 1:
                data = random.mutate(seed)
                mustReject = false
            case 2:
                data = seed.prefix(random.index(seed.count))
            case 3:
                data = RawZipBuilder(entries: [entry, entry]).build()
            case 4:
                var overlapping = RawZipBuilder.Entry(name: "other", data: entry.stored)
                overlapping.localHeaderOffset = 0
                data = RawZipBuilder(entries: [entry, overlapping]).build()
            case 5:
                var oversized = entry
                oversized.localHeaderOffset = UInt64.max - random.next() % 1024
                data = RawZipBuilder(entries: [oversized], zip64: true).build()
            case 6:
                var compressed = RawZipBuilder.Entry(
                    name: "xl/workbook.xml", data: random.bytes(count: 32), deflate: true)
                compressed.stored[0] |= 0x06  // Reserved deflate block type.
                data = RawZipBuilder(entries: [compressed]).build()
            default:
                let path = "../part\(random.next())"
                data = RawZipBuilder(entries: [.init(name: path, data: entry.stored)]).build()
            }
            checkParser(i, mustReject: mustReject) {
                let budget = ZipBudget(limits: limits)
                for entry in try ZipReader.readEntries(in: data, limits: limits) {
                    _ = try ZipReader.extract(
                        entry, from: data, limits: limits, maxUncompressedBytes: limits.maxEntryUncompressedBytes,
                        budget: budget)
                }
            }
            checkParser(i, mustReject: mustReject) { try readWorkbook(data) }
        }
    }

    func testXMLAndWorkbookPartMutations() throws {
        var random = SplitMix64(state: 0x584D_4C02)
        let parts = WorkbookFixture.parts()
        let names = ["xl/workbook.xml", "xl/worksheets/sheet1.xml", "xl/sharedStrings.xml", "xl/styles.xml"]
        let indices = try names.map { name in try XCTUnwrap(parts.firstIndex { $0.name == Array(name.utf8) }) }
        let alphabet = Array("<>/=\"'!?&; \r\nrow123".utf8)
        for i in 0..<iterations {
            let part = indices[i % indices.count]
            let xml: Data
            let variant = (i / indices.count) % 5
            switch variant {
            case 0:
                let depth = limits.maxXMLDepth + 2 + random.index(12)
                xml = Data((String(repeating: "<r>", count: depth) + String(repeating: "</r>", count: depth)).utf8)
            case 1:
                xml = Data("<root><r id=\"\(random.next())\"></root>".utf8)
            case 2:
                xml = Data("<!DOCTYPE r [<!ENTITY text \"\(random.next())\">]><r>&text;</r>".utf8)
            case 3:
                xml = Data((0..<random.index(96)).map { _ in alphabet[random.index(alphabet.count)] })
            default:
                xml = random.mutate(parts[part].stored)
            }
            checkParser(i, mustReject: variant < 3) {
                _ = try XMLStreamReader(data: xml, maxDepth: limits.maxXMLDepth).next([])
            }
            var entries = parts
            entries[part] = RawZipBuilder.Entry(name: names[i % names.count], data: xml)
            let data = RawZipBuilder(entries: entries).build()
            checkParser(i, mustReject: variant < 3) { try readWorkbook(data) }
        }
    }

    func testCSVBytesAndLimits() {
        var random = SplitMix64(state: 0x4353_5603)
        let encodings: [CSVEncoding] = [.auto, .utf8, .cp949]
        let delimiters: [CSVDelimiter] = [.auto, .comma, .semicolon, .tab, .custom("|")]
        let alphabet = Array("ab\",;\t|\r\n".utf8)
        for i in 0..<iterations {
            let encoding = encodings[i % encodings.count]
            let delimiter = delimiters[(i / encodings.count) % delimiters.count]
            let variant = (i / (encodings.count * delimiters.count)) % 6
            let data: Data
            switch variant {
            case 0: data = random.bytes(count: random.index(160))
            case 1: data = Data((0..<random.index(128)).map { _ in alphabet[random.index(alphabet.count)] })
            case 2: data = Data("\"\(random.next())\r\n\"\"".utf8)
            case 3: data = Data("a\r\n".utf8) + (encoding == .utf8 ? Data([0xE2, 0x82]) : Data([0x81]))
            case 4: data = random.bytes(count: limits.maxCSVBytes + 1 + random.index(32))
            default: data = Data(String(repeating: "x\r\n", count: limits.maxCells + 1).utf8)
            }
            checkParser(i, mustReject: variant >= 2) {
                _ = try CSV.parse(
                    data, options: CSVReadOptions(encoding: encoding, delimiter: delimiter, limits: limits))
            }
        }
    }

    func testUTF8TableRoundTrips() throws {
        var random = SplitMix64(state: 0x5554_4604)
        let tokens = ["한", "é", "e\u{301}", "🙂", "a", "0", " ", ",", ";", "|", "\t", "\"", "\r", "\n", "=", "-"]
        let delimiters: [CSVDelimiter] = [.comma, .tab, .semicolon, .custom("|")]
        for i in 0..<iterations {
            let rows = (0..<random.index(8)).map { _ in
                (0...random.index(5)).map { _ in
                    (0..<random.index(8)).map { _ in tokens[random.index(tokens.count)] }.joined()
                }
            }
            let delimiter = delimiters[random.index(delimiters.count)]
            let options = CSVWriteOptions(
                encoding: random.index(2) == 0 ? .utf8 : .utf8WithBOM, delimiter: delimiter,
                lineEnding: random.index(2) == 0 ? .lf : .crlf)
            let data = try CSV.encode(rows, options: options)
            XCTAssertEqual(
                try CSV.parse(data, options: CSVReadOptions(encoding: .utf8, delimiter: delimiter)), rows,
                "Iteration \(i)")
        }
    }
}
