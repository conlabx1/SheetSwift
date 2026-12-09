// Copyright (c) 2026 Sooho Jang
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.
//
// SPDX-License-Identifier: MPL-2.0

import XCTest
import Foundation
import zlib
@testable import SheetSwift

final class ZipSecurityTests: XCTestCase {

    struct RawZipBuilder {
        struct Entry {
            var name: [UInt8]
            var stored: Data
            var method: UInt16
            var flags: UInt16 = 0
            var crc: UInt32
            var uncompressedSize: UInt64
            var localHeaderOffset: UInt64?

            init(name: String, data: Data, deflate: Bool = false) {
                self.name = Array(name.utf8)
                self.stored = deflate ? RawZipBuilder.rawDeflate(data) : data
                self.method = deflate ? 8 : 0
                self.crc = RawZipBuilder.crc(data)
                self.uncompressedSize = UInt64(data.count)
            }
        }

        var entries: [Entry] = []
        var zip64 = false
        var zip64EntryCount: UInt64?

        static func put<T: FixedWidthInteger>(_ value: T, _ out: inout Data) {
            withUnsafeBytes(of: value.littleEndian) { out.append(contentsOf: $0) }
        }

        static func crc(_ data: Data) -> UInt32 {
            data.withUnsafeBytes { UInt32(crc32_z(0, $0.bindMemory(to: Bytef.self).baseAddress, $0.count)) }
        }

        static func rawDeflate(_ data: Data) -> Data {
            var s = z_stream()
            let initStatus = deflateInit2_(
                &s, Z_BEST_COMPRESSION, Z_DEFLATED, -MAX_WBITS, 8, Z_DEFAULT_STRATEGY,
                ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
            precondition(initStatus == Z_OK)
            defer { deflateEnd(&s) }
            let input = [UInt8](data)
            var output = [UInt8](repeating: 0, count: Int(deflateBound(&s, uLong(input.count))) + 64)
            let status: Int32 = input.withUnsafeBufferPointer { inBuf in
                output.withUnsafeMutableBufferPointer { outBuf in
                    s.next_in = UnsafeMutablePointer(mutating: inBuf.baseAddress)
                    s.avail_in = uInt(inBuf.count)
                    s.next_out = outBuf.baseAddress
                    s.avail_out = uInt(outBuf.count)
                    return deflate(&s, Z_FINISH)
                }
            }
            precondition(status == Z_STREAM_END)
            return Data(output.prefix(Int(s.total_out)))
        }

        func build() -> Data {
            var out = Data()
            var offsets: [UInt64] = []
            let version: UInt16 = zip64 ? 45 : 20
            for e in entries {
                offsets.append(UInt64(out.count))
                Self.put(UInt32(0x0403_4b50), &out)
                Self.put(version, &out)
                Self.put(e.flags, &out)
                Self.put(e.method, &out)
                Self.put(UInt16(0), &out)
                Self.put(UInt16(0x21), &out)
                Self.put(e.crc, &out)
                if zip64 {
                    Self.put(UInt32.max, &out)
                    Self.put(UInt32.max, &out)
                } else {
                    Self.put(UInt32(e.stored.count), &out)
                    Self.put(UInt32(truncatingIfNeeded: e.uncompressedSize), &out)
                }
                Self.put(UInt16(e.name.count), &out)
                Self.put(UInt16(zip64 ? 20 : 0), &out)
                out.append(contentsOf: e.name)
                if zip64 {
                    Self.put(UInt16(0x0001), &out)
                    Self.put(UInt16(16), &out)
                    Self.put(e.uncompressedSize, &out)
                    Self.put(UInt64(e.stored.count), &out)
                }
                out.append(e.stored)
            }

            let cdOffset = UInt64(out.count)
            for (i, e) in entries.enumerated() {
                let localOffset = e.localHeaderOffset ?? offsets[i]
                Self.put(UInt32(0x0201_4b50), &out)
                Self.put(version, &out)
                Self.put(version, &out)
                Self.put(e.flags, &out)
                Self.put(e.method, &out)
                Self.put(UInt16(0), &out)
                Self.put(UInt16(0x21), &out)
                Self.put(e.crc, &out)
                if zip64 {
                    Self.put(UInt32.max, &out)
                    Self.put(UInt32.max, &out)
                } else {
                    Self.put(UInt32(e.stored.count), &out)
                    Self.put(UInt32(truncatingIfNeeded: e.uncompressedSize), &out)
                }
                Self.put(UInt16(e.name.count), &out)
                Self.put(UInt16(zip64 ? 28 : 0), &out)
                Self.put(UInt16(0), &out)
                Self.put(UInt16(0), &out)
                Self.put(UInt16(0), &out)
                Self.put(UInt32(0), &out)
                Self.put(zip64 ? UInt32.max : UInt32(truncatingIfNeeded: localOffset), &out)
                out.append(contentsOf: e.name)
                if zip64 {
                    Self.put(UInt16(0x0001), &out)
                    Self.put(UInt16(24), &out)
                    Self.put(e.uncompressedSize, &out)
                    Self.put(UInt64(e.stored.count), &out)
                    Self.put(localOffset, &out)
                }
            }
            let cdSize = UInt64(out.count) - cdOffset

            if zip64 {
                let zip64EOCDOffset = UInt64(out.count)
                let count = zip64EntryCount ?? UInt64(entries.count)
                Self.put(UInt32(0x0606_4b50), &out)
                Self.put(UInt64(44), &out)
                Self.put(UInt16(45), &out)
                Self.put(UInt16(45), &out)
                Self.put(UInt32(0), &out)
                Self.put(UInt32(0), &out)
                Self.put(count, &out)
                Self.put(count, &out)
                Self.put(cdSize, &out)
                Self.put(cdOffset, &out)

                Self.put(UInt32(0x0706_4b50), &out)
                Self.put(UInt32(0), &out)
                Self.put(zip64EOCDOffset, &out)
                Self.put(UInt32(1), &out)
            }

            Self.put(UInt32(0x0605_4b50), &out)
            Self.put(UInt16(0), &out)
            Self.put(UInt16(0), &out)
            Self.put(zip64 ? UInt16.max : UInt16(entries.count), &out)
            Self.put(zip64 ? UInt16.max : UInt16(entries.count), &out)
            Self.put(zip64 ? UInt32.max : UInt32(cdSize), &out)
            Self.put(zip64 ? UInt32.max : UInt32(cdOffset), &out)
            Self.put(UInt16(0), &out)
            return out
        }
    }

