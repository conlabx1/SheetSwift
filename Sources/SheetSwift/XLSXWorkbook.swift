// Copyright (c) 2026 Sooho Jang
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.
//
// SPDX-License-Identifier: MPL-2.0

import Foundation

/// A read-only XLSX workbook that streams worksheet rows on demand.
public final class XLSXWorkbook: @unchecked Sendable {
    /// The worksheet names in workbook order. Chart sheets are excluded.
    public let sheetNames: [String]
    /// The date system declared by the workbook.
    public let dateEpoch: XLSXDateEpoch
    /// The resource limits applied while reading.
    public let limits: SheetLimits

    private struct SharedFormula {
        let text: String
        let column: Int
        let row: Int
    }

    private struct FormulaTable {
        var masters: [String: SharedFormula] = [:]
        var totalBytes = 0
    }

    private enum DateFormat {
        case calendar, dateOrTime
    }

    private struct SheetContext {
        let strings: [String]
        let dateStyles: [Int: DateFormat]
        let epoch: XLSXDateEpoch
        let dataOnly: Bool
    }

    private static let maxColumns = 16_384
    private static let maxRows = 1_048_576
    private static let maxFormulaLength = 8_192
    private static let maxSharedFormulas = 16_384
    private static let maxTotalFormulaBytes = 16 * 1024 * 1024

    private let data: Data
    private let entries: [String: ZipEntry]
    private let sheetTargets: [String: String]
    private let metadataBudget: ZipBudget
    // Mutable caches below are only touched while holding cacheLock; this backs @unchecked Sendable.
    private let cacheLock = NSLock()
    private var cachedStrings: [String]?
    private var cachedDateStyles: [Int: DateFormat]?

    /// Opens the workbook at `url`.
    public convenience init(url: URL, limits: SheetLimits = .default) throws {
        let data: Data
        do {
            data = try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            throw SheetError.fileIOFailed(error.localizedDescription)
        }
        try self.init(data: data, limits: limits)
    }

    /// Opens a workbook from in-memory XLSX bytes.
    public init(data: Data, limits: SheetLimits = .default) throws {
        let entries = Dictionary(
            uniqueKeysWithValues: try ZipReader.readEntries(in: data, limits: limits).map { ($0.name, $0) })
        guard let workbookEntry = entries["xl/workbook.xml"] else {
            throw SheetError.sheetNotFound("Missing xl/workbook.xml")
        }
        let budget = ZipBudget(limits: limits)
        let extract = { (entry: ZipEntry) in
            try ZipReader.extract(
                entry, from: data, limits: limits,
                maxUncompressedBytes: limits.maxEntryUncompressedBytes, budget: budget)
        }
        let workbook = try XLSXWorkbook.parseWorkbook(extract(workbookEntry), maxDepth: limits.maxXMLDepth)
        let relationships =
            try entries["xl/_rels/workbook.xml.rels"].map {
                try XLSXWorkbook.worksheetRelationships(extract($0), maxDepth: limits.maxXMLDepth)
            } ?? [:]

        var names: [String] = []
        var targets: [String: String] = [:]
        for sheet in workbook.sheets {
            guard let path = relationships[sheet.id], entries[path] != nil, targets[sheet.name] == nil else { continue }
            names.append(sheet.name)
            targets[sheet.name] = path
        }

        self.data = data
        self.entries = entries
        self.limits = limits
        metadataBudget = budget
        dateEpoch = workbook.epoch
        sheetNames = names
        sheetTargets = targets
    }

    /// The used range end of a worksheet as 1-based `(columns, rows)`, read from its `<dimension>` element.
    ///
    /// Returns `nil` when the worksheet declares no dimension.
    public func dimension(of sheetName: String) throws -> (columns: Int, rows: Int)? {
        guard let path = sheetTargets[sheetName] else { throw SheetError.sheetNotFound(sheetName) }
        guard
            let reader = try openPart(
                path, maxBytes: limits.maxStreamedSheetBytes, budget: ZipBudget(remaining: metadataBudget.remaining)),
            try reader.next(["dimension", "sheetData"]) == "dimension",
            let ref = reader["ref"]
        else { return nil }
        return try Self.dimensionEnd(ref)
    }

