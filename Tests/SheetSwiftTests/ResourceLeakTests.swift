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

final class ResourceLeakTests: XCTestCase {
    private struct StopError: Error {}

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ResourceLeakTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    private func writeFixtures(in dir: URL) throws -> (csv: URL, xlsx: URL) {
        let csv = dir.appendingPathComponent("fixture.csv")
        try Data("a,b\n1,2\n3,4\n5,6\n".utf8).write(to: csv)
        let xlsx = dir.appendingPathComponent("fixture.xlsx")
        let writer = try XLSXStreamWriter(to: xlsx)
        try writer.beginSheet(name: "S")
        for i in 0..<4 {
            try writer.writeRow([.string("r\(i)"), .double(Double(i))])
        }
        try writer.finish()
        return (csv, xlsx)
    }

    private func openFDCount() throws -> Int {
        try FileManager.default.contentsOfDirectory(atPath: "/dev/fd").count
    }

    func testWeakReferencesReleasedAfterNormalErrorAndEarlyStopPaths() throws {
        let dir = try makeTempDir()
        let fixtures = try writeFixtures(in: dir)
        let data = try Data(contentsOf: fixtures.xlsx)

        weak var fullRead: XLSXWorkbook?
        try {
            let wb = try XLSXWorkbook(data: data)
            fullRead = wb
            var rows = 0
            try wb.forEachRow(in: "S") { _ in
                rows += 1
                return true
            }
            XCTAssertEqual(rows, 4)
        }()
        XCTAssertNil(fullRead)

        weak var earlyStop: XLSXWorkbook?
        try {
            let wb = try XLSXWorkbook(url: fixtures.xlsx)
            earlyStop = wb
            var rows = 0
            try wb.forEachRow(in: "S") { _ in
                rows += 1
                return false
            }
            XCTAssertEqual(rows, 1)
        }()
        XCTAssertNil(earlyStop)

        weak var thrown: XLSXWorkbook?
        try {
            let wb = try XLSXWorkbook(data: data)
            thrown = wb
            XCTAssertThrowsError(try wb.forEachRow(in: "S") { _ in throw StopError() }) { error in
                XCTAssertTrue(error is StopError)
            }
        }()
        XCTAssertNil(thrown)

        weak var abandonedXLSX: XLSXStreamWriter?
        try {
            let writer = try XLSXStreamWriter(to: dir.appendingPathComponent("weak.xlsx"))
            abandonedXLSX = writer
            try writer.beginSheet(name: "S")
            try writer.writeRow([.string("x")])
        }()
        XCTAssertNil(abandonedXLSX)

        weak var abandonedCSV: CSVStreamWriter?
        try {
            let writer = try CSVStreamWriter(to: dir.appendingPathComponent("weak.csv"))
            abandonedCSV = writer
            try writer.writeRow(["x"])
        }()
        XCTAssertNil(abandonedCSV)
    }

    func testNoFileDescriptorOrTempFileLeaksAcross100Iterations() throws {
        let dir = try makeTempDir()
        let fixtures = try writeFixtures(in: dir)

        func iteration(_ i: Int) throws {
            var csvRows = 0
            try CSV.forEachRow(in: fixtures.csv) { _ in
                csvRows += 1
                return csvRows < 2
            }
            XCTAssertEqual(csvRows, 2)

            var xlsxRows = 0
            try XLSXWorkbook(url: fixtures.xlsx).forEachRow(in: "S") { _ in
                xlsxRows += 1
                return xlsxRows < 2
            }
            XCTAssertEqual(xlsxRows, 2)

            XCTAssertThrowsError(try XLSXWorkbook(data: Data("not-a-zip".utf8))) { error in
                XCTAssertTrue(error is SheetError, "\(error)")
            }

            let xw = try XLSXStreamWriter(to: dir.appendingPathComponent("abandoned-xlsx-\(i).xlsx"))
            try xw.beginSheet(name: "S")
            try xw.writeRow([.string("x")])

            let cw = try CSVStreamWriter(to: dir.appendingPathComponent("abandoned-csv-\(i).csv"))
            try cw.writeRow(["x"])
        }

        try iteration(-1)
        let before = try openFDCount()
        for i in 0..<100 {
            try iteration(i)
        }
        let after = try openFDCount()
        XCTAssertLessThanOrEqual(after - before, 2, "FD leak: \(before) -> \(after)")

        let leftovers = try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()
        XCTAssertEqual(leftovers, ["fixture.csv", "fixture.xlsx"])
    }
}
