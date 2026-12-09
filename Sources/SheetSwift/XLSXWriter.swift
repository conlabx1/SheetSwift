// Copyright (c) 2026 Sooho Jang
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.
//
// SPDX-License-Identifier: MPL-2.0

import Foundation

private let xmlHeader = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"
private let mainNS = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
private let officeRel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
private let maxColumns = 16_384
private let maxRows = 1_048_576

func xlSafe(_ string: String) -> String {
    String(
        string.unicodeScalars.filter { scalar in
            let validControl = scalar.value >= 0x20 || scalar == "\t" || scalar == "\r" || scalar == "\n"
            let nonCharacter = (0xFDD0...0xFDEF).contains(scalar.value) || (scalar.value & 0xFFFE) == 0xFFFE
            return validControl && !nonCharacter
        })
}

func escapeXML(_ string: String, attribute: Bool = false) -> String {
    var output = ""
    output.reserveCapacity(string.utf8.count)
    for scalar in string.unicodeScalars {
        switch scalar {
        case "&": output += "&amp;"
        case "<": output += "&lt;"
        case ">": output += "&gt;"
        case "\"" where attribute: output += "&quot;"
        case "\n" where attribute: output += "&#10;"
        case "\t" where attribute: output += "&#9;"
        case "\r": output += "&#13;"
        default: output.unicodeScalars.append(scalar)
        }
    }
    return output
}

func columnIndex(of a1: String) -> Int? {
    let letters = a1.prefix { ("A"..."Z").contains($0) }
    guard (1...3).contains(letters.count) else { return nil }
    let column = letters.unicodeScalars.reduce(0) { $0 * 26 + Int($1.value) - 64 }
    return column <= maxColumns ? column : nil
}

func rowNumber(of a1: String) -> Int? {
    let digits = a1.drop { ("A"..."Z").contains($0) }
    guard digits.allSatisfy({ ("0"..."9").contains($0) }), let row = Int(digits), (1...maxRows).contains(row)
    else { return nil }
    return row
}

func isValidCellRef(_ ref: String) -> Bool {
    ref.range(of: "^[A-Z]+[1-9][0-9]*$", options: .regularExpression) != nil
        && columnIndex(of: ref) != nil && rowNumber(of: ref) != nil
}

func isValidRangeRef(_ ref: String) -> Bool {
    let parts = ref.split(separator: ":", omittingEmptySubsequences: false)
    return parts.count == 2 && parts.allSatisfy { isValidCellRef(String($0)) }
}

func cellText(_ string: String) -> String {
    String(String.UnicodeScalarView(xlSafe(string).unicodeScalars.prefix(32_767)))
}

func textElement(_ text: String) -> String {
    let preserve = text.first?.isWhitespace == true || text.last?.isWhitespace == true
    return "<t\(preserve ? " xml:space=\"preserve\"" : "")>\(escapeXML(text))</t>"
}

struct UniqueList {
    private(set) var items: [String] = []
    private var indices: [String: Int] = [:]

    mutating func add(_ item: String) -> Int {
        if let index = indices[item] { return index }
        indices[item] = items.count
        items.append(item)
        return items.count - 1
    }
}

struct StyleTable {
    private let dateFormat: String
    private let timeFormat: String
    private var fonts = UniqueList()
    private var fills = UniqueList()
    private var numFmts = UniqueList()
    private var xfs = UniqueList()
    private var cache: [CellStyle: Int] = [:]

    init(options: XLSXWriteOptions) {
        dateFormat = options.defaultDateFormat
        timeFormat = options.defaultTimeFormat
        _ = fills.add("<fill><patternFill patternType=\"none\"/></fill>")
        _ = fills.add("<fill><patternFill patternType=\"gray125\"/></fill>")
        _ = styleIndex(for: CellStyle())
    }

    mutating func styleID(for style: CellStyle?, value: CellValue) -> Int? {
        let format: String? = switch value {
        case .date: dateFormat
        case .time: timeFormat
        default: nil
        }
        guard var effective = style ?? (format == nil ? nil : CellStyle()) else { return nil }
        if effective.numberFormat == nil { effective.numberFormat = format }
        return styleIndex(for: effective)
    }

