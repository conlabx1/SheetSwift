// Copyright (c) 2026 Sooho Jang
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.
//
// SPDX-License-Identifier: MPL-2.0

import Dispatch
import Foundation
import XCTest

@testable import SheetSwift

final class ExternalXLSXFixtureTests: XCTestCase {
    private static func utc(
        _ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0, _ second: Int = 0
    ) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar.date(
            from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second))!
    }

    private static let catalogRows: [[CellValue]] = [
        [.string("Item"), .string("수량"), .empty, .string("  padded  ")],
        [],
        [.string("  Bold italic 한글 text  "), .int(1000), .int(-42), .double(3.14159), .double(1234.5)],
        [],
        [],
        [
            .date(utc(1999, 12, 31)), .date(utc(2024, 3, 15)), .date(utc(2024, 3, 15, 13, 45, 30)),
            .time(8 * 3600 + 30 * 60 + 15), .bool(true), .double(-0.125),
        ],
    ]

    private static let cachedFormulaRows: [[CellValue]] = [
        [.string("Left"), .string("Right"), .string("Sum"), .string("Text")],
        [.int(40), .int(2), .int(42), .string("Hi!")],
        [],
        [.bool(false), .empty, .double(-7.5)],
    ]

    private static let formulaTextRows: [[CellValue]] = [
        [.string("Left"), .string("Right"), .string("Sum"), .string("Text")],
        [.int(40), .int(2), .string("=SUM(A2:B2)"), .string("=CONCAT(\"Hi\",\"!\")")],
        [],
        [.bool(false), .empty, .double(-7.5)],
    ]

    private func fixtureData(_ name: String) throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: name, withExtension: "xlsx", subdirectory: "Fixtures"))
        return try Data(contentsOf: url)
    }

    private func part(_ name: String, in data: Data) throws -> String? {
        let entries = try ZipReader.readEntries(in: data, limits: .default)
        guard let entry = entries.first(where: { $0.name == name }) else { return nil }
        let bytes = try ZipReader.extract(
            entry, from: data, limits: .default, maxUncompressedBytes: 1_000_000, budget: nil)
        return String(decoding: bytes, as: UTF8.self)
    }

    private func dimension(_ workbook: XLSXWorkbook, _ sheet: String) throws -> [Int]? {
        try workbook.dimension(of: sheet).map { [$0.columns, $0.rows] }
    }

    func testXlsxwriter1900SharedStringsArchive() throws {
        let data = try fixtureData("xlsxwriter_1900_shared")
        let rels = try XCTUnwrap(part("xl/_rels/workbook.xml.rels", in: data))
        XCTAssertTrue(rels.contains("Target=\"worksheets/sheet1.xml\""))
        XCTAssertTrue(rels.contains("Target=\"worksheets/sheet2.xml\""))
        let strings = try XCTUnwrap(part("xl/sharedStrings.xml", in: data))
        XCTAssertTrue(strings.contains("<r>"))
        XCTAssertTrue(strings.contains("xml:space=\"preserve\""))
        XCTAssertTrue(strings.contains("한글"))
        let workbookXML = try XCTUnwrap(part("xl/workbook.xml", in: data))
        XCTAssertFalse(workbookXML.contains("date1904=\"1\""))
        let styles = try XCTUnwrap(part("xl/styles.xml", in: data))
        XCTAssertTrue(styles.contains("numFmtId=\"14\""))
        XCTAssertTrue(styles.contains("formatCode=\"yyyy-mm-dd\""))
        XCTAssertTrue(styles.contains("formatCode=\"yyyy/mm/dd hh:mm:ss\""))
        XCTAssertTrue(styles.contains("formatCode=\"hh:mm:ss\""))
        let formulas = try XCTUnwrap(part("xl/worksheets/sheet2.xml", in: data))
        XCTAssertTrue(formulas.contains("<f>SUM(A2:B2)</f>"))
        XCTAssertTrue(formulas.contains("t=\"str\""))
    }

    func testXlsxwriter1900SharedStringsReading() throws {
        let workbook = try XLSXWorkbook(data: fixtureData("xlsxwriter_1900_shared"))
        XCTAssertEqual(workbook.sheetNames, ["Catalog", "Formulas"])
        XCTAssertEqual(workbook.dateEpoch, .epoch1900)
        XCTAssertEqual(try dimension(workbook, "Catalog"), [6, 6])
        XCTAssertEqual(try dimension(workbook, "Formulas"), [4, 4])
        XCTAssertEqual(try workbook.rows(in: "Catalog"), Self.catalogRows)
    }

    func testXlsxwriterFormulasCachedValuesAndFormulaText() throws {
        let workbook = try XLSXWorkbook(data: fixtureData("xlsxwriter_1900_shared"))
        let cached = try workbook.rows(in: "Formulas", options: XLSXReadOptions(dataOnly: true))
        XCTAssertEqual(cached, Self.cachedFormulaRows)
        let formulas = try workbook.rows(in: "Formulas", options: XLSXReadOptions(dataOnly: false))
        XCTAssertEqual(formulas, Self.formulaTextRows)
    }

    func testXlsxwriter1904InlineStrings() throws {
        let data = try fixtureData("xlsxwriter_1904_inline")
        XCTAssertNil(try part("xl/sharedStrings.xml", in: data))
        let sheetXML = try XCTUnwrap(part("xl/worksheets/sheet1.xml", in: data))
        XCTAssertTrue(sheetXML.contains("t=\"inlineStr\""))
        XCTAssertTrue(try XCTUnwrap(part("xl/workbook.xml", in: data)).contains("date1904=\"1\""))
        let rels = try XCTUnwrap(part("xl/_rels/workbook.xml.rels", in: data))
        XCTAssertTrue(rels.contains("Target=\"worksheets/sheet1.xml\""))

        let workbook = try XLSXWorkbook(data: data)
        XCTAssertEqual(workbook.sheetNames, ["Inline"])
        XCTAssertEqual(workbook.dateEpoch, .epoch1904)
        XCTAssertEqual(try dimension(workbook, "Inline"), [4, 5])
        let expected: [[CellValue]] = [
            [.string("Label"), .empty, .string("Value")],
            [],
            [.string("  spaced 한글  "), .empty, .date(Self.utc(2024, 3, 15))],
            [],
            [.string("stamp"), .date(Self.utc(2000, 1, 1, 6)), .int(123), .double(4.5)],
        ]
        XCTAssertEqual(try workbook.rows(in: "Inline"), expected)
    }

    func testOpenpyxl1900LeadingSlashTargetsAndInlineRichText() throws {
        let data = try fixtureData("openpyxl_1900_leading_slash")
        let rels = try XCTUnwrap(part("xl/_rels/workbook.xml.rels", in: data))
        XCTAssertTrue(rels.contains("Target=\"/xl/worksheets/sheet1.xml\""))
        XCTAssertTrue(rels.contains("Target=\"/xl/worksheets/sheet2.xml\""))
        let sheetXML = try XCTUnwrap(part("xl/worksheets/sheet1.xml", in: data))
        XCTAssertTrue(sheetXML.contains("t=\"inlineStr\""))
        XCTAssertTrue(sheetXML.contains("<r>"))
        let styles = try XCTUnwrap(part("xl/styles.xml", in: data))
        XCTAssertTrue(styles.contains("formatCode=\"yyyy-mm-dd hh:mm:ss\""))
        XCTAssertTrue(styles.contains("USD "))

        let workbook = try XLSXWorkbook(data: data)
        XCTAssertEqual(workbook.sheetNames, ["Overview", "Sparse"])
        XCTAssertEqual(workbook.dateEpoch, .epoch1900)
        XCTAssertEqual(try dimension(workbook, "Overview"), [4, 3])
        XCTAssertEqual(try dimension(workbook, "Sparse"), [4, 5])
        let overview: [[CellValue]] = [
            [.string("Title"), .string("  Bold plain 한글  ")],
            [],
            [.date(Self.utc(2024, 3, 15, 13, 45, 30)), .double(1234.5), .int(-42), .bool(true)],
        ]
        XCTAssertEqual(try workbook.rows(in: "Overview"), overview)
        let sparse: [[CellValue]] = [
            [],
            [.empty, .string("x"), .empty, .int(7)],
            [],
            [],
            [.double(2.5), .empty, .bool(false)],
        ]
        XCTAssertEqual(try workbook.rows(in: "Sparse"), sparse)
    }

    func testOpenpyxl1904WriteOnly() throws {
        let data = try fixtureData("openpyxl_1904_write_only")
        XCTAssertTrue(try XCTUnwrap(part("xl/workbook.xml", in: data)).contains("date1904=\"1\""))
        let rels = try XCTUnwrap(part("xl/_rels/workbook.xml.rels", in: data))
        XCTAssertTrue(rels.contains("Target=\"/xl/worksheets/sheet1.xml\""))
        let sheetXML = try XCTUnwrap(part("xl/worksheets/sheet1.xml", in: data))
        XCTAssertTrue(sheetXML.contains("<row r=\"2\"></row>") || sheetXML.contains("<row r=\"2\"/>"))
        XCTAssertFalse(sheetXML.contains("<dimension"))
        XCTAssertTrue(sheetXML.contains("t=\"inlineStr\""))

        let workbook = try XLSXWorkbook(data: data)
        XCTAssertEqual(workbook.sheetNames, ["Log"])
        XCTAssertEqual(workbook.dateEpoch, .epoch1904)
        XCTAssertNil(try workbook.dimension(of: "Log"))
        let expected: [[CellValue]] = [
            [.string("id"), .string("when"), .string("gap"), .string("note")],
            [],
            [.int(1), .date(Self.utc(2024, 3, 15, 9, 30)), .empty, .string("ok 확인")],
            [.empty, .empty, .double(2.75)],
        ]
        XCTAssertEqual(try workbook.rows(in: "Log"), expected)
    }

    func testOpenpyxlOmittedCellAndRowReferences() throws {
        let data = try fixtureData("openpyxl_omitted_ref")
        let sheetXML = try XCTUnwrap(part("xl/worksheets/sheet1.xml", in: data))
        XCTAssertTrue(sheetXML.contains("<v>"))
        XCTAssertNil(sheetXML.range(of: #"<(c|row)\s[^>]*\sr=""#, options: .regularExpression))

        let workbook = try XLSXWorkbook(data: data)
        XCTAssertEqual(workbook.sheetNames, ["Data"])
        XCTAssertEqual(workbook.dateEpoch, .epoch1900)
        XCTAssertEqual(try dimension(workbook, "Data"), [3, 3])
        let expected: [[CellValue]] = [
            [.string("name"), .string("qty"), .string("ok")],
            [.string("alpha"), .int(3), .bool(true)],
            [.string("베타"), .double(4.5), .bool(false)],
        ]
        XCTAssertEqual(try workbook.rows(in: "Data"), expected)
    }

    func testConcurrentReadsOfExternalFixture() throws {
        let workbook = try XLSXWorkbook(data: fixtureData("xlsxwriter_1900_shared"))
        DispatchQueue.concurrentPerform(iterations: 32) { worker in
            do {
                switch worker % 3 {
                case 0:
                    XCTAssertEqual(try workbook.rows(in: "Catalog"), Self.catalogRows)
                case 1:
                    let rows = try workbook.rows(in: "Formulas", options: XLSXReadOptions(dataOnly: true))
                    XCTAssertEqual(rows, Self.cachedFormulaRows)
                default:
                    let rows = try workbook.rows(in: "Formulas", options: XLSXReadOptions(dataOnly: false))
                    XCTAssertEqual(rows, Self.formulaTextRows)
                }
                XCTAssertEqual(try workbook.dimension(of: "Catalog")?.rows, 6)
            } catch {
                XCTFail("Worker \(worker) failed: \(error)")
            }
        }
    }
}
