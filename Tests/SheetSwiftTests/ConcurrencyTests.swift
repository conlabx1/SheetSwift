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

final class ConcurrencyTests: XCTestCase {
    private static func checkReads(_ workbook: XLSXWorkbook, worker: Int) throws {
        let orders = worker.isMultiple(of: 2)
        let sheet = orders ? "Orders" : "Notes"
        let expected: [[CellValue]] =
            orders
            ? [[.string("Rich text"), .date(Date(timeIntervalSince1970: 0))]]
            : [[.string("Note")], [.string("Rich text")]]

        let dimension = try workbook.dimension(of: sheet)
        XCTAssertEqual(dimension?.columns, orders ? 2 : 1)
        XCTAssertEqual(dimension?.rows, orders ? 1 : 2)
        XCTAssertEqual(workbook.sheetNames, ["Orders", "Notes"])
        XCTAssertEqual(workbook.dateEpoch, .epoch1904)
        XCTAssertEqual(try workbook.rows(in: sheet), expected)
        var rows: [[CellValue]] = []
        try workbook.forEachRow(in: sheet) { row in
            rows.append(row)
            return true
        }
        XCTAssertEqual(rows, expected)
    }

    func testSharedWorkbookOnConcurrentQueueAndInTaskGroup() async throws {
        let data = RawZipBuilder(entries: WorkbookFixture.parts()).build()
        for _ in 0..<12 {
            let workbook = try XLSXWorkbook(data: data)
            try await withThrowingTaskGroup(of: Void.self) { group in
                for worker in 0..<16 {
                    group.addTask { try Self.checkReads(workbook, worker: worker) }
                }
                DispatchQueue.concurrentPerform(iterations: 16) { worker in
                    do {
                        try Self.checkReads(workbook, worker: worker)
                    } catch {
                        XCTFail("Worker \(worker) failed: \(error)")
                    }
                }
                try await group.waitForAll()
            }
        }
    }
}
