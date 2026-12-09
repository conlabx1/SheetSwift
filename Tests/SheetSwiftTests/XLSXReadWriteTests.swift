// Copyright (c) 2026 Sooho Jang
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.
//
// SPDX-License-Identifier: MPL-2.0

import XCTest
@testable import SheetSwift

final class XLSXReadWriteTests: XCTestCase {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("sheetswift-xlsx-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    private func utcDate(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0, _ second: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second))!
    }

    func testSharedStringsAndInlineStringsModes() throws {
        let repeated = "Shared Repeated String"
        let spaced = "  padded text  "
        let sheet = XLSXSheet(
            name: "Catalog",
            headers: ["Item", "Note"],
            rows: Array(repeating: [.string(repeated), .string(spaced)], count: 8)
        )

        let sharedData = try XLSXWriter.build([sheet], options: XLSXWriteOptions(stringStorage: .sharedStrings))
        let sharedEntries = try ZipReader.readEntries(in: sharedData, limits: .default)
        let sstEntry = try XCTUnwrap(sharedEntries.first { $0.name == "xl/sharedStrings.xml" })
        let sstXML = String(decoding: try ZipReader.extract(sstEntry, from: sharedData, limits: .default, maxUncompressedBytes: 1_000_000, budget: nil), as: UTF8.self)
        XCTAssertEqual(sstXML.components(separatedBy: repeated).count - 1, 1)

        let sharedWorkbook = try XLSXWorkbook(data: sharedData)
        XCTAssertEqual(sharedWorkbook.sheetNames, ["Catalog"])
        let sharedRows = try sharedWorkbook.rows(in: "Catalog")
        XCTAssertEqual(sharedRows.count, 9)
        XCTAssertEqual(sharedRows[0], [.string("Item"), .string("Note")])
        XCTAssertEqual(sharedRows[8], [.string(repeated), .string(spaced)])

        let inlineData = try XLSXWriter.build([sheet], options: XLSXWriteOptions(stringStorage: .inlineStrings))
        let inlineEntries = try ZipReader.readEntries(in: inlineData, limits: .default)
        XCTAssertFalse(inlineEntries.contains { $0.name == "xl/sharedStrings.xml" })
        let inlineWorkbook = try XLSXWorkbook(data: inlineData)
        XCTAssertEqual(try inlineWorkbook.rows(in: "Catalog"), sharedRows)
    }

    func testDatesAndTimesRoundTrip1900And1904() throws {
        let d1 = utcDate(1900, 1, 1)
        let d2 = utcDate(1900, 2, 28)
        let d3 = utcDate(1900, 3, 1)
        let d4 = utcDate(2026, 12, 9, 14, 30, 45)
        let t1: TimeInterval = 9 * 3600 + 15 * 60 + 30

        let sheet = XLSXSheet(
            name: "Dates",
            headers: ["D1", "D2", "D3", "Now", "Time", "Custom"],
            rows: [[.date(d1), .date(d2), .date(d3), .date(d4), .time(t1), .date(d4)]],
            cellStyles: [CellCoordinate(column: 6, row: 2): CellStyle(numberFormat: "yyyy-mm-dd")]
        )

        let data1900 = try XLSXWriter.build([sheet], options: XLSXWriteOptions(dateEpoch: .epoch1900))
        let wb1900 = try XLSXWorkbook(data: data1900)
        XCTAssertEqual(wb1900.dateEpoch, .epoch1900)
        let read1900 = try wb1900.rows(in: "Dates")
        XCTAssertEqual(read1900[1], [.date(d1), .date(d2), .date(d3), .date(d4), .time(t1), .date(d4)])

        let entries = try ZipReader.readEntries(in: data1900, limits: .default)
        let sheetEntry = try XCTUnwrap(entries.first { $0.name == "xl/worksheets/sheet1.xml" })
        let sheetXML = String(decoding: try ZipReader.extract(sheetEntry, from: data1900, limits: .default, maxUncompressedBytes: 1_000_000, budget: nil), as: UTF8.self)
        XCTAssertTrue(sheetXML.contains("t=\"n\""))

        let sheet1904 = XLSXSheet(
            name: "MacDates",
            headers: ["Now", "Time"],
            rows: [[.date(d4), .time(t1)]]
        )
        let data1904 = try XLSXWriter.build([sheet1904], options: XLSXWriteOptions(dateEpoch: .epoch1904))
        let wb1904 = try XLSXWorkbook(data: data1904)
        XCTAssertEqual(wb1904.dateEpoch, .epoch1904)
        let read1904 = try wb1904.rows(in: "MacDates")
        XCTAssertEqual(read1904[1], [.date(d4), .time(t1)])
    }