    mutating func styleIndex(for style: CellStyle) -> Int {
        if let index = cache[style] { return index }
        let index = xfs.add(xfXML(style))
        cache[style] = index
        return index
    }

    func xmlString() -> String {
        let formats = numFmts.items.enumerated().map {
            "<numFmt numFmtId=\"\(164 + $0.offset)\" formatCode=\"\(escapeXML(xlSafe($0.element), attribute: true))\"/>"
        }
        let numFmtXML = formats.isEmpty ? "" : "<numFmts count=\"\(formats.count)\">\(formats.joined())</numFmts>"
        let borders = "<borders count=\"1\"><border><left/><right/><top/><bottom/><diagonal/></border></borders>"
        let baseXf = "<cellStyleXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellStyleXfs>"
        let cellStyles = "<cellStyles count=\"1\"><cellStyle name=\"Normal\" xfId=\"0\" builtinId=\"0\"/></cellStyles>"
        return xmlHeader + "<styleSheet xmlns=\"\(mainNS)\">" + numFmtXML + list("fonts", fonts) + list("fills", fills)
            + borders + baseXf + list("cellXfs", xfs) + cellStyles + "</styleSheet>"
    }

    private func list(_ tag: String, _ list: UniqueList) -> String {
        "<\(tag) count=\"\(list.items.count)\">\(list.items.joined())</\(tag)>"
    }

    private mutating func xfXML(_ style: CellStyle) -> String {
        let font = fonts.add(fontXML(style))
        var fill = 0
        if let rgb = CellStyle.argbHex(style.fillColor) {
            fill = fills.add("<fill><patternFill patternType=\"solid\"><fgColor rgb=\"\(rgb)\"/><bgColor indexed=\"64\"/></patternFill></fill>")
        }
        let numFmt = style.numberFormat.map { 164 + numFmts.add($0) } ?? 0
        var attrs = "numFmtId=\"\(numFmt)\" fontId=\"\(font)\" fillId=\"\(fill)\" borderId=\"0\" xfId=\"0\""
        if numFmt > 0 { attrs += " applyNumberFormat=\"1\"" }
        if font > 0 { attrs += " applyFont=\"1\"" }
        if fill > 0 { attrs += " applyFill=\"1\"" }
        guard style.horizontalAlignment != nil || style.verticalAlignment != nil else { return "<xf \(attrs)/>" }
        let horizontal = style.horizontalAlignment.map { " horizontal=\"\($0.rawValue)\"" } ?? ""
        let vertical = style.verticalAlignment.map { " vertical=\"\($0.rawValue)\"" } ?? ""
        return "<xf \(attrs) applyAlignment=\"1\"><alignment\(horizontal)\(vertical)/></xf>"
    }

    private func fontXML(_ style: CellStyle) -> String {
        let bold = style.bold ? "<b/>" : ""
        let italic = style.italic ? "<i/>" : ""
        let underline = style.underline ? "<u/>" : ""
        let color = CellStyle.argbHex(style.fontColor).map { "<color rgb=\"\($0)\"/>" } ?? ""
        return "<font>\(bold)\(italic)\(underline)<sz val=\"11\"/>\(color)<name val=\"Calibri\"/><family val=\"2\"/></font>"
    }
}

struct SharedStringTable {
    private var unique = UniqueList()
    private var references = 0

    mutating func index(of string: String) -> Int {
        references += 1
        return unique.add(cellText(string))
    }

    func xmlData() -> Data {
        let items = unique.items.map { "<si>\(textElement($0))</si>" }.joined()
        let count = "count=\"\(references)\" uniqueCount=\"\(unique.items.count)\""
        return Data((xmlHeader + "<sst xmlns=\"\(mainNS)\" \(count)>\(items)</sst>").utf8)
    }
}

