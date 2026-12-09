// Copyright (c) 2026 Sooho Jang
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.
//
// SPDX-License-Identifier: MPL-2.0

import Foundation

/// Horizontal text alignment within a cell.
public enum HorizontalAlignment: String, Equatable, Hashable, Sendable {
    case left, center, right, justify
}

/// Vertical text alignment within a cell.
public enum VerticalAlignment: String, Equatable, Hashable, Sendable {
    case top, center, bottom
}

/// A 1-based cell position.
public struct CellCoordinate: Equatable, Hashable, Sendable {
    /// The 1-based column index, where `1` is column `A`.
    public let column: Int
    /// The 1-based row index.
    public let row: Int

    /// Creates a coordinate from 1-based column and row indexes.
    public init(column: Int, row: Int) {
        self.column = column
        self.row = row
    }

    /// The A1-style reference, such as `B3`.
    public var a1: String {
        Self.columnLetters(column) + String(row)
    }

    static func columnLetters(_ column: Int) -> String {
        var letters = ""
        var n = column
        while n > 0 {
            let r = (n - 1) % 26
            letters = String(UnicodeScalar(UInt8(65 + r))) + letters
            n = (n - 1) / 26
        }
        return letters
    }
}

/// Visual formatting for a cell.
public struct CellStyle: Equatable, Hashable, Sendable {
    /// Whether the font is bold.
    public var bold: Bool
    /// Whether the font is italic.
    public var italic: Bool
    /// Whether the font is underlined.
    public var underline: Bool
    /// The font color as a 6-digit RGB hex string, such as `FF0000` or `#FF0000`.
    public var fontColor: String?
    /// The solid fill color as a 6-digit RGB hex string.
    public var fillColor: String?
    /// The horizontal alignment.
    public var horizontalAlignment: HorizontalAlignment?
    /// The vertical alignment.
    public var verticalAlignment: VerticalAlignment?
    /// An Excel number format code, such as `0.00` or `yyyy-mm-dd`.
    public var numberFormat: String?

    /// Creates a style. All attributes default to off or unset.
    public init(
        bold: Bool = false,
        italic: Bool = false,
        underline: Bool = false,
        fontColor: String? = nil,
        fillColor: String? = nil,
        horizontalAlignment: HorizontalAlignment? = nil,
        verticalAlignment: VerticalAlignment? = nil,
        numberFormat: String? = nil
    ) {
        self.bold = bold
        self.italic = italic
        self.underline = underline
        self.fontColor = fontColor
        self.fillColor = fillColor
        self.horizontalAlignment = horizontalAlignment
        self.verticalAlignment = verticalAlignment
        self.numberFormat = numberFormat
    }

    static func argbHex(_ color: String?) -> String? {
        guard let color else { return nil }
        let hex = color.hasPrefix("#") ? String(color.dropFirst()) : color
        guard hex.count == 6, hex.allSatisfy(\.isHexDigit) else { return nil }
        return "FF" + hex.uppercased()
    }
}

/// A drop-down list data validation applied to a cell range.
public struct ListValidation: Equatable, Sendable {
    /// The target range, such as `B2:B100`.
    public var range: String
    /// The list source formula, such as `"Yes,No"` or `Lists!$A$1:$A$5`.
    public var formula: String
    /// The title of the input prompt.
    public var promptTitle: String
    /// The input prompt message.
    public var prompt: String

    /// Creates a list validation.
    public init(range: String, formula: String, promptTitle: String = "", prompt: String = "") {
        self.range = range
        self.formula = formula
        self.promptTitle = promptTitle
        self.prompt = prompt
    }
}

/// A worksheet to write, with optional layout and formatting.
public struct XLSXSheet: Equatable, Sendable {
    /// The sheet name shown on its tab.
    public var name: String
    /// The header row. Empty means no header row.
    public var headers: [String]
    /// The data rows below the header.
    public var rows: [[CellValue]]
    /// The style applied to every header cell.
    public var headerStyle: CellStyle?
    /// Column widths in characters, starting at column `A`.
    public var columnWidths: [Int]
    /// Per-cell styles keyed by 1-based sheet coordinate.
    public var cellStyles: [CellCoordinate: CellStyle]
    /// The top-left unfrozen cell, such as `B2`.
    public var freezeCell: String?
    /// Whether to freeze the first row. Ignored when ``freezeCell`` is set.
    public var freezeTopRow: Bool
    /// Whether to add an auto filter over the used range.
    public var autoFilter: Bool
    /// External hyperlinks keyed by A1 reference.
    public var hyperlinks: [String: URL]
    /// Merged ranges, such as `A1:C1`.
    public var merges: [String]
    /// An optional drop-down list validation.
    public var listValidation: ListValidation?

    /// Creates a sheet.
    public init(
        name: String,
        headers: [String],
        rows: [[CellValue]],
        headerStyle: CellStyle? = nil,
        columnWidths: [Int] = [],
        cellStyles: [CellCoordinate: CellStyle] = [:],
        freezeCell: String? = nil,
        freezeTopRow: Bool = false,
        autoFilter: Bool = false,
        hyperlinks: [String: URL] = [:],
        merges: [String] = [],
        listValidation: ListValidation? = nil
    ) {
        self.name = name
        self.headers = headers
        self.rows = rows
        self.headerStyle = headerStyle
        self.columnWidths = columnWidths
        self.cellStyles = cellStyles
        self.freezeCell = freezeCell
        self.freezeTopRow = freezeTopRow
        self.autoFilter = autoFilter
        self.hyperlinks = hyperlinks
        self.merges = merges
        self.listValidation = listValidation
    }
}

/// How strings are stored in written worksheets.
public enum XLSXStringStorage: Equatable, Sendable {
    /// Store strings once in `sharedStrings.xml`.
    case sharedStrings
    /// Store strings inline in each cell.
    case inlineStrings
}

/// Options for reading workbooks.
public struct XLSXReadOptions: Equatable, Sendable {
    /// Whether to read cached values instead of formulas. Date and time styles are still resolved.
    public var dataOnly: Bool
    /// The maximum number of rows to read per sheet, or `nil` for all rows.
    public var rowLimit: Int?

    /// Creates read options.
    public init(dataOnly: Bool = true, rowLimit: Int? = nil) {
        self.dataOnly = dataOnly
        self.rowLimit = rowLimit
    }
}

/// Options for writing workbooks.
public struct XLSXWriteOptions: Equatable, Sendable {
    /// How strings are stored.
    public var stringStorage: XLSXStringStorage
    /// The date system used for date serials.
    public var dateEpoch: XLSXDateEpoch
    /// The number format applied to ``CellValue/date(_:)`` cells without a style.
    public var defaultDateFormat: String
    /// The number format applied to ``CellValue/time(_:)`` cells without a style.
    public var defaultTimeFormat: String
    /// The author recorded in document properties.
    public var creator: String
    /// The creation date recorded in document properties.
    public var createdAt: Date

    /// Creates write options.
    public init(
        stringStorage: XLSXStringStorage = .sharedStrings,
        dateEpoch: XLSXDateEpoch = .epoch1900,
        defaultDateFormat: String = "yyyy-mm-dd hh:mm:ss",
        defaultTimeFormat: String = "hh:mm:ss",
        creator: String = "SheetSwift",
        createdAt: Date = Date()
    ) {
        self.stringStorage = stringStorage
        self.dateEpoch = dateEpoch
        self.defaultDateFormat = defaultDateFormat
        self.defaultTimeFormat = defaultTimeFormat
        self.creator = creator
        self.createdAt = createdAt
    }
}
