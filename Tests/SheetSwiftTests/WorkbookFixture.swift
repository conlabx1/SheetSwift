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

    struct SheetPart {
        let name: String
        let xml: String
    }

    static func makeArchive(
        sheets: [SheetPart], dateEpoch: XLSXDateEpoch = .epoch1900, stylesXML: String? = nil,
        sharedStringsXML: String? = nil, leadingSlashTargets: Bool = false, deflate: Bool = false
    ) -> Data {
        precondition(!sheets.isEmpty, "A workbook needs at least one sheet")
        let options = XLSXWriteOptions(dateEpoch: dateEpoch, createdAt: Date(timeIntervalSince1970: 0))
        let hasStrings = sharedStringsXML != nil
        var rels = buildWorkbookRels(sheetCount: sheets.count, sharedStrings: hasStrings)
        if leadingSlashTargets {
            rels = rels.replacingOccurrences(of: #" Target=""#, with: #" Target="/xl/"#)
        }
        let defaultStyles = """
            <styleSheet xmlns="\(ZipSecurityTests.mainNS)"><cellXfs count="1"><xf numFmtId="0"/></cellXfs></styleSheet>
            """
        var parts = [
            ("[Content_Types].xml", buildContentTypes(sheetCount: sheets.count, sharedStrings: hasStrings)),
            ("_rels/.rels", buildRootRels()),
            ("docProps/core.xml", buildCoreProps(options)),
            ("docProps/app.xml", buildAppProps()),
            ("xl/workbook.xml", buildWorkbookXML(sheets.map { WrittenSheet(name: $0.name) }, options: options)),
            ("xl/_rels/workbook.xml.rels", rels),
            ("xl/styles.xml", stylesXML ?? defaultStyles),
        ]
        for (index, sheet) in sheets.enumerated() {
            parts.append(("xl/worksheets/sheet\(index + 1).xml", sheet.xml))
        }
        if let sharedStringsXML { parts.append(("xl/sharedStrings.xml", sharedStringsXML)) }
        let entries = parts.map { RawZipBuilder.Entry(name: $0.0, data: Data($0.1.utf8), deflate: deflate) }
        return RawZipBuilder(entries: entries).build()
    }

    static func rewriteArchive(_ data: Data, partName: String, transform: (Data) throws -> Data) throws -> Data {
        let limits = SheetLimits.default
        let entries = try ZipReader.readEntries(in: data, limits: limits)
        guard entries.contains(where: { $0.name == partName }) else {
            throw SheetError.invalidXML("Missing archive part: \(partName)")
        }
        let budget = ZipBudget(limits: limits)
        let rewritten = try entries.map { entry in
            var bytes = try ZipReader.extract(
                entry, from: data, limits: limits, maxUncompressedBytes: limits.maxEntryUncompressedBytes,
                budget: budget)
            if entry.name == partName { bytes = try transform(bytes) }
            return RawZipBuilder.Entry(name: entry.name, data: bytes, deflate: entry.method == 8)
        }
        return RawZipBuilder(entries: rewritten).build()
    }

    static func stripRowAndCellReferences(in xml: String) -> String {
        let attribute = #/\s+([^\s=/>]+)\s*=\s*(?:"[^"]*"|'[^']*')/#.matchingSemantics(.unicodeScalar)
        var remaining = xml[...]
        var result = ""
        while let start = remaining.unicodeScalars.firstIndex(of: "<") {
            result += remaining[..<start]
            let markup = remaining[start...]
            let end = endOfMarkup(markup)
            let tag = markup[..<end]
            let name = tag.dropFirst().prefix { !$0.isWhitespace && $0 != "/" && $0 != ">" }
            if name == "row" || name == "c" {
                result += tag.replacing(attribute) { $0.1 == "r" ? "" : String($0.0) }
            } else {
                result += tag
            }
            remaining = markup[end...]
        }
        result += remaining
        return result
    }

    private static func endOfMarkup(_ markup: Substring) -> String.Index {
        let delimiters = [("<!--", "-->"), ("<![CDATA[", "]]>"), ("<?", "?>")]
        for (opening, closing) in delimiters where markup.hasPrefix(opening) {
            return markup.dropFirst(opening.count).range(of: closing)?.upperBound ?? markup.endIndex
        }
        let scalars = markup.unicodeScalars
        let declaration = markup.hasPrefix("<!")
        var quote: Unicode.Scalar?
        var inSubset = false
        var index = scalars.startIndex
        while index < scalars.endIndex {
            let scalar = scalars[index]
            if let delimiter = quote {
                if scalar == delimiter { quote = nil }
            } else if scalar == "\"" || scalar == "'" {
                quote = scalar
            } else if inSubset && scalar == "<" {
                index = endOfMarkup(markup[index...])
                continue
            } else if declaration && scalar == "[" {
                inSubset = true
            } else if declaration && scalar == "]" {
                inSubset = false
            } else if scalar == ">" && !inSubset {
                return scalars.index(after: index)
            }
            scalars.formIndex(after: &index)
        }
        return markup.endIndex
    }

    static func stripRowAndCellReferences(
        from archiveData: Data, partName: String = "xl/worksheets/sheet1.xml"
    ) throws -> Data {
        try rewriteArchive(archiveData, partName: partName) { bytes in
            guard let xml = String(data: bytes, encoding: .utf8) else {
                throw SheetError.invalidXML("Expected UTF-8 XML in \(partName)")
            }
            return Data(stripRowAndCellReferences(in: xml).utf8)
        }
    }
}