    /// Reads every row of a worksheet into memory.
    public func rows(in sheetName: String, options: XLSXReadOptions = .init()) throws -> [[CellValue]] {
        var result: [[CellValue]] = []
        try forEachRow(in: sheetName, options: options) { row in
            result.append(row)
            return true
        }
        return result
    }

    /// Streams a worksheet row by row, starting at row 1. Missing rows are yielded as empty arrays.
    ///
    /// Return `false` from `body` to stop reading early.
    public func forEachRow(
        in sheetName: String, options: XLSXReadOptions = .init(), _ body: ([CellValue]) throws -> Bool
    ) throws {
        guard let path = sheetTargets[sheetName] else { throw SheetError.sheetNotFound(sheetName) }
        let rowLimit = options.rowLimit ?? .max
        guard rowLimit > 0 else { return }
        let context = try SheetContext(
            strings: sharedStrings(), dateStyles: dateStyles(), epoch: dateEpoch, dataOnly: options.dataOnly)
        guard let reader = try openSheetData(path) else { return }

        let sheetData = reader.scope
        var formulas = FormulaTable()
        var expected = 1
        var cellCount = 0
        var emitted = 0
        while try reader.next(["row"], in: sheetData) != nil {
            let number = try reader["r"].map { try Self.rowNumber($0) } ?? expected
            guard number >= expected else { throw SheetError.invalidXML("Row \(number) is out of order") }
            let gapRows = number - expected
            if gapRows > 0 {
                guard gapRows <= limits.maxCells - cellCount else {
                    throw SheetError.resourceLimitExceeded("Sheet exceeds \(limits.maxCells) cells")
                }
            }
            let cells = try readCells(
                reader, row: number, context: context, formulas: &formulas,
                remainingCells: limits.maxCells - cellCount - gapRows)
            for index in expected...number {
                let row = index == number ? cells : []
                cellCount += max(row.count, 1)
                guard cellCount <= limits.maxCells else {
                    throw SheetError.resourceLimitExceeded("Sheet exceeds \(limits.maxCells) cells")
                }
                emitted += 1
                let keepGoing = try body(row)
                guard keepGoing, emitted < rowLimit else { return }
            }
            expected = number + 1
        }
        _ = try reader.next([])
    }

    private func openPart(_ path: String, maxBytes: Int, budget: ZipBudget) throws -> XMLStreamReader? {
        guard let entry = entries[path] else { return nil }
        let stream = try ZipReader.openStream(
            for: entry, in: data, limits: limits, maxUncompressedBytes: maxBytes, budget: budget)
        return try XMLStreamReader(stream: stream, maxDepth: limits.maxXMLDepth)
    }

    private func openSheetData(_ path: String) throws -> XMLStreamReader? {
        let budget = ZipBudget(remaining: metadataBudget.remaining)
        guard let reader = try openPart(path, maxBytes: limits.maxStreamedSheetBytes, budget: budget) else {
            return nil
        }
        var name = try reader.next(["dimension", "sheetData"])
        if name == "dimension" {
            _ = try reader["ref"].map(Self.dimensionEnd)
            name = try reader.next(["sheetData"])
        }
        return name == nil ? nil : reader
    }

    private func sharedStrings() throws -> [String] {
        try cacheLock.withLock {
            if let cachedStrings { return cachedStrings }
            var strings: [String] = []
            if let reader = try openPart(
                "xl/sharedStrings.xml", maxBytes: limits.maxEntryUncompressedBytes, budget: metadataBudget)
            {
                while try reader.next(["si"]) != nil {
                    guard strings.count < limits.maxSharedStrings else {
                        throw SheetError.resourceLimitExceeded("More than \(limits.maxSharedStrings) shared strings")
                    }
                    try strings.append(Self.decodeEscapes(reader.richText()))
                }
            }
            cachedStrings = strings
            return strings
        }
    }

    private func dateStyles() throws -> [Int: DateFormat] {
        try cacheLock.withLock {
            if let cachedDateStyles { return cachedDateStyles }
            var styles: [Int: DateFormat] = [:]
            if let reader = try openPart(
                "xl/styles.xml", maxBytes: limits.maxEntryUncompressedBytes, budget: metadataBudget)
            {
                styles = try Self.parseDateStyles(reader)
            }
            cachedDateStyles = styles
            return styles
        }
    }