func cellXML(
    reference: String, value: CellValue, styleID: Int?, epoch: XLSXDateEpoch,
    sharedStrings: inout SharedStringTable?
) -> String? {
    let open = "<c r=\"\(reference)\"" + (styleID.map { " s=\"\($0)\"" } ?? "")
    func number(_ value: Double) -> String {
        value.isFinite ? "\(open) t=\"n\"><v>\(value)</v></c>" : open + "/>"
    }
    switch value {
    case .empty:
        return styleID == nil ? nil : open + "/>"
    case .string(let text):
        if let index = sharedStrings?.index(of: text) { return "\(open) t=\"s\"><v>\(index)</v></c>" }
        return "\(open) t=\"inlineStr\"><is>\(textElement(cellText(text)))</is></c>"
    case .int(let value): return "\(open) t=\"n\"><v>\(value)</v></c>"
    case .double(let value): return number(value)
    case .bool(let value): return "\(open) t=\"b\"><v>\(value ? 1 : 0)</v></c>"
    case .date(let date): return number(CellValue.toExcelSerial(date, epoch: epoch))
    case .time(let seconds): return number(CellValue.toExcelTimeSerial(seconds))
    }
}

func rowXML(
    _ row: Int, _ cells: [CellValue], styles: inout StyleTable, sharedStrings: inout SharedStringTable?,
    epoch: XLSXDateEpoch, style: (Int) -> CellStyle?
) throws -> String? {
    guard row <= maxRows else { throw SheetError.resourceLimitExceeded("More than \(maxRows) rows") }
    guard cells.count <= maxColumns else { throw SheetError.resourceLimitExceeded("More than \(maxColumns) columns") }
    var xml = ""
    for (column, value) in cells.enumerated() {
        let reference = CellCoordinate.columnLetters(column + 1) + String(row)
        let id = styles.styleID(for: style(column), value: value)
        xml += cellXML(reference: reference, value: value, styleID: id, epoch: epoch, sharedStrings: &sharedStrings) ?? ""
    }
    return xml.isEmpty ? nil : "<row r=\"\(row)\">\(xml)</row>"
}

struct WrittenSheet {
    let name: String
    var filter: String?
}

func checkSheetName(_ name: String, existing: [String]) throws {
    guard !name.isEmpty, name.utf16.count <= 31, xlSafe(name) == name,
        name.rangeOfCharacter(from: CharacterSet(charactersIn: "[]:*?/\\")) == nil,
        !name.hasPrefix("'"), !name.hasSuffix("'"),
        !existing.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame })
    else { throw SheetError.invalidXML("Invalid or duplicate sheet name: \(name)") }
}

func worksheetHead(dimension: String? = nil, freeze: String?, columnWidths: [Int]) -> String {
    let dimXML = dimension.map { "<dimension ref=\"\($0)\"/>" } ?? ""
    let cols = columnWidths.prefix(maxColumns).enumerated().filter { $0.element > 0 }.map {
        "<col min=\"\($0.offset + 1)\" max=\"\($0.offset + 1)\" width=\"\(min($0.element, 255))\" customWidth=\"1\"/>"
    }
    let colsXML = cols.isEmpty ? "" : "<cols>\(cols.joined())</cols>"
    return xmlHeader + "<worksheet xmlns=\"\(mainNS)\" xmlns:r=\"\(officeRel)\">" + dimXML + sheetViewsXML(freeze: freeze)
        + colsXML + "<sheetData>"
}

func sheetViewsXML(freeze ref: String?) -> String {
    guard let ref, let column = columnIndex(of: ref), let row = rowNumber(of: ref), column > 1 || row > 1 else { return "" }
    let pane = column > 1 && row > 1 ? "bottomRight" : row > 1 ? "bottomLeft" : "topRight"
    let x = column > 1 ? " xSplit=\"\(column - 1)\"" : ""
    let y = row > 1 ? " ySplit=\"\(row - 1)\"" : ""
    return "<sheetViews><sheetView workbookViewId=\"0\"><pane\(x)\(y) topLeftCell=\"\(ref)\" activePane=\"\(pane)\""
        + " state=\"frozen\"/></sheetView></sheetViews>"
}

