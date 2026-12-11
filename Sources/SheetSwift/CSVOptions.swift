// Copyright (c) 2026 Sooho Jang
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.
//
// SPDX-License-Identifier: MPL-2.0

import Foundation

/// Text encoding used for CSV input and output.
public enum CSVEncoding: Equatable, Sendable {
    /// Detects UTF-8 (with or without BOM) and falls back to CP949 when reading. Writes UTF-8.
    case auto
    /// UTF-8 without a byte order mark.
    case utf8
    /// UTF-8 with a leading byte order mark, which Excel uses to detect UTF-8.
    case utf8WithBOM
    /// Korean code page 949 (EUC-KR superset).
    case cp949
}

/// How characters that CP949 cannot represent are handled when writing.
public enum CP949EncodingMode: Equatable, Sendable {
    /// Throws ``SheetError/invalidEncoding(_:)`` for unrepresentable characters.
    case strict
    /// Replaces unrepresentable characters with `?`.
    case lossy
}

/// Field separator.
public enum CSVDelimiter: Equatable, Sendable {
    /// Detects `,`, `;` or tab from the first record when reading. Writes `,`.
    case auto
    case comma
    case semicolon
    case tab
    /// A custom single-scalar separator other than `"`, CR or LF.
    case custom(Character)
}

/// Line terminator used when writing.
public enum CSVLineEnding: Equatable, Sendable {
    case crlf
    case lf
}

/// Protection against spreadsheet formula injection when writing.
///
/// The default ``none`` preserves exact round trips and backwards compatibility. Use ``owasp`` or
/// ``owaspAllowNumbers`` when exporting untrusted data to spreadsheet applications.
public enum CSVFormulaEscaping: Equatable, Sendable {
    /// Writes values unchanged.
    case none
    /// Prefixes `'` to values starting with `=`, `+`, `-`, `@`, tab or CR.
    case owasp
    /// Like ``owasp``, but leaves plain signed decimals such as `-12.5` unchanged.
    case owaspAllowNumbers
}

/// Options for reading CSV.
public struct CSVReadOptions: Equatable, Sendable {
    public var encoding: CSVEncoding
    public var delimiter: CSVDelimiter
    public var limits: SheetLimits

    /// Creates read options.
    public init(encoding: CSVEncoding = .auto, delimiter: CSVDelimiter = .auto, limits: SheetLimits = .default) {
        self.encoding = encoding
        self.delimiter = delimiter
        self.limits = limits
    }
}

/// Options for writing CSV.
public struct CSVWriteOptions: Equatable, Sendable {
    public var encoding: CSVEncoding
    public var cp949Mode: CP949EncodingMode
    public var delimiter: CSVDelimiter
    public var lineEnding: CSVLineEnding
    /// Defaults to `.none` for backwards compatibility and exact round trips.
    /// Use `.owasp` or `.owaspAllowNumbers` for untrusted data destined for spreadsheet applications.
    public var formulaEscaping: CSVFormulaEscaping

    /// Creates write options.
    ///
    /// - Parameter formulaEscaping: Defaults to `.none` for backwards compatibility and exact round trips.
    ///   Use `.owasp` or `.owaspAllowNumbers` when exporting untrusted data to spreadsheet applications.
    public init(
        encoding: CSVEncoding = .utf8,
        cp949Mode: CP949EncodingMode = .strict,
        delimiter: CSVDelimiter = .comma,
        lineEnding: CSVLineEnding = .crlf,
        formulaEscaping: CSVFormulaEscaping = .none
    ) {
        self.encoding = encoding
        self.cp949Mode = cp949Mode
        self.delimiter = delimiter
        self.lineEnding = lineEnding
        self.formulaEscaping = formulaEscaping
    }
}