    func testCJKBuiltInDateStylesAndISODates() throws {
        let zip = ZipStreamWriter()
        let styles = """
            <?xml version="1.0" encoding="UTF-8"?>
            <styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
              <cellXfs count="2"><xf numFmtId="0"/><xf numFmtId="31"/></cellXfs>
            </styleSheet>
            """
        let workbook = """
            <?xml version="1.0" encoding="UTF-8"?>
            <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
              <sheets><sheet name="CJK" sheetId="1" r:id="rId1"/></sheets>
            </workbook>
            """
        let rels = """
            <?xml version="1.0" encoding="UTF-8"?>
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
              <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>
            </Relationships>
            """
        let sheet = """
            <?xml version="1.0" encoding="UTF-8"?>
            <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
              <sheetData>
                <row r="1">
                  <c r="A1" s="1" t="n"><v>46365</v></c>
                  <c r="B1" t="d"><v>2026-12-09T14:30:45</v></c>
                  <c r="C1" t="d"><v>2026-12-09T14:30:45.250Z</v></c>
                </row>
              </sheetData>
            </worksheet>
            """
        try zip.addEntry(named: "xl/styles.xml", data: Data(styles.utf8))
        try zip.addEntry(named: "xl/workbook.xml", data: Data(workbook.utf8))
        try zip.addEntry(named: "xl/_rels/workbook.xml.rels", data: Data(rels.utf8))
        try zip.addEntry(named: "xl/worksheets/sheet1.xml", data: Data(sheet.utf8))
        let archive = try XCTUnwrap(try zip.finish())

        let wb = try XLSXWorkbook(data: archive)
        let rows = try wb.rows(in: "CJK")
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0][0], CellValue.fromExcelSerial(46365, epoch: .epoch1900))
        XCTAssertEqual(rows[0][1], .date(utcDate(2026, 12, 9, 14, 30, 45)))
        if case .date(let fractional) = rows[0][2] {
            XCTAssertEqual(fractional.timeIntervalSince1970, utcDate(2026, 12, 9, 14, 30, 45).timeIntervalSince1970 + 0.25, accuracy: 0.01)
        } else {
            XCTFail("Expected date for fractional ISO timestamp, got \(rows[0][2])")
        }
    }

    func testStylesValidationSharedFormulasAndSparseRows() throws {
        let style = CellStyle(
            bold: true, italic: true, underline: true,
            fontColor: "#FFFFFF", fillColor: "1F4E79",
            horizontalAlignment: .center, verticalAlignment: .center
        )
        let sheet = XLSXSheet(
            name: "Layout",
            headers: ["Name", "Site"],
            rows: [[.string("Alpha"), .string("https://example.com")], [.empty, .double(12.5)]],
            headerStyle: style,
            columnWidths: [20, 32],
            freezeTopRow: true,
            autoFilter: true,
            hyperlinks: ["B2": URL(string: "https://example.com")!],
            merges: ["A3:B3"],
            listValidation: ListValidation(range: "A2:A10", formula: "\"Yes,No\"", promptTitle: "Pick", prompt: "Choose one")
        )
        let data = try XLSXWriter.build([sheet])
        let wb = try XLSXWorkbook(data: data)
        let dim = try wb.dimension(of: "Layout")
        XCTAssertEqual(dim?.columns, 2)
        XCTAssertEqual(dim?.rows, 3)

        let entries = try ZipReader.readEntries(in: data, limits: .default)
        let relsEntry = try XCTUnwrap(entries.first { $0.name == "xl/worksheets/_rels/sheet1.xml.rels" })
        let relsXML = String(decoding: try ZipReader.extract(relsEntry, from: data, limits: .default, maxUncompressedBytes: 1_000_000, budget: nil), as: UTF8.self)
        XCTAssertTrue(relsXML.contains("https://example.com"))

        let badLink = XLSXSheet(
            name: "Bad", headers: ["A"], rows: [[.string("x")]],
            hyperlinks: ["A2": URL(string: "javascript:alert(1)")!]
        )
        XCTAssertThrowsError(try XLSXWriter.build([badLink]))

        let badName = XLSXSheet(name: "Bad/Sheet", headers: ["A"], rows: [])
        XCTAssertThrowsError(try XLSXWriter.build([badName]))

        let zip = ZipStreamWriter()
        let sharedFormulaWorkbook = """
            <?xml version="1.0" encoding="UTF-8"?>
            <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
              <sheets><sheet name="Formulas" sheetId="1" r:id="rId1"/></sheets>
            </workbook>
            """
        let sharedRels = """
            <?xml version="1.0" encoding="UTF-8"?>
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
              <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>
            </Relationships>
            """
        let sharedSheet = """
            <?xml version="1.0" encoding="UTF-8"?>
            <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
              <sheetData>
                <row r="1"><c r="A1" t="n"><v>10</v></c><c r="B1" t="n"><f t="shared" ref="B1:B3" si="0">A1*2</f><v>20</v></c></row>
                <row r="3"><c r="A3" t="n"><v>30</v></c><c r="B3" t="n"><f t="shared" si="0"/><v>60</v></c></row>
              </sheetData>
            </worksheet>
            """
        try zip.addEntry(named: "xl/workbook.xml", data: Data(sharedFormulaWorkbook.utf8))
        try zip.addEntry(named: "xl/_rels/workbook.xml.rels", data: Data(sharedRels.utf8))
        try zip.addEntry(named: "xl/worksheets/sheet1.xml", data: Data(sharedSheet.utf8))
        let formulaArchive = try XCTUnwrap(try zip.finish())
        let formulaWB = try XLSXWorkbook(data: formulaArchive)

        let dataOnlyRows = try formulaWB.rows(in: "Formulas", options: XLSXReadOptions(dataOnly: true))
        XCTAssertEqual(dataOnlyRows, [[.int(10), .int(20)], [], [.int(30), .int(60)]])

        let formulaRows = try formulaWB.rows(in: "Formulas", options: XLSXReadOptions(dataOnly: false))
        XCTAssertEqual(formulaRows, [[.int(10), .string("=A1*2")], [], [.int(30), .string("=A3*2")]])
    }

    func testStreamingWriteAndRead20000Rows() throws {
        let dir = try makeTempDir()
        let nestedURL = dir.appendingPathComponent("nested/sub/streamed.xlsx")
        let stamp = utcDate(2026, 12, 9, 8, 0, 0)

        let writer = try XLSXStreamWriter(to: nestedURL)
        try writer.beginSheet(
            name: "Stream",
            headers: ["ID", "Label", "OK", "Date"],
            headerStyle: CellStyle(bold: true),
            columnWidths: [10, 24, 8, 22],
            freezeTopRow: true,
            autoFilter: true
        )
        let rowCount = 20_000
        for index in 1...rowCount {
            try writer.writeRow([
                .int(index),
                .string("Item \(index)"),
                .bool(index.isMultiple(of: 2)),
                .date(stamp),
            ], styles: [1: CellStyle(italic: true)])
        }
        try writer.finish()

        let workbook = try XLSXWorkbook(url: nestedURL)
        var readCount = 0
        var lastRow: [CellValue] = []
        try workbook.forEachRow(in: "Stream") { row in
            readCount += 1
            lastRow = row
            return true
        }
        XCTAssertEqual(readCount, rowCount + 1)
        XCTAssertEqual(lastRow, [.int(20_000), .string("Item 20000"), .bool(true), .date(stamp)])

        var earlyCount = 0
        try workbook.forEachRow(in: "Stream") { _ in
            earlyCount += 1
            return earlyCount < 50
        }
        XCTAssertEqual(earlyCount, 50)
    }
}
