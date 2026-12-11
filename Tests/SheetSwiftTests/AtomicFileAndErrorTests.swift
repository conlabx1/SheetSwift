// Copyright (c) 2026 Sooho Jang
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.
//
// SPDX-License-Identifier: MPL-2.0

import Darwin
import Foundation
import XCTest

@testable import SheetSwift

final class AtomicFileAndErrorTests: XCTestCase {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: dir) }
        return dir
    }

    private func assertFileIOFailed<T>(
        _ operation: @autoclosure () throws -> T, file: StaticString = #filePath, line: UInt = #line
    ) {
        XCTAssertThrowsError(try operation(), file: file, line: line) { error in
            guard case SheetError.fileIOFailed = error else {
                return XCTFail("Expected fileIOFailed, got \(error)", file: file, line: line)
            }
        }
    }

    func testLargeFileLimitsMatchClampedTwoGiB() {
        let expected = Int(clamping: Int64(2) * 1024 * 1024 * 1024)
        XCTAssertEqual(SheetLimits.largeFile.maxStreamedSheetBytes, expected)
        XCTAssertEqual(SheetLimits.largeFile.maxTotalUncompressedBytes, expected)
    }

    func testFormatDoubleLargeWholeNumber() {
        XCTAssertEqual(CellValue.double(3_000_000_000).stringValue, "3000000000")
        XCTAssertEqual(CellValue.double(-3_000_000_000).stringValue, "-3000000000")
    }

    func testMissingInput() throws {
        let url = try makeTempDir().appendingPathComponent("missing")
        assertFileIOFailed(try CSV.read(from: url))
        assertFileIOFailed(try CSV.forEachRow(in: url) { _ in true })
        assertFileIOFailed(try XLSXWorkbook(url: url))
    }

    func testDirectoryReadFailure() throws {
        let dir = try makeTempDir()
        assertFileIOFailed(try CSV.forEachRow(in: dir) { _ in true })
    }

    func testUnreadableCSV() throws {
        try XCTSkipIf(geteuid() == 0, "Root can read files with mode 000")
        let url = try makeTempDir().appendingPathComponent("unreadable.csv")
        try Data("row\n".utf8).write(to: url)
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        let mode = try XCTUnwrap(attributes[.posixPermissions] as? NSNumber)
        addTeardownBlock {
            try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
        }
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: url.path)
        assertFileIOFailed(try CSV.read(from: url))
        assertFileIOFailed(try CSV.forEachRow(in: url) { _ in true })
    }

    func testInvalidOutputParent() throws {
        let parent = try makeTempDir().appendingPathComponent("file")
        try Data().write(to: parent)
        let url = parent.appendingPathComponent("out")
        let sheet = XLSXSheet(name: "S", headers: [], rows: [[.int(1)]])
        assertFileIOFailed(try CSV.write([["one"]], to: url))
        assertFileIOFailed(try CSVStreamWriter(to: url))
        assertFileIOFailed(try XLSXWriter.write([sheet], to: url))
        assertFileIOFailed(try XLSXStreamWriter(to: url))
    }

    func testCSVStreamingPreservesCallerAndLimitErrors() throws {
        enum CallerError: Error { case stop }
        let url = try makeTempDir().appendingPathComponent("row.csv")
        try Data("value\n".utf8).write(to: url)
        XCTAssertThrowsError(try CSV.forEachRow(in: url) { _ in throw CallerError.stop }) { error in
            XCTAssertEqual(error as? CallerError, .stop)
        }
        let options = CSVReadOptions(limits: SheetLimits(maxCSVBytes: 5))
        XCTAssertThrowsError(try CSV.forEachRow(in: url, options: options) { _ in true }) { error in
            guard case SheetError.resourceLimitExceeded = error else {
                return XCTFail("Expected resourceLimitExceeded, got \(error)")
            }
        }
    }

    func testInvalidTempFileSeekThrowsFileIOFailed() throws {
        let file = try AtomicTempFile(destination: makeTempDir().appendingPathComponent("out"))
        XCTAssertThrowsError(try file.seek(toOffset: .max)) { error in
            guard case SheetError.fileIOFailed(let message) = error else {
                return XCTFail("Expected fileIOFailed, got \(error)")
            }
            XCTAssertTrue(message.contains("seek"))
            XCTAssertTrue(message.contains(file.tempURL.path))
        }
    }

    func testCommitOverNonEmptyDirectoryCleansUpTempFile() throws {
        let parent = try makeTempDir()
        let destination = parent.appendingPathComponent("existing", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        let child = destination.appendingPathComponent("child")
        let original = Data("original".utf8)
        try original.write(to: child)

        do {
            let file = try AtomicTempFile(destination: destination)
            try file.write(Data("replacement".utf8))
            assertFileIOFailed(try file.commit())
        }

        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: parent.path), ["existing"])
        XCTAssertEqual(try Data(contentsOf: child), original)
    }

    func testReplacementAndAbandonmentPreserveMode() throws {
        let old = Data("original contents".utf8)
        for (name, mode) in [("out.csv", 0o600), ("out.xlsx", 0o640)] {
            let dir = try makeTempDir()
            let url = dir.appendingPathComponent(name)
            try old.write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
            func checkDestination() throws {
                let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
                XCTAssertEqual(attributes[.posixPermissions] as? Int, mode)
                XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), [name])
            }
            do {
                if url.pathExtension == "csv" {
                    let writer = try CSVStreamWriter(to: url)
                    try writer.writeRow(["abandoned"])
                } else {
                    let writer = try XLSXStreamWriter(to: url)
                    try writer.beginSheet(name: "S")
                    try writer.writeRow([.string("abandoned")])
                }
            }
            XCTAssertEqual(try Data(contentsOf: url), old)
            try checkDestination()

            let original = try FileHandle(forReadingFrom: url)
            defer { try? original.close() }
            if url.pathExtension == "csv" {
                try CSV.write([["new"]], to: url)
                XCTAssertEqual(try CSV.read(from: url), [["new"]])
            } else {
                try XLSXWriter.write([XLSXSheet(name: "S", headers: [], rows: [[.int(42)]])], to: url)
                XCTAssertEqual(try XLSXWorkbook(url: url).rows(in: "S"), [[.int(42)]])
            }
            XCTAssertEqual(try original.readToEnd(), old)
            try checkDestination()
        }
    }

    func testCommitInWriteOnlyDirectory() throws {
        try XCTSkipIf(geteuid() == 0, "Root can open directories with mode 300")
        let dir = try makeTempDir()
        let url = dir.appendingPathComponent("output.csv")
        let writer = try CSVStreamWriter(to: url)
        try writer.writeRow(["new"])
        addTeardownBlock {
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o300], ofItemAtPath: dir.path)
        try writer.finish()
        XCTAssertEqual(try CSV.read(from: url), [["new"]])
    }
}