func filterRange(columns: Int, rows: Int) -> String? {
    guard columns > 0, rows > 0 else { return nil }
    return "A1:" + CellCoordinate.columnLetters(columns) + String(rows)
}

func absoluteRange(_ range: String) -> String {
    range.split(separator: ":").map { part in
        let letters = part.prefix { $0.isLetter }
        return "$\(letters)$\(part.dropFirst(letters.count))"
    }.joined(separator: ":")
}

func relsXML(_ items: [(String, String)], external: Bool = false) -> String {
    let mode = external ? " TargetMode=\"External\"" : ""
    let body = items.enumerated().map {
        "<Relationship Id=\"rId\($0.offset + 1)\" Type=\"\($0.element.0)\" Target=\"\(escapeXML($0.element.1, attribute: true))\"\(mode)/>"
    }.joined()
    return xmlHeader + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">\(body)</Relationships>"
}

func buildWorkbookXML(_ sheets: [WrittenSheet], options: XLSXWriteOptions) -> String {
    let properties = options.dateEpoch == .epoch1904 ? "<workbookPr date1904=\"1\"/>" : ""
    let list = sheets.enumerated().map {
        "<sheet name=\"\(escapeXML($0.element.name, attribute: true))\" sheetId=\"\($0.offset + 1)\" r:id=\"rId\($0.offset + 1)\"/>"
    }.joined()
    let names = sheets.enumerated().compactMap { index, sheet in
        sheet.filter.map {
            let target = "'\(sheet.name.replacingOccurrences(of: "'", with: "''"))'!\(absoluteRange($0))"
            return "<definedName name=\"_xlnm._FilterDatabase\" localSheetId=\"\(index)\" hidden=\"1\">\(escapeXML(target))</definedName>"
        }
    }.joined()
    let defined = names.isEmpty ? "" : "<definedNames>\(names)</definedNames>"
    return xmlHeader + "<workbook xmlns=\"\(mainNS)\" xmlns:r=\"\(officeRel)\">\(properties)<sheets>\(list)</sheets>\(defined)</workbook>"
}

func buildWorkbookRels(sheetCount: Int, sharedStrings: Bool) -> String {
    var items = (1...sheetCount).map { ("\(officeRel)/worksheet", "worksheets/sheet\($0).xml") }
    items.append(("\(officeRel)/styles", "styles.xml"))
    if sharedStrings { items.append(("\(officeRel)/sharedStrings", "sharedStrings.xml")) }
    return relsXML(items)
}

func buildContentTypes(sheetCount: Int, sharedStrings: Bool) -> String {
    let main = "application/vnd.openxmlformats-officedocument.spreadsheetml"
    var overrides = [
        ("/xl/workbook.xml", "\(main).sheet.main+xml"), ("/xl/styles.xml", "\(main).styles+xml"),
        ("/docProps/core.xml", "application/vnd.openxmlformats-package.core-properties+xml"),
        ("/docProps/app.xml", "application/vnd.openxmlformats-officedocument.extended-properties+xml"),
    ]
    overrides += (1...sheetCount).map { ("/xl/worksheets/sheet\($0).xml", "\(main).worksheet+xml") }
    if sharedStrings { overrides.append(("/xl/sharedStrings.xml", "\(main).sharedStrings+xml")) }
    let defaults = "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>"
        + "<Default Extension=\"xml\" ContentType=\"application/xml\"/>"
    let body = overrides.map { "<Override PartName=\"\($0.0)\" ContentType=\"\($0.1)\"/>" }.joined()
    return xmlHeader + "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">\(defaults)\(body)</Types>"
}

func buildRootRels() -> String {
    relsXML([
        ("\(officeRel)/officeDocument", "xl/workbook.xml"),
        ("http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties", "docProps/core.xml"),
        ("\(officeRel)/extended-properties", "docProps/app.xml"),
    ])
}