    static func kind(_ error: SheetError) -> String {
        switch error {
        case .invalidArchive: return "invalidArchive"
        case .unsupportedCompression: return "unsupportedCompression"
        case .corruptArchive: return "corruptArchive"
        case .unsafePath: return "unsafePath"
        case .duplicateEntry: return "duplicateEntry"
        case .resourceLimitExceeded: return "resourceLimitExceeded"
        case .invalidXML: return "invalidXML"
        case .sheetNotFound: return "sheetNotFound"
        case .fileIOFailed: return "fileIOFailed"
        default: return "other"
        }
    }

    func assertSheetError(
        _ expected: String, _ label: String,
        file: StaticString = #filePath, line: UInt = #line,
        _ body: () throws -> Void
    ) {
        do {
            try body()
            XCTFail("\(label): expected SheetError.\(expected), but no error was thrown", file: file, line: line)
        } catch let error as SheetError {
            XCTAssertEqual(Self.kind(error), expected, "\(label): got \(error)", file: file, line: line)
        } catch {
            XCTFail("\(label): unexpected non-SheetError \(error)", file: file, line: line)
        }
    }

    @discardableResult
    func readAll(_ data: Data, limits: SheetLimits = .default) throws -> [Data] {
        let budget = ZipBudget(limits: limits)
        return try ZipReader.readEntries(in: data, limits: limits).map {
            try ZipReader.extract($0, from: data, limits: limits, maxUncompressedBytes: 16 << 20, budget: budget)
        }
    }

    func zip(_ entries: [RawZipBuilder.Entry], zip64: Bool = false) -> Data {
        var builder = RawZipBuilder()
        builder.entries = entries
        builder.zip64 = zip64
        return builder.build()
    }

    static let mainNS = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
    static let relNS = "http://schemas.openxmlformats.org/package/2006/relationships"
    static let docRelNS = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"

