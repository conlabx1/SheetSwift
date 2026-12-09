// Copyright (c) 2026 Sooho Jang
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.
//
// SPDX-License-Identifier: MPL-2.0

import XCTest
@testable import SheetSwift

final class CSVTests: XCTestCase {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("sheetswift-csv-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    func testUTF8AndBOMRoundTrip() throws {
        let rows = [["Name", "Note"], ["Alice", "Hello, world"], ["한국어", "한줄\n둘째줄"]]
        let withBOM = try CSV.encode(rows, options: CSVWriteOptions(encoding: .utf8WithBOM))
        XCTAssertTrue(withBOM.starts(with: [0xEF, 0xBB, 0xBF]))

        let plainUTF8 = try CSV.encode(rows, options: CSVWriteOptions(encoding: .utf8))
        XCTAssertFalse(plainUTF8.starts(with: [0xEF, 0xBB, 0xBF]))

        for payload in [withBOM, plainUTF8] {
            for enc in [CSVEncoding.auto, .utf8, .utf8WithBOM] {
                let parsed = try CSV.parse(payload, options: CSVReadOptions(encoding: enc))
                XCTAssertEqual(parsed, rows)
            }
        }

        let dir = try makeTempDir()
        let file = dir.appendingPathComponent("bom.csv")
        try CSV.write(rows, to: file, options: CSVWriteOptions(encoding: .utf8WithBOM))
        XCTAssertEqual(try CSV.read(from: file), rows)
    }

    func testCP949StrictAndLossy() throws {
        let koreanRows = [["회사명", "도시"], ["테스트, 주식회사", "서울특별시"]]
        let cp949Data = try CSV.encode(koreanRows, options: CSVWriteOptions(encoding: .cp949))
        XCTAssertNil(String(data: cp949Data, encoding: .utf8))

        XCTAssertEqual(try CSV.parse(cp949Data, options: CSVReadOptions(encoding: .cp949)), koreanRows)
        XCTAssertEqual(try CSV.parse(cp949Data, options: CSVReadOptions(encoding: .auto)), koreanRows)

        let unrepresentable = [["Name", "Icon"], ["Seoul", "😀"]]
        XCTAssertThrowsError(
            try CSV.encode(unrepresentable, options: CSVWriteOptions(encoding: .cp949, cp949Mode: .strict))
        ) { error in
            guard case SheetError.invalidEncoding = error else {
                return XCTFail("Expected invalidEncoding, got \(error)")
            }
        }

        let lossy = try CSV.encode(unrepresentable, options: CSVWriteOptions(encoding: .cp949, cp949Mode: .lossy))
        let decoded = try CSV.parse(lossy, options: CSVReadOptions(encoding: .cp949))
        XCTAssertEqual(decoded, [["Name", "Icon"], ["Seoul", "?"]])
    }

    func testAutoDelimiterAndRFC4180Quoting() throws {
        let semicolonCSV = "\"a,b;c\";\"d;e\"\r\n1;\"line1\nline2\"\"q\"\"\"\r\n"
        let parsedSemicolon = try CSV.parse(Data(semicolonCSV.utf8))
        XCTAssertEqual(parsedSemicolon, [["a,b;c", "d;e"], ["1", "line1\nline2\"q\""]])

        let tabCSV = "col1\tcol2\tcol3\nalpha\t\"beta\tgamma\"\tdelta\n"
        XCTAssertEqual(try CSV.parse(Data(tabCSV.utf8)), [["col1", "col2", "col3"], ["alpha", "beta\tgamma", "delta"]])

        let pipeCSV = try CSV.encode([["a", "b"], ["x|y", "z"]], options: CSVWriteOptions(delimiter: .custom("|"), lineEnding: .lf))
        let pipeParsed = try CSV.parse(pipeCSV, options: CSVReadOptions(delimiter: .custom("|")))
        XCTAssertEqual(pipeParsed, [["a", "b"], ["x|y", "z"]])

        let singleEmptyRow = try CSV.encode([[""], ["after"]])
        XCTAssertEqual(try CSV.parse(singleEmptyRow), [[""], ["after"]])
    }