    private func readCells(
        _ reader: XMLStreamReader, row: Int, context: SheetContext, formulas: inout FormulaTable,
        remainingCells: Int
    ) throws -> [CellValue] {
        let rowScope = reader.scope
        var cells: [CellValue] = []
        while try reader.next(["c"], in: rowScope) != nil {
            let column = try reader["r"].map { try Self.cellPosition($0).column } ?? cells.count + 1
            guard column <= Self.maxColumns else {
                throw SheetError.resourceLimitExceeded("Sheet exceeds \(Self.maxColumns) columns")
            }
            guard column <= remainingCells else {
                throw SheetError.resourceLimitExceeded("Sheet exceeds \(limits.maxCells) cells")
            }
            guard column > cells.count else { throw SheetError.invalidXML("Cells out of order in row \(row)") }
            cells += repeatElement(CellValue.empty, count: column - cells.count - 1)
            try cells.append(readCell(reader, column: column, row: row, context: context, formulas: &formulas))
        }
        return cells
    }

    private func readCell(
        _ reader: XMLStreamReader, column: Int, row: Int, context: SheetContext,
        formulas: inout FormulaTable
    ) throws -> CellValue {
        let type = reader["t"] ?? "n"
        let style = reader["s"].flatMap { Int($0) } ?? 0
        let cell = reader.scope
        var raw = ""
        var inline: String?
        var formula: String?
        while let name = try reader.next(context.dataOnly ? ["v", "is"] : ["v", "is", "f"], in: cell) {
            switch name {
            case "v": raw = try reader.text()
            case "is": inline = try Self.decodeEscapes(reader.richText())
            default: formula = try Self.readFormula(reader, column: column, row: row, formulas: &formulas)
            }
        }
        if let formula, !formula.isEmpty { return .string("=" + formula) }
        guard !raw.isEmpty || inline != nil else { return .empty }
        switch type {
        case "s":
            guard let index = Int(raw), context.strings.indices.contains(index) else {
                throw SheetError.invalidXML("Invalid shared string index: \(raw)")
            }
            return .string(context.strings[index])
        case "inlineStr": return .string(inline ?? raw)
        case "b": return .bool(raw == "1" || raw == "true")
        case "d": return Self.isoDate(raw)
        case "str", "e": return .string(raw)
        default: return Self.number(raw, format: context.dateStyles[style], epoch: context.epoch)
        }
    }

    private static func readFormula(
        _ reader: XMLStreamReader, column: Int, row: Int, formulas: inout FormulaTable
    ) throws -> String? {
        let shared = reader["t"] == "shared"
        let index = reader["si"]
        let text = try reader.text(maxBytes: maxFormulaLength)
        let resolved: String?
        if shared, let index {
            if !text.isEmpty {
                guard formulas.masters.count < maxSharedFormulas else {
                    throw SheetError.resourceLimitExceeded("Sheet exceeds \(maxSharedFormulas) shared formulas")
                }
                formulas.masters[index] = SharedFormula(text: text, column: column, row: row)
                resolved = text
            } else if let master = formulas.masters[index] {
                resolved = shift(master.text, columns: column - master.column, rows: row - master.row)
            } else {
                resolved = nil
            }
        } else {
            resolved = text
        }
        guard let formula = resolved else { return nil }
        guard formula.utf8.count <= maxFormulaLength else {
            throw SheetError.resourceLimitExceeded("Expanded formula exceeds \(maxFormulaLength) bytes")
        }
        formulas.totalBytes += formula.utf8.count
        guard formulas.totalBytes <= maxTotalFormulaBytes else {
            throw SheetError.resourceLimitExceeded("Sheet exceeds \(maxTotalFormulaBytes) formula bytes")
        }
        return formula
    }

    private static func number(_ raw: String, format: DateFormat?, epoch: XLSXDateEpoch) -> CellValue {
        if let format, let serial = Double(raw), serial.isFinite {
            return CellValue.fromExcelSerial(serial, epoch: epoch, hasCalendarDate: format == .calendar)
        }
        if let value = Int(raw) { return .int(value) }
        if let value = Double(raw) { return .double(value) }
        return .string(raw)
    }

