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

    func testSyntheticOmittedCellAndRowReferences() throws {
        let rows: [[CellValue]] = [
            [.string("이름"), .string("수량"), .string("확인")],
            [.string(#"r="X9""#), .int(3), .bool(true)],
            [.string("베타"), .double(4.5), .bool(false)],
        ]
        let original = try XLSXWriter.build(
            [XLSXSheet(name: "Data", headers: [], rows: rows)], options: .init(stringStorage: .inlineStrings))
        let rewritten = try WorkbookFixture.stripRowAndCellReferences(from: original)
        let path = "xl/worksheets/sheet1.xml"
        let reference = #"<(?:c|row)\b[^>]*\sr\s*="#
        XCTAssertNotNil(try XCTUnwrap(part(path, in: original)).range(of: reference, options: .regularExpression))
        let xml = try XCTUnwrap(part(path, in: rewritten))
        XCTAssertNil(xml.range(of: reference, options: .regularExpression))
        XCTAssertTrue(xml.contains(#"<dimension ref="A1:C3"/>"#))
        XCTAssertTrue(xml.contains(#"<t>r="X9"</t>"#))
        XCTAssertTrue(xml.contains("<v>4.5</v>"))
        let originalRows = try XLSXWorkbook(data: original).rows(in: "Data")
        XCTAssertEqual(originalRows, rows)
        XCTAssertEqual(try XLSXWorkbook(data: rewritten).rows(in: "Data"), originalRows)

        let sheet = """
            <worksheet xmlns="\(ZipSecurityTests.mainNS)"><sheetData>
            <row><c><v>7</v></c><c t="inlineStr"><is><t>서울</t></is></c></row>
            <row/><row><c t="b"><v>0</v></c></row></sheetData></worksheet>
            """
        let direct = WorkbookFixture.makeArchive(sheets: [.init(name: "Data", xml: sheet)])
        let rels = try XCTUnwrap(part("xl/_rels/workbook.xml.rels", in: direct))
        XCTAssertTrue(rels.contains(#"Target="worksheets/sheet1.xml""#))
        XCTAssertTrue(rels.contains(#"Target="styles.xml""#))
        XCTAssertEqual(
            try XLSXWorkbook(data: direct).rows(in: "Data"), [[.int(7), .string("서울")], [], [.bool(false)]])
    }

    func testReferenceScannerPreservesOtherMarkup() {
        let xml = """
            <?xml version="1.0"?><?note <c r="A1"/>?>
            <!DOCTYPE worksheet [<!-- ] " --> <!ENTITY example '<row r="2"/>'>]>
            <worksheet><!-- > <row r="3"/> --><![CDATA[<c r="A1"/>]]>
            <col r="keep"/><rowBreaks r="keep"/><row ht="14" r = '4' customHeight="1">
            <c t="inlineStr" note='x > r="keep"' r='A4'><is><t>r="X9"</t></is></c>
            <c r="B4" s="2" /><c
            r='C4'/></row></worksheet>
            """
        let expected = """
            <?xml version="1.0"?><?note <c r="A1"/>?>
            <!DOCTYPE worksheet [<!-- ] " --> <!ENTITY example '<row r="2"/>'>]>
            <worksheet><!-- > <row r="3"/> --><![CDATA[<c r="A1"/>]]>
            <col r="keep"/><rowBreaks r="keep"/><row ht="14" customHeight="1">
            <c t="inlineStr" note='x > r="keep"'><is><t>r="X9"</t></is></c>
            <c s="2" /><c/></row></worksheet>
            """
        XCTAssertEqual(WorkbookFixture.stripRowAndCellReferences(in: xml), expected)
    }

    func testRewriteArchiveChangesOnlyTheNamedPart() throws {
        let payload = Data([0, 0xFF, 0x80])
        let data = RawZipBuilder(entries: [
            .init(name: "keep", data: payload, deflate: true), .init(name: "edit", data: Data([1])),
        ]).build()
        let archive = try WorkbookFixture.rewriteArchive(data, partName: "edit") { $0 + Data([2]) }
        let entries = try ZipReader.readEntries(in: archive, limits: .default)
        XCTAssertEqual(entries.map(\.name), ["keep", "edit"])
        let contents = try entries.map {
            try ZipReader.extract($0, from: archive, limits: .default, maxUncompressedBytes: 10, budget: nil)
        }
        XCTAssertEqual(contents, [payload, Data([1, 2])])
        XCTAssertThrowsError(try WorkbookFixture.rewriteArchive(data, partName: "missing") { $0 }) { error in
            XCTAssertEqual(error as? SheetError, .invalidXML("Missing archive part: missing"))
        }
    }

    func testSyntheticLeadingSlashTargetsAndRichTextInlineStrings() throws {
        let ns = ZipSecurityTests.mainNS
        let overview = """
            <worksheet xmlns="\(ns)"><sheetData><row r="1"><c r="A1" t="inlineStr"><is>
            <r><rPr><b/></rPr><t xml:space="preserve">  Bold</t></r><r><t xml:space="preserve"> plain </t></r>
            <r><rPr><i/></rPr><t xml:space="preserve">한글  </t></r></is></c>
            <c r="C1" t="inlineStr"><is><t xml:space="preserve">  spaced  </t></is></c></row>
            </sheetData></worksheet>
            """
        let sparse = """
            <worksheet xmlns="\(ns)"><sheetData>
            <row r="2"><c r="B2" t="s"><v>0</v></c><c r="D2"><v>7</v></c></row>
            </sheetData></worksheet>
            """
        let strings = """
            <sst xmlns="\(ns)" count="1" uniqueCount="1">
            <si><r><t xml:space="preserve">Shared </t></r><r><t>rich</t></r></si></sst>
            """
        let data = WorkbookFixture.makeArchive(
            sheets: [.init(name: "Overview", xml: overview), .init(name: "Sparse", xml: sparse)],
            sharedStringsXML: strings, leadingSlashTargets: true, deflate: true)
        XCTAssertTrue(try ZipReader.readEntries(in: data, limits: .default).allSatisfy { $0.method == 8 })
        let contentTypes = try XCTUnwrap(part("[Content_Types].xml", in: data))
        XCTAssertTrue(contentTypes.contains(#"PartName="/xl/sharedStrings.xml""#))
        let rels = try XCTUnwrap(part("xl/_rels/workbook.xml.rels", in: data))
        for path in ["worksheets/sheet1.xml", "worksheets/sheet2.xml", "styles.xml", "sharedStrings.xml"] {
            XCTAssertTrue(rels.contains("Target=\"/xl/\(path)\""), path)
        }
        let sheetXML = try XCTUnwrap(part("xl/worksheets/sheet1.xml", in: data))
        XCTAssertTrue(sheetXML.contains(#"t="inlineStr""#))
        XCTAssertTrue(sheetXML.contains("<r>"))
        XCTAssertEqual(try part("xl/sharedStrings.xml", in: data), strings)
        let workbook = try XLSXWorkbook(data: data)
        XCTAssertEqual(workbook.sheetNames, ["Overview", "Sparse"])
        XCTAssertEqual(workbook.dateEpoch, .epoch1900)
        XCTAssertEqual(
            try workbook.rows(in: "Overview"), [[.string("  Bold plain 한글  "), .empty, .string("  spaced  ")]])
        XCTAssertEqual(try workbook.rows(in: "Sparse"), [[], [.empty, .string("Shared rich"), .empty, .int(7)]])
    }

    func testSynthetic1904DateSystemWithInlineStrings() throws {
        let ns = ZipSecurityTests.mainNS
        let styles = """
            <styleSheet xmlns="\(ns)"><numFmts count="3"><numFmt numFmtId="164" formatCode="yyyy-mm-dd"/>
            <numFmt numFmtId="165" formatCode="yyyy-mm-dd hh:mm"/>
            <numFmt numFmtId="166" formatCode="hh:mm &quot;day&quot;"/>
            </numFmts><cellXfs count="6"><xf numFmtId="0"/><xf numFmtId="164"/><xf numFmtId="165"/>
            <xf numFmtId="20"/><xf numFmtId="166"/><xf numFmtId="14"/></cellXfs></styleSheet>
            """
        let sheet = """
            <worksheet xmlns="\(ns)"><sheetData>
            <row r="1"><c r="A1" s="1"><v>0</v></c><c r="B1" s="3"><v>0</v></c>
            <c r="C1" s="2"><v>0.5</v></c><c r="D1" s="4"><v>0.5</v></c><c r="E1" s="5"><v>0</v></c></row>
            <row r="2"/><row r="3"><c r="A3" s="1"><v>43904</v></c><c r="B3" s="2"><v>43904.395833333336</v></c>
            <c r="D3" t="inlineStr"><is><r><t xml:space="preserve">ok </t></r><r><t>확인</t></r></is></c></row>
            </sheetData></worksheet>
            """
        let data = WorkbookFixture.makeArchive(
            sheets: [.init(name: "Log", xml: sheet)], dateEpoch: .epoch1904, stylesXML: styles,
            sharedStringsXML: nil, leadingSlashTargets: true)
        XCTAssertTrue(try XCTUnwrap(part("xl/workbook.xml", in: data)).contains(#"<workbookPr date1904="1"/>"#))
        XCTAssertNil(try part("xl/sharedStrings.xml", in: data))
        for path in ["[Content_Types].xml", "xl/_rels/workbook.xml.rels"] {
            XCTAssertFalse(try XCTUnwrap(part(path, in: data)).contains("sharedStrings"), path)
        }
        let workbook = try XLSXWorkbook(data: data)
        XCTAssertEqual(workbook.dateEpoch, .epoch1904)
        XCTAssertNil(try workbook.dimension(of: "Log"))
        let expected: [[CellValue]] = [
            [
                .date(Self.utc(1904, 1, 1)), .time(0), .date(Self.utc(1904, 1, 1, 12)), .time(43_200),
                .date(Self.utc(1904, 1, 1)),
            ],
            [],
            [.date(Self.utc(2024, 3, 15)), .date(Self.utc(2024, 3, 15, 9, 30)), .empty, .string("ok 확인")],
        ]
        XCTAssertEqual(try workbook.rows(in: "Log"), expected)
    }
}