    func testFormulaEscapingModes() throws {
        let input = [["=1+1", "+cmd", "-42.5", "-cmd", "@SUM(A1)", "\tindented", "\rcr", "+12.5", "plain"]]

        let rawData = try CSV.encode(input, options: CSVWriteOptions(formulaEscaping: .none))
        XCTAssertEqual(try CSV.parse(rawData), input)

        let owaspData = try CSV.encode(input, options: CSVWriteOptions(formulaEscaping: .owasp))
        XCTAssertEqual(
            try CSV.parse(owaspData),
            [["'=1+1", "'+cmd", "'-42.5", "'-cmd", "'@SUM(A1)", "'\tindented", "'\rcr", "'+12.5", "plain"]]
        )

        let safeData = try CSV.encode(input, options: CSVWriteOptions(formulaEscaping: .owaspAllowNumbers))
        XCTAssertEqual(
            try CSV.parse(safeData),
            [["'=1+1", "'+cmd", "-42.5", "'-cmd", "'@SUM(A1)", "'\tindented", "'\rcr", "+12.5", "plain"]]
        )
    }

    func testStreamingLargeCSVAndChunkBoundaries() throws {
        let dir = try makeTempDir()
        let bigFile = dir.appendingPathComponent("big.csv")
        let writer = try CSVStreamWriter(to: bigFile, options: CSVWriteOptions(encoding: .utf8WithBOM))
        let totalRows = 50_000
        for index in 0..<totalRows {
            try writer.writeRow(["row-\(index)", "한글-\(index)", String(index * 2)])
        }
        try writer.finish()

        var streamedCount = 0
        var lastRow: [String] = []
        try CSV.forEachRow(in: bigFile) { row in
            streamedCount += 1
            lastRow = row
            return true
        }
        XCTAssertEqual(streamedCount, totalRows)
        XCTAssertEqual(lastRow, ["row-49999", "한글-49999", "99998"])

        var stoppedCount = 0
        try CSV.forEachRow(in: bigFile) { _ in
            stoppedCount += 1
            return stoppedCount < 100
        }
        XCTAssertEqual(stoppedCount, 100)

        let prefixFile = dir.appendingPathComponent("cp949-boundary.csv")
        let headerASCII = String(repeating: "A", count: 65_534)
        let boundaryRows = [[headerASCII, "한글경계테스트"], ["가나다라", "마바사아"]]
        try CSV.write(boundaryRows, to: prefixFile, options: CSVWriteOptions(encoding: .cp949))

        var decodedRows: [[String]] = []
        try CSV.forEachRow(in: prefixFile, options: CSVReadOptions(encoding: .auto)) { row in
            decodedRows.append(row)
            return true
        }
        XCTAssertEqual(decodedRows, boundaryRows)

        XCTAssertThrowsError(
            try CSV.read(from: bigFile, options: CSVReadOptions(limits: SheetLimits(maxCSVBytes: 1024)))
        ) { error in
            guard case SheetError.resourceLimitExceeded = error else {
                return XCTFail("Expected resourceLimitExceeded, got \(error)")
            }
        }
    }

    func testExcessiveColumnsSingleCSVRowRejected() throws {
        let tooManyCommas = Data((String(repeating: ",", count: 66_000) + "\n").utf8)
        XCTAssertThrowsError(try CSV.parse(tooManyCommas)) { error in
            guard case SheetError.resourceLimitExceeded = error else {
                return XCTFail("Expected resourceLimitExceeded, got \(error)")
            }
        }
    }

    func testCSVTotalFieldLimitAndAtomicPermissionPreservation() throws {
        let twentyCols = Array(repeating: "x", count: 20).joined(separator: ",") + "\n"
        let multiRow = Data(String(repeating: twentyCols, count: 10).utf8)
        XCTAssertThrowsError(try CSV.parse(multiRow, options: CSVReadOptions(limits: SheetLimits(maxCells: 100)))) {
            error in
            guard case SheetError.resourceLimitExceeded = error else {
                return XCTFail("Expected resourceLimitExceeded, got \(error)")
            }
        }

        let dir = try makeTempDir()
        let protectedURL = dir.appendingPathComponent("perms.csv")
        try Data("old\n".utf8).write(to: protectedURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o660], ofItemAtPath: protectedURL.path)
        try CSV.write([["new", "row"]], to: protectedURL)
        let attrs = try FileManager.default.attributesOfItem(atPath: protectedURL.path)
        let mode = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
        XCTAssertEqual(mode & 0o777, 0o660)
    }
}