func buildCoreProps(_ options: XLSXWriteOptions) -> String {
    xmlHeader + "<cp:coreProperties xmlns:cp=\"http://schemas.openxmlformats.org/package/2006/metadata/core-properties\""
        + " xmlns:dc=\"http://purl.org/dc/elements/1.1/\" xmlns:dcterms=\"http://purl.org/dc/terms/\""
        + " xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\"><dc:creator>\(escapeXML(xlSafe(options.creator)))</dc:creator>"
        + "<dcterms:created xsi:type=\"dcterms:W3CDTF\">\(CellValue.formatISO8601(options.createdAt))</dcterms:created>"
        + "</cp:coreProperties>"
}

func buildAppProps() -> String {
    xmlHeader + "<Properties xmlns=\"http://schemas.openxmlformats.org/officeDocument/2006/extended-properties\">"
        + "<Application>SheetSwift</Application></Properties>"
}

func writeWorkbookParts(
    _ sheets: [WrittenSheet], styles: StyleTable, sharedStrings: SharedStringTable?, options: XLSXWriteOptions,
    to zip: ZipStreamWriter
) throws {
    guard !sheets.isEmpty else { throw SheetError.invalidXML("A workbook needs at least one sheet") }
    if let sharedStrings { try zip.addEntry(named: "xl/sharedStrings.xml", data: sharedStrings.xmlData()) }
    let hasStrings = sharedStrings != nil
    let parts = [
        ("xl/styles.xml", styles.xmlString()),
        ("xl/workbook.xml", buildWorkbookXML(sheets, options: options)),
        ("xl/_rels/workbook.xml.rels", buildWorkbookRels(sheetCount: sheets.count, sharedStrings: hasStrings)),
        ("[Content_Types].xml", buildContentTypes(sheetCount: sheets.count, sharedStrings: hasStrings)),
        ("docProps/core.xml", buildCoreProps(options)),
        ("docProps/app.xml", buildAppProps()),
        ("_rels/.rels", buildRootRels()),
    ]
    for (name, xml) in parts { try zip.addEntry(named: name, data: Data(xml.utf8)) }
}

/// Builds complete XLSX workbooks from in-memory sheets.
public enum XLSXWriter {
    /// Builds an XLSX workbook and returns its bytes.
    public static func build(_ sheets: [XLSXSheet], options: XLSXWriteOptions = .init()) throws -> Data {
        let zip = ZipStreamWriter()
        var styles = StyleTable(options: options)
        var sharedStrings: SharedStringTable? = options.stringStorage == .sharedStrings ? SharedStringTable() : nil
        var written: [WrittenSheet] = []
        for (index, sheet) in sheets.enumerated() {
            try checkSheetName(sheet.name, existing: written.map(\.name))
            let part = try sheetParts(sheet, styles: &styles, sharedStrings: &sharedStrings, epoch: options.dateEpoch)
            try zip.addEntry(named: "xl/worksheets/sheet\(index + 1).xml", data: Data(part.xml.utf8))
            if let rels = part.rels {
                try zip.addEntry(named: "xl/worksheets/_rels/sheet\(index + 1).xml.rels", data: Data(rels.utf8))
            }
            written.append(WrittenSheet(name: sheet.name, filter: part.filter))
        }
        try writeWorkbookParts(written, styles: styles, sharedStrings: sharedStrings, options: options, to: zip)
        return try zip.finish() ?? Data()
    }

    /// Builds an XLSX workbook and atomically writes it to `url`.
    public static func write(_ sheets: [XLSXSheet], to url: URL, options: XLSXWriteOptions = .init()) throws {
        try AtomicFile.write(build(sheets, options: options), to: url)
    }