    private static func isoDate(_ raw: String) -> CellValue {
        var text = raw.contains("T") ? raw : raw + "T00:00:00"
        let time = text.split(separator: "T").last ?? ""
        if !(time.hasSuffix("Z") || time.contains("+") || time.contains("-")) { text += "Z" }
        return CellValue.parseISO8601(text).map(CellValue.date) ?? .string(raw)
    }

    private static func parseWorkbook(
        _ xml: Data, maxDepth: Int
    ) throws -> (epoch: XLSXDateEpoch, sheets: [(name: String, id: String)]) {
        let reader = try XMLStreamReader(data: xml, maxDepth: maxDepth)
        var epoch = XLSXDateEpoch.epoch1900
        var sheets: [(name: String, id: String)] = []
        while let name = try reader.next(["workbookPr", "sheet"]) {
            if name == "workbookPr" {
                epoch = ["1", "true"].contains(reader["date1904"]) ? .epoch1904 : .epoch1900
            } else if let sheetName = reader["name"], let id = reader["r:id"] {
                sheets.append((sheetName, id))
            }
        }
        return (epoch, sheets)
    }

    private static func worksheetRelationships(_ xml: Data, maxDepth: Int) throws -> [String: String] {
        let reader = try XMLStreamReader(data: xml, maxDepth: maxDepth)
        var targets: [String: String] = [:]
        while try reader.next(["Relationship"]) != nil {
            guard reader["Type"]?.hasSuffix("/worksheet") == true, reader["TargetMode"] != "External",
                let id = reader["Id"], let target = reader["Target"]
            else { continue }
            guard let path = resolvePath(target) else { throw SheetError.unsafePath(target) }
            targets[id] = path
        }
        return targets
    }

    static func resolvePath(_ target: String) -> String? {
        guard !target.contains("\\"), !target.contains("\0") else { return nil }
        let parts = target.split(separator: "/").map(String.init).filter { $0 != "." }
        guard !parts.isEmpty, !parts.contains("..") else { return nil }
        return ((target.hasPrefix("/") ? [] : ["xl"]) + parts).joined(separator: "/")
    }

    private static func parseDateStyles(_ reader: XMLStreamReader) throws -> [Int: DateFormat] {
        var formats: [Int: String] = [:]
        while let name = try reader.next(["numFmt", "cellXfs"]) {
            guard name == "cellXfs" else {
                if let id = reader["numFmtId"].flatMap({ Int($0) }), let code = reader["formatCode"] {
                    formats[id] = code
                }
                continue
            }
            let xfs = reader.scope
            var styles: [Int: DateFormat] = [:]
            var index = 0
            while try reader.next(["xf"], in: xfs) != nil {
                let id = reader["numFmtId"].flatMap { Int($0) } ?? 0
                if let code = formats[id] {
                    styles[index] = dateFormat(code)
                } else {
                    styles[index] = builtInDateFormat(id)
                }
                index += 1
            }
            return styles
        }
        return [:]
    }

    private static func builtInDateFormat(_ id: Int) -> DateFormat? {
        switch id {
        case 14...17, 22, 27...31, 36, 50...51, 54, 57...58: .calendar
        case 18...21, 32...35, 45...47, 52...53, 55...56: .dateOrTime
        default: nil
        }
    }

    private static func dateFormat(_ code: String) -> DateFormat? {
        var quoted = false
        var bracketed = false
        var skipNext = false
        var format: DateFormat?
        for char in code.lowercased() {
            if skipNext {
                skipNext = false
            } else if quoted {
                quoted = char != "\""
            } else if bracketed {
                bracketed = char != "]"
            } else if char == "\"" {
                quoted = true
            } else if char == "[" {
                bracketed = true
            } else if char == "\\" || char == "_" || char == "*" {
                skipNext = true
            } else if char == "y" || char == "d" {
                return .calendar
            } else if "mhs".contains(char) {
                format = .dateOrTime
            }
        }
        return format
    }

    static func decodeEscapes(_ text: String) -> String {
        guard text.contains("_x") else { return text }
        let units = Array(text.utf16)
        var output: [UInt16] = []
        var index = 0
        while index < units.count {
            if let unit = escapedUnit(units, at: index) {
                output.append(unit)
                index += 7
            } else {
                output.append(units[index])
                index += 1
            }
        }
        return String(decoding: output, as: UTF16.self)
    }