    static func sheetXML(text: String) -> String {
        #"<worksheet xmlns="\#(mainNS)"><sheetData><row r="1"><c r="A1" t="inlineStr"><is><t>\#(text)</t></is></c></row></sheetData></worksheet>"#
    }

    func xlsxEntries(sheetXML: String, sheetTarget: String = "worksheets/sheet1.xml") -> [RawZipBuilder.Entry] {
        let contentTypes = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/></Types>"#
        let rootRels = #"<Relationships xmlns="\#(Self.relNS)"><Relationship Id="rId1" Type="\#(Self.docRelNS)/officeDocument" Target="xl/workbook.xml"/></Relationships>"#
        let workbook = #"<workbook xmlns="\#(Self.mainNS)" xmlns:r="\#(Self.docRelNS)"><sheets><sheet name="Sheet1" sheetId="1" r:id="rId1"/></sheets></workbook>"#
        let workbookRels = #"<Relationships xmlns="\#(Self.relNS)"><Relationship Id="rId1" Type="\#(Self.docRelNS)/worksheet" Target="\#(sheetTarget)"/></Relationships>"#
        return [
            .init(name: "[Content_Types].xml", data: Data(contentTypes.utf8)),
            .init(name: "_rels/.rels", data: Data(rootRels.utf8)),
            .init(name: "xl/workbook.xml", data: Data(workbook.utf8)),
            .init(name: "xl/_rels/workbook.xml.rels", data: Data(workbookRels.utf8)),
            .init(name: "xl/worksheets/sheet1.xml", data: Data(sheetXML.utf8), deflate: true),
        ]
    }

    func firstCellString(_ data: Data, limits: SheetLimits = .default) throws -> String? {
        let workbook = try XLSXWorkbook(data: data, limits: limits)
        let rows = Array(try workbook.rows(in: "Sheet1"))
        guard let row = rows.first, let cell = Array(row).first, case .string(let s) = cell else { return nil }
        return s
    }

    func testHeaderSizeLieRejectedMidStream() {
        var entry = RawZipBuilder.Entry(name: "xl/worksheets/sheet1.xml", data: Data(count: 2 << 20), deflate: true)
        entry.uncompressedSize = 10
        let data = zip([entry])
        let limits = SheetLimits.default

        assertSheetError("corruptArchive", "extract with lied size") {
            let result = try readAll(data, limits: limits)
            XCTAssertLessThanOrEqual(result.first?.count ?? 0, 10)
        }
        assertSheetError("corruptArchive", "stream with lied size") {
            let parsed = try ZipReader.readEntries(in: data, limits: limits)[0]
            let stream = try ZipReader.openStream(
                for: parsed, in: data, limits: limits, maxUncompressedBytes: 16 << 20, budget: nil)
            var total = 0
            while let chunk = try stream.readNextChunk() {
                total += chunk.count
            }
            XCTAssertLessThanOrEqual(total, 10)
        }
    }

    func testCompressionRatioBombAndFloorBypassPrevention() throws {
        let limits = SheetLimits(maxCompressionRatio: 100, compressionRatioFloorBytes: 1 << 20)

        let bomb = RawZipBuilder.Entry(name: "bomb.xml", data: Data(count: 2 << 20), deflate: true)
        XCTAssertLessThan(bomb.stored.count * 100, 2 << 20)
        assertSheetError("resourceLimitExceeded", "2 MB ratio bomb") {
            try readAll(zip([bomb]), limits: limits)
        }

        let small = Data(count: 200 * 1024)
        let smallEntry = RawZipBuilder.Entry(name: "small.xml", data: small, deflate: true)
        XCTAssertLessThan(smallEntry.stored.count * 100, small.count)
        let extracted = try readAll(zip([smallEntry]), limits: limits)
        XCTAssertEqual(extracted, [small])
    }

    func testArchiveEntryCountAndTotalBudgetLimits() throws {
        let payload = Data((0..<1000).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) })
        let entries = (0..<3).map { RawZipBuilder.Entry(name: "part\($0).bin", data: payload) }
        let data = zip(entries)

        assertSheetError("resourceLimitExceeded", "entry count") {
            _ = try ZipReader.readEntries(in: data, limits: SheetLimits(maxArchiveEntries: 2))
        }