    private static func sheetParts(
        _ sheet: XLSXSheet, styles: inout StyleTable, sharedStrings: inout SharedStringTable?, epoch: XLSXDateEpoch
    ) throws -> (xml: String, rels: String?, filter: String?) {
        if let ref = sheet.freezeCell, !isValidCellRef(ref) { throw SheetError.invalidCellReference(ref) }
        let offset = sheet.headers.isEmpty ? 0 : 1
        let columns = max(sheet.headers.count, sheet.rows.map(\.count).max() ?? 0)
        let dimension = filterRange(columns: columns, rows: offset + sheet.rows.count)
        var xml = worksheetHead(dimension: dimension, freeze: sheet.freezeCell ?? (sheet.freezeTopRow ? "A2" : nil), columnWidths: sheet.columnWidths)
        if offset == 1 {
            xml += try rowXML(1, sheet.headers.map(CellValue.string), styles: &styles, sharedStrings: &sharedStrings, epoch: epoch) {
                sheet.cellStyles[CellCoordinate(column: $0 + 1, row: 1)] ?? sheet.headerStyle
            } ?? ""
        }
        for (index, cells) in sheet.rows.enumerated() {
            let row = index + 1 + offset
            xml += try rowXML(row, cells, styles: &styles, sharedStrings: &sharedStrings, epoch: epoch) {
                sheet.cellStyles[CellCoordinate(column: $0 + 1, row: row)]
            } ?? ""
        }
        let filter = sheet.autoFilter ? dimension : nil
        xml += "</sheetData>" + (filter.map { "<autoFilter ref=\"\($0)\"/>" } ?? "")
        xml += try mergesXML(sheet.merges) + validationXML(sheet.listValidation)
        let links = try hyperlinksXML(sheet.hyperlinks)
        return (xml + links.xml + "</worksheet>", links.rels, filter)
    }

    private static func mergesXML(_ merges: [String]) throws -> String {
        guard !merges.isEmpty else { return "" }
        if let bad = merges.first(where: { !isValidRangeRef($0) }) { throw SheetError.invalidCellReference(bad) }
        return "<mergeCells count=\"\(merges.count)\">" + merges.map { "<mergeCell ref=\"\($0)\"/>" }.joined() + "</mergeCells>"
    }

    private static func validationXML(_ validation: ListValidation?) throws -> String {
        guard let validation else { return "" }
        guard isValidRangeRef(validation.range) || isValidCellRef(validation.range) else {
            throw SheetError.invalidCellReference(validation.range)
        }
        let title = validation.promptTitle.isEmpty ? "" : " promptTitle=\"\(escapeXML(xlSafe(validation.promptTitle), attribute: true))\""
        let prompt = validation.prompt.isEmpty ? "" : " prompt=\"\(escapeXML(xlSafe(validation.prompt), attribute: true))\""
        return "<dataValidations count=\"1\"><dataValidation type=\"list\" allowBlank=\"1\" showInputMessage=\"1\""
            + " showErrorMessage=\"1\" sqref=\"\(validation.range)\"\(title)\(prompt)>"
            + "<formula1>\(escapeXML(xlSafe(validation.formula)))</formula1></dataValidation></dataValidations>"
    }

    private static func hyperlinksXML(_ links: [String: URL]) throws -> (xml: String, rels: String?) {
        let sorted = links.sorted { $0.key < $1.key }
        guard !sorted.isEmpty else { return ("", nil) }
        for (ref, url) in sorted {
            guard isValidCellRef(ref) else { throw SheetError.invalidCellReference(ref) }
            guard ["http", "https"].contains(url.scheme?.lowercased()), url.host != nil, url.user == nil, url.password == nil
            else { throw SheetError.invalidXML("Unsupported hyperlink URL: \(url.absoluteString)") }
        }
        let xml = sorted.enumerated().map { "<hyperlink ref=\"\($0.element.key)\" r:id=\"rId\($0.offset + 1)\"/>" }.joined()
        let rels = relsXML(sorted.map { ("\(officeRel)/hyperlink", $0.value.absoluteString) }, external: true)
        return ("<hyperlinks>\(xml)</hyperlinks>", rels)
    }
}

/// Writes an XLSX workbook row by row to disk without holding rows in memory.
///
/// Call ``beginSheet(name:headers:headerStyle:columnWidths:freezeTopRow:autoFilter:)``, then ``writeRow(_:styles:)``
/// for each row, and finally ``finish()``. The file appears at the destination only after ``finish()`` succeeds.
public final class XLSXStreamWriter {
    private struct OpenSheet {
        let autoFilter: Bool
        var row = 0
        var columns = 0
        var bytes = 0
    }

