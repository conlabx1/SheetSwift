// Copyright (c) 2026 Sooho Jang
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.
//
// SPDX-License-Identifier: MPL-2.0

import Foundation

@testable import SheetSwift

typealias RawZipBuilder = ZipSecurityTests.RawZipBuilder

enum WorkbookFixture {
    static func parts() -> [RawZipBuilder.Entry] {
        let options = XLSXWriteOptions(dateEpoch: .epoch1904, createdAt: Date(timeIntervalSince1970: 0))
        let sheets = [WrittenSheet(name: "Orders"), WrittenSheet(name: "Notes")]
        let ns = ZipSecurityTests.mainNS
        let orders = """
            <worksheet xmlns="\(ns)"><dimension ref="A1:B1"/><sheetData><row r="1">
            <c r="A1" t="s"><v>0</v></c><c r="B1" s="1"><v>24107</v></c>
            </row></sheetData></worksheet>
            """
        let notes = """
            <worksheet xmlns="\(ns)"><dimension ref="A1:A2"/><sheetData>
            <row r="1"><c r="A1" t="s"><v>1</v></c></row><row r="2"><c r="A2" t="s"><v>0</v></c></row>
            </sheetData></worksheet>
            """
        let strings = """
            <sst xmlns="\(ns)" count="3" uniqueCount="2">
            <si><r><t xml:space="preserve">Rich </t></r><r><t>text</t></r></si><si><t>Note</t></si></sst>
            """
        let styles = """
            <styleSheet xmlns="\(ns)"><numFmts count="1"><numFmt numFmtId="165" formatCode="yyyy/mm/dd"/></numFmts>
            <cellXfs count="2"><xf numFmtId="0"/><xf numFmtId="165"/></cellXfs></styleSheet>
            """
        let parts = [
            ("[Content_Types].xml", buildContentTypes(sheetCount: 2, sharedStrings: true)),
            ("_rels/.rels", buildRootRels()),
            ("docProps/core.xml", buildCoreProps(options)),
            ("docProps/app.xml", buildAppProps()),
            ("xl/workbook.xml", buildWorkbookXML(sheets, options: options)),
            ("xl/_rels/workbook.xml.rels", buildWorkbookRels(sheetCount: 2, sharedStrings: true)),
            ("xl/worksheets/sheet1.xml", orders),
            ("xl/worksheets/sheet2.xml", notes),
            ("xl/sharedStrings.xml", strings),
            ("xl/styles.xml", styles),
        ]
        return parts.map { RawZipBuilder.Entry(name: $0.0, data: Data($0.1.utf8)) }
    }
}