        let parsed = try ZipReader.readEntries(in: data, limits: .default)
        XCTAssertEqual(parsed.count, 3)
        let budget = ZipBudget(limits: SheetLimits(maxTotalUncompressedBytes: 2500))
        for i in 0..<2 {
            let out = try ZipReader.extract(
                parsed[i], from: data, limits: .default, maxUncompressedBytes: 16 << 20, budget: budget)
            XCTAssertEqual(out, payload)
        }
        assertSheetError("resourceLimitExceeded", "cumulative budget") {
            _ = try ZipReader.extract(
                parsed[2], from: data, limits: .default, maxUncompressedBytes: 16 << 20, budget: budget)
        }
    }

    func testOverlappingLocalEntriesAndDuplicatePaths() {
        let first = RawZipBuilder.Entry(name: "a.xml", data: Data(repeating: 0x41, count: 256))
        var second = RawZipBuilder.Entry(name: "b.xml", data: Data(repeating: 0x42, count: 256))
        second.localHeaderOffset = 0
        assertSheetError("corruptArchive", "overlapping local header") {
            try readAll(zip([first, second]))
        }

        let dup = [
            RawZipBuilder.Entry(name: "xl/workbook.xml", data: Data("<a/>".utf8)),
            RawZipBuilder.Entry(name: "xl/workbook.xml", data: Data("<b/>".utf8)),
        ]
        assertSheetError("duplicateEntry", "duplicate path") {
            try readAll(zip(dup))
        }
    }

    func testPathTraversalInZipAndWorkbookRelationships() {
        for name in ["../evil.xml", "/etc/passwd", "xl/../../evil.xml", "xl\\bad.xml", "a\u{0}b"] {
            let data = zip([RawZipBuilder.Entry(name: name, data: Data("x".utf8))])
            assertSheetError("unsafePath", "entry name \(name.debugDescription)") {
                try readAll(data)
            }
        }

        let data = zip(xlsxEntries(sheetXML: Self.sheetXML(text: "x"), sheetTarget: "../secret.xml"))
        assertSheetError("unsafePath", "worksheet relationship traversal") {
            let workbook = try XLSXWorkbook(data: data, limits: .default)
            _ = try workbook.rows(in: "Sheet1")
        }
    }

    func testXMLDTDEntityBlockingAndDepthLimit() throws {
        let dtdSheet = #"<!DOCTYPE foo [<!ENTITY lol "bomb">]>"# + Self.sheetXML(text: "&lol;")
        assertSheetError("invalidXML", "DTD") {
            _ = try firstCellString(zip(xlsxEntries(sheetXML: dtdSheet)))
        }
        assertSheetError("invalidXML", "undeclared custom entity") {
            _ = try firstCellString(zip(xlsxEntries(sheetXML: Self.sheetXML(text: "&lol;"))))
        }

        let escaped = Self.sheetXML(text: "a &amp; b &lt;c&gt; &quot;q&quot; &apos;s&apos;")
        XCTAssertEqual(try firstCellString(zip(xlsxEntries(sheetXML: escaped))), #"a & b <c> "q" 's'"#)

        let shallowLimits = SheetLimits(maxXMLDepth: 8)
        XCTAssertEqual(try firstCellString(zip(xlsxEntries(sheetXML: Self.sheetXML(text: "ok"))), limits: shallowLimits), "ok")

        let nested = String(repeating: "<x>", count: 20) + String(repeating: "</x>", count: 20)
        let deepSheet = #"<worksheet xmlns="\#(Self.mainNS)">\#(nested)<sheetData/></worksheet>"#
        assertSheetError("resourceLimitExceeded", "XML depth 20 > 8") {
            _ = try firstCellString(zip(xlsxEntries(sheetXML: deepSheet)), limits: shallowLimits)
        }
    }

    func testZip64ReadAndLimitEnforcement() throws {
        let zip64Data = zip(xlsxEntries(sheetXML: Self.sheetXML(text: "zip64")), zip64: true)
        XCTAssertEqual(try firstCellString(zip64Data), "zip64")

        var builder = RawZipBuilder()
        builder.entries = [RawZipBuilder.Entry(name: "a.xml", data: Data("<a/>".utf8))]
        builder.zip64 = true
        builder.zip64EntryCount = 10_000
        let lying = builder.build()
        assertSheetError("resourceLimitExceeded", "Zip64 entry count 10_000") {
            _ = try ZipReader.readEntries(in: lying, limits: .strict)
        }
    }

    func testBadCRCTruncatedAndEncryptedRejected() throws {
        let payload = Data("<worksheet/>".utf8)
        let valid = zip([RawZipBuilder.Entry(name: "a.xml", data: payload)])
        XCTAssertEqual(try readAll(valid), [payload])

        var badCRC = RawZipBuilder.Entry(name: "a.xml", data: payload)
        badCRC.crc ^= 0xFFFF_FFFF
        assertSheetError("corruptArchive", "bad CRC") {
            try readAll(zip([badCRC]))
        }

        assertSheetError("invalidArchive", "truncated") {
            try readAll(Data(valid.prefix(valid.count - 30)))
        }

        var encrypted = RawZipBuilder.Entry(name: "a.xml", data: payload)
        encrypted.flags = 0x0001
        assertSheetError("invalidArchive", "encrypted flag") {
            try readAll(zip([encrypted]))
        }
    }

    func testValueSubtreeOmittedColumnAndFormulaBombsRejected() throws {
        let deepValue = String(repeating: "<a>", count: 16) + "x" + String(repeating: "</a>", count: 16)
        let valueSheet = #"<worksheet xmlns="\#(Self.mainNS)"><sheetData><row r="1"><c r="A1" t="inlineStr"><is><t>\#(deepValue)</t></is></c></row></sheetData></worksheet>"#
        assertSheetError("resourceLimitExceeded", "nested elements inside <t>") {
            _ = try firstCellString(zip(xlsxEntries(sheetXML: valueSheet)), limits: SheetLimits(maxXMLDepth: 8))
        }

        let wideCells = String(repeating: "<c><v>1</v></c>", count: 16_385)
        let wideSheet = #"<worksheet xmlns="\#(Self.mainNS)"><sheetData><row r="1">\#(wideCells)</row></sheetData></worksheet>"#
        assertSheetError("resourceLimitExceeded", "16385 omitted-r cells") {
            _ = try firstCellString(zip(xlsxEntries(sheetXML: wideSheet)))
        }

        let longFormula = "A1+" + String(repeating: "1+", count: 4_500) + "1"
        let formulaSheet = #"<worksheet xmlns="\#(Self.mainNS)"><sheetData><row r="1"><c r="A1" t="n"><f t="shared" si="0">\#(longFormula)</f><v>0</v></c></row></sheetData></worksheet>"#
        assertSheetError("resourceLimitExceeded", "oversized formula") {
            let wb = try XLSXWorkbook(data: zip(xlsxEntries(sheetXML: formulaSheet)))
            _ = try wb.rows(in: "Sheet1", options: XLSXReadOptions(dataOnly: false))
        }
    }

    func testTrailingSheetCRCVerifiedCumulativeBudgetAndXMLNonCharacters() throws {
        var entries = xlsxEntries(sheetXML: Self.sheetXML(text: "ok"))
        if let idx = entries.firstIndex(where: { $0.name == Array("xl/worksheets/sheet1.xml".utf8) }) {
            entries[idx].crc ^= 0x1234_5678
        }
        assertSheetError("corruptArchive", "sheet CRC mismatch after sheetData") {
            let wb = try XLSXWorkbook(data: zip(entries))
            _ = try wb.rows(in: "Sheet1")
        }

        let bigText = String(repeating: "Z", count: 2_000)
        let twoPartSheet = XLSXSheet(name: "S", headers: ["A"], rows: [[.string(bigText)]])
        let xlsx = try XLSXWriter.build([twoPartSheet])
        assertSheetError("resourceLimitExceeded", "cumulative metadata + sheet budget") {
            let tight = SheetLimits(maxEntryUncompressedBytes: 3_000, maxStreamedSheetBytes: 3_000, maxTotalUncompressedBytes: 3_500)
            let wb = try XLSXWorkbook(data: xlsx, limits: tight)
            _ = try wb.rows(in: "S")
        }

        let badScalars = "clean"
            + String(Unicode.Scalar(0xFFFE)!)
            + String(Unicode.Scalar(0xFFFF)!)
            + String(Unicode.Scalar(0xFDD0)!)
            + "tail"
        let cleanedData = try XLSXWriter.build([XLSXSheet(name: "Safe", headers: ["H"], rows: [[.string(badScalars)]])])
        let wb = try XLSXWorkbook(data: cleanedData)
        XCTAssertEqual(try wb.rows(in: "Safe")[1], [.string("cleantail")])
    }

    func testInitErrorPathsDoNotDoubleFree() throws {
        var unsupported = RawZipBuilder.Entry(name: "a.xml", data: Data("<a/>".utf8))
        unsupported.method = 9
        let unsupportedArchive = zip([unsupported])
        let oversized = zip([RawZipBuilder.Entry(name: "a.xml", data: Data(repeating: 0x41, count: 4096), deflate: true)])
        let impossibleURL = URL(fileURLWithPath: "/dev/null/impossible/test.xlsx")

        for _ in 0..<20 {
            assertSheetError("unsupportedCompression", "unsupported method 9 in init") {
                _ = try ZipReader.openStream(
                    for: ZipReader.readEntries(in: unsupportedArchive, limits: .default)[0],
                    in: unsupportedArchive, limits: .default, maxUncompressedBytes: 1024, budget: nil)
            }
            assertSheetError("resourceLimitExceeded", "oversized entry in init") {
                _ = try ZipReader.openStream(
                    for: ZipReader.readEntries(in: oversized, limits: .default)[0],
                    in: oversized, limits: .default, maxUncompressedBytes: 512, budget: nil)
            }
            assertSheetError("fileIOFailed", "unwritable destination in XLSXStreamWriter.init") {
                _ = try XLSXStreamWriter(to: impossibleURL)
            }
        }
    }

    func testLargeSheetTrailingCRCAndCumulativeFormulaBudget() throws {
        let manyRows = (1...2500).map { row in
            "<row r=\"\(row)\"><c r=\"A\(row)\" t=\"inlineStr\"><is><t>item-\(row)-payload-padding</t></is></c></row>"
        }.joined()
        let bigSheetXML = #"<worksheet xmlns="\#(Self.mainNS)"><sheetData>\#(manyRows)</sheetData></worksheet>"#
        XCTAssertGreaterThan(bigSheetXML.utf8.count, 100_000)
        var entries = xlsxEntries(sheetXML: bigSheetXML)
        if let idx = entries.firstIndex(where: { $0.name == Array("xl/worksheets/sheet1.xml".utf8) }) {
            entries[idx].crc ^= 0x5555_5555
        }
        assertSheetError("corruptArchive", "large sheet CRC verified at EOF after sheetData") {
            let wb = try XLSXWorkbook(data: zip(entries))
            _ = try wb.rows(in: "Sheet1")
        }

        let masterFormula = "A1+" + String(repeating: "1+", count: 2_000) + "1"
        var formulaRows = "<row r=\"1\"><c r=\"A1\" t=\"n\"><f t=\"shared\" ref=\"A1:A5000\" si=\"0\">\(masterFormula)</f><v>1</v></c></row>"
        for row in 2...5000 {
            formulaRows += "<row r=\"\(row)\"><c r=\"A\(row)\" t=\"n\"><f t=\"shared\" si=\"0\"/><v>1</v></c></row>"
        }
        let formulaSheetXML = #"<worksheet xmlns="\#(Self.mainNS)"><sheetData>\#(formulaRows)</sheetData></worksheet>"#
        let formulaArchive = zip(xlsxEntries(sheetXML: formulaSheetXML))
        assertSheetError("resourceLimitExceeded", "cumulative 16MiB formula budget") {
            let wb = try XLSXWorkbook(data: formulaArchive)
            _ = try wb.rows(in: "Sheet1", options: XLSXReadOptions(dataOnly: false))
        }

        let fifteenCells = String(repeating: "<c><v>1</v></c>", count: 15)
        let omittedRefSheet = #"<worksheet xmlns="\#(Self.mainNS)"><sheetData><row r="1">\#(fifteenCells)</row></sheetData></worksheet>"#
        assertSheetError("resourceLimitExceeded", "omitted-r remainingCells cap") {
            _ = try firstCellString(zip(xlsxEntries(sheetXML: omittedRefSheet)), limits: SheetLimits(maxCells: 10))
        }
    }
}