    private static func escapedUnit(_ units: [UInt16], at index: Int) -> UInt16? {
        guard index + 6 < units.count, units[index] == 0x5F, units[index + 1] == 0x78, units[index + 6] == 0x5F
        else { return nil }
        let hex = String(decoding: units[index + 2..<index + 6], as: UTF16.self)
        guard hex.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        return UInt16(hex, radix: 16)
    }

    static func shift(_ formula: String, columns: Int, rows: Int) -> String {
        let chars = Array(formula)
        var output = ""
        var index = 0
        while index < chars.count {
            if chars[index] == "\"" || chars[index] == "'" {
                let end = literalEnd(chars, from: index)
                output += String(chars[index..<end])
                index = end
            } else if let ref = shiftedReference(chars, at: index, columns: columns, rows: rows) {
                output += ref.text
                index = ref.end
            } else {
                output.append(chars[index])
                index += 1
            }
        }
        return output
    }

    private static func literalEnd(_ chars: [Character], from start: Int) -> Int {
        let quote = chars[start]
        var index = start + 1
        while index < chars.count {
            if chars[index] != quote {
                index += 1
            } else if index + 1 < chars.count, chars[index + 1] == quote {
                index += 2
            } else {
                return index + 1
            }
        }
        return chars.count
    }

    private static func shiftedReference(
        _ chars: [Character], at start: Int, columns: Int, rows: Int
    ) -> (text: String, end: Int)? {
        guard start == 0 || !isNameChar(chars[start - 1]) else { return nil }
        var index = start
        let absoluteColumn = chars[index] == "$"
        if absoluteColumn { index += 1 }
        let columnStart = index
        while index < chars.count, chars[index].isASCII, chars[index].isLetter { index += 1 }
        guard let column = columnNumber(String(chars[columnStart..<index])) else { return nil }
        let absoluteRow = index < chars.count && chars[index] == "$"
        if absoluteRow { index += 1 }
        let rowStart = index
        while index < chars.count, chars[index].isASCII, chars[index].isNumber { index += 1 }
        guard index - rowStart <= 7, let row = Int(String(chars[rowStart..<index])), row >= 1,
            index == chars.count || !(isNameChar(chars[index]) || chars[index] == "(")
        else { return nil }
        let newColumn = absoluteColumn ? column : column + columns
        let newRow = absoluteRow ? row : row + rows
        guard (1...maxColumns).contains(newColumn), (1...maxRows).contains(newRow) else { return ("#REF!", index) }
        let text =
            (absoluteColumn ? "$" : "") + CellCoordinate.columnLetters(newColumn) + (absoluteRow ? "$" : "")
            + String(newRow)
        return (text, index)
    }

    private static func isNameChar(_ char: Character) -> Bool {
        char.isLetter || char.isNumber || char == "_" || char == "."
    }

    private static func columnNumber(_ letters: String) -> Int? {
        guard (1...3).contains(letters.count), letters.allSatisfy({ $0.isASCII && $0.isLetter }) else { return nil }
        let number = letters.uppercased().unicodeScalars.reduce(0) { $0 * 26 + Int($1.value) - 64 }
        return number <= maxColumns ? number : nil
    }

    private static func cellPosition(_ ref: String) throws -> (column: Int, row: Int) {
        let letters = ref.prefix { $0.isASCII && $0.isLetter }
        let digits = ref.dropFirst(letters.count)
        guard let column = columnNumber(String(letters)), digits.allSatisfy({ $0.isASCII && $0.isNumber }),
            let row = Int(digits), (1...maxRows).contains(row)
        else { throw SheetError.invalidCellReference(ref) }
        return (column, row)
    }

    private static func rowNumber(_ text: String) throws -> Int {
        guard let row = Int(text), (1...maxRows).contains(row) else { throw SheetError.invalidCellReference(text) }
        return row
    }

    private static func dimensionEnd(_ ref: String) throws -> (columns: Int, rows: Int) {
        let end = try cellPosition(ref.split(separator: ":").last.map(String.init) ?? ref)
        return (end.column, end.row)
    }
}