    private let options: XLSXWriteOptions
    private let limits: SheetLimits
    private var zip: ZipStreamWriter?
    private var styleTable: StyleTable
    private var sharedStrings: SharedStringTable?
    private var sheets: [WrittenSheet] = []
    private var open: OpenSheet?

    /// Creates a writer that streams a workbook to `url`.
    public init(
        to url: URL, options: XLSXWriteOptions = .init(stringStorage: .inlineStrings), limits: SheetLimits = .default
    ) throws {
        zip = try ZipStreamWriter(to: url, limits: limits)
        self.options = options
        self.limits = limits
        styleTable = StyleTable(options: options)
        sharedStrings = options.stringStorage == .sharedStrings ? SharedStringTable() : nil
    }

    deinit {
        close()
    }

    /// Starts a new worksheet, ending the current one first if needed.
    public func beginSheet(
        name: String, headers: [String] = [], headerStyle: CellStyle? = nil, columnWidths: [Int] = [],
        freezeTopRow: Bool = false, autoFilter: Bool = false
    ) throws {
        let zip = try requireZip()
        if open != nil { try endSheet() }
        try checkSheetName(name, existing: sheets.map(\.name))
        try zip.beginEntry(named: "xl/worksheets/sheet\(sheets.count + 1).xml")
        sheets.append(WrittenSheet(name: name, filter: nil))
        open = OpenSheet(autoFilter: autoFilter)
        try emit(worksheetHead(freeze: freezeTopRow ? "A2" : nil, columnWidths: columnWidths))
        if !headers.isEmpty { try appendRow(headers.map(CellValue.string)) { _ in headerStyle } }
    }

    /// Appends the next row to the current worksheet.
    ///
    /// - Parameter styles: Cell styles keyed by 0-based column index, matching `cells[column]`.
    public func writeRow(_ cells: [CellValue], styles: [Int: CellStyle] = [:]) throws {
        _ = try requireZip()
        try appendRow(cells) { styles[$0] }
    }

    /// Ends the current worksheet.
    public func endSheet() throws {
        let zip = try requireZip()
        guard let sheet = open else { throw SheetError.invalidXML("No open sheet to end") }
        let filter = sheet.autoFilter ? filterRange(columns: sheet.columns, rows: sheet.row) : nil
        try emit("</sheetData>" + (filter.map { "<autoFilter ref=\"\($0)\"/>" } ?? "") + "</worksheet>")
        try zip.endEntry()
        sheets[sheets.count - 1].filter = filter
        open = nil
    }

    /// Ends any open worksheet, writes the workbook parts, and commits the file.
    public func finish() throws {
        let zip = try requireZip()
        if open != nil { try endSheet() }
        try writeWorkbookParts(sheets, styles: styleTable, sharedStrings: sharedStrings, options: options, to: zip)
        try zip.finish()
        self.zip = nil
    }

    /// Discards an unfinished file and releases its resources. Safe to call more than once.
    public func close() {
        zip?.close()
        zip = nil
        open = nil
    }

    private func requireZip() throws -> ZipStreamWriter {
        guard let zip else { throw SheetError.fileIOFailed("XLSX stream writer is finished or closed") }
        return zip
    }

    private func appendRow(_ cells: [CellValue], style: (Int) -> CellStyle?) throws {
        guard var sheet = open else { throw SheetError.invalidXML("No open sheet; call beginSheet(name:) first") }
        sheet.row += 1
        sheet.columns = max(sheet.columns, cells.count)
        let xml = try rowXML(
            sheet.row, cells, styles: &styleTable, sharedStrings: &sharedStrings, epoch: options.dateEpoch, style: style)
        open = sheet
        if let xml { try emit(xml) }
    }

    private func emit(_ xml: String) throws {
        guard let zip, var sheet = open else { throw SheetError.invalidXML("No open sheet; call beginSheet(name:) first") }
        let data = Data(xml.utf8)
        sheet.bytes += data.count
        guard sheet.bytes <= limits.maxStreamedSheetBytes else {
            throw SheetError.resourceLimitExceeded("Sheet exceeds \(limits.maxStreamedSheetBytes) bytes")
        }
        open = sheet
        try zip.write(data)
    }
}
