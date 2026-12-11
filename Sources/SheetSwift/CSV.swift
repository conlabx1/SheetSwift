// Copyright (c) 2026 Sooho Jang
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.
//
// SPDX-License-Identifier: MPL-2.0

import CoreFoundation
import Foundation

/// Reads and writes RFC 4180 CSV in UTF-8 or CP949.
public enum CSV: Sendable {
    /// Parses CSV data into rows of fields.
    public static func parse(_ data: Data, options: CSVReadOptions = .init()) throws -> [[String]] {
        try checkSize(data.count, options.limits)
        var rows: [[String]] = []
        var reader = try RowReader(options)
        _ = try reader.feed(data, isFinal: true) { row in
            rows.append(row)
            return true
        }
        return rows
    }

    /// Reads a CSV file into rows of fields.
    public static func read(from url: URL, options: CSVReadOptions = .init()) throws -> [[String]] {
        var rows: [[String]] = []
        try forEachRow(in: url, options: options) { row in
            rows.append(row)
            return true
        }
        return rows
    }

    /// Streams a CSV file row by row. Return `false` from `body` to stop early.
    public static func forEachRow(in url: URL, options: CSVReadOptions = .init(), _ body: ([String]) throws -> Bool)
        throws
    {
        let handle: FileHandle
        do {
            handle = try FileHandle(forReadingFrom: url)
        } catch {
            throw SheetError.fileIOFailed(error.localizedDescription)
        }
        defer { try? handle.close() }
        var reader = try RowReader(options)
        var total = 0
        while true {
            let chunk: Data
            do {
                chunk = try handle.read(upToCount: 65_536) ?? Data()
            } catch {
                throw SheetError.fileIOFailed(error.localizedDescription)
            }
            total += chunk.count
            try checkSize(total, options.limits)
            let isFinal = chunk.isEmpty
            guard try reader.feed(chunk, isFinal: isFinal, body), !isFinal else { return }
        }
    }

    /// Encodes rows as CSV data.
    public static func encode(_ rows: [[String]], options: CSVWriteOptions = .init()) throws -> Data {
        let delimiter = try delimiterScalar(options.delimiter)
        var data = options.encoding == .utf8WithBOM ? Data(utf8BOM) : Data()
        for row in rows {
            data.append(try encodeRow(row, options, delimiter))
        }
        return data
    }

    /// Atomically writes rows to a CSV file.
    public static func write(_ rows: [[String]], to url: URL, options: CSVWriteOptions = .init()) throws {
        try AtomicFile.write(encode(rows, options: options), to: url)
    }

    private static func checkSize(_ count: Int, _ limits: SheetLimits) throws {
        guard count <= limits.maxCSVBytes else {
            throw SheetError.resourceLimitExceeded("CSV input exceeds \(limits.maxCSVBytes) bytes")
        }
    }
}

/// Writes CSV rows incrementally to a temporary file that replaces the destination on ``finish()``.
///
/// Not thread-safe. If ``finish()`` is never called, the destination is left untouched.
public final class CSVStreamWriter {
    private let options: CSVWriteOptions
    private let delimiter: Unicode.Scalar
    private var file: AtomicTempFile?

    /// Creates a writer for `url`.
    public init(to url: URL, options: CSVWriteOptions = .init()) throws {
        self.options = options
        delimiter = try delimiterScalar(options.delimiter)
        let file = try AtomicTempFile(destination: url)
        if options.encoding == .utf8WithBOM {
            try file.write(Data(utf8BOM))
        }
        self.file = file
    }

    deinit {
        close()
    }

    /// Appends one row.
    public func writeRow(_ fields: [String]) throws {
        try openFile().write(encodeRow(fields, options, delimiter))
    }

    /// Flushes and moves the file into place. The writer cannot be used afterwards.
    public func finish() throws {
        let file = try openFile()
        self.file = nil
        try file.commit()
    }

    /// Discards unfinished output and releases the file.
    public func close() {
        file?.discard()
        file = nil
    }

    private func openFile() throws -> AtomicTempFile {
        guard let file else { throw SheetError.fileIOFailed("CSV writer is already closed") }
        return file
    }
}

private let utf8BOM: [UInt8] = [0xEF, 0xBB, 0xBF]
private let cp949CFEncoding = CFStringEncoding(CFStringEncodings.dosKorean.rawValue)
private let cp949Encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cp949CFEncoding))
private let sniffCandidates: [Unicode.Scalar] = [",", ";", "\t"]

private func delimiterScalar(_ delimiter: CSVDelimiter) throws -> Unicode.Scalar {
    switch delimiter {
    case .auto, .comma: return ","
    case .semicolon: return ";"
    case .tab: return "\t"
    case .custom(let character):
        let scalars = character.unicodeScalars
        guard scalars.count == 1, let scalar = scalars.first, scalar != "\"", scalar != "\r", scalar != "\n" else {
            throw SheetError.invalidEncoding("Unsupported CSV delimiter: \(character.debugDescription)")
        }
        return scalar
    }
}

// MARK: - Writing

private func encodeRow(_ fields: [String], _ options: CSVWriteOptions, _ delimiter: Unicode.Scalar) throws -> Data {
    let body =
        fields == [""]
        ? "\"\""
        : fields.map { quoteIfNeeded(neutralizeFormula($0, options.formulaEscaping), delimiter) }
            .joined(separator: String(delimiter))
    let line = body + (options.lineEnding == .crlf ? "\r\n" : "\n")
    return options.encoding == .cp949 ? try cp949Bytes(line, options.cp949Mode) : Data(line.utf8)
}

private func quoteIfNeeded(_ value: String, _ delimiter: Unicode.Scalar) -> String {
    let special: Set<Unicode.Scalar> = [delimiter, "\"", "\r", "\n"]
    guard value.unicodeScalars.contains(where: special.contains) else { return value }
    var quoted = String.UnicodeScalarView()
    quoted.append("\"")
    for scalar in value.unicodeScalars {
        quoted.append(scalar)
        if scalar == "\"" {
            quoted.append(scalar)
        }
    }
    quoted.append("\"")
    return String(quoted)
}

private func neutralizeFormula(_ value: String, _ mode: CSVFormulaEscaping) -> String {
    guard mode != .none, let first = value.unicodeScalars.first, "=+-@\t\r".unicodeScalars.contains(first) else {
        return value
    }
    if mode == .owaspAllowNumbers, first == "+" || first == "-", isPlainDecimal(value.unicodeScalars.dropFirst()) {
        return value
    }
    return "'" + value
}

private func isPlainDecimal(_ scalars: Substring.UnicodeScalarView) -> Bool {
    let parts = scalars.split(separator: ".", omittingEmptySubsequences: false)
    return parts.count <= 2
        && parts.allSatisfy { part in
            !part.isEmpty && part.allSatisfy { ("0"..."9").contains($0) }
        }
}

private func cp949Bytes(_ text: String, _ mode: CP949EncodingMode) throws -> Data {
    let string = text as CFString
    let length = CFStringGetLength(string)
    let range = CFRange(location: 0, length: length)
    var byteCount: CFIndex = 0
    if CFStringGetBytes(string, range, cp949CFEncoding, 0, false, nil, 0, &byteCount) == length {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        _ = CFStringGetBytes(string, range, cp949CFEncoding, 0, false, &bytes, byteCount, nil)
        return Data(bytes)
    }
    guard mode == .lossy else {
        throw SheetError.invalidEncoding("Text contains characters not representable in CP949")
    }
    var output = Data()
    for scalar in text.unicodeScalars {
        let single = String(scalar) as CFString
        let scalarLength = CFStringGetLength(single)
        var count: CFIndex = 0
        if CFStringGetBytes(
            single, CFRange(location: 0, length: scalarLength), cp949CFEncoding, 0, false, nil, 0, &count)
            == scalarLength
        {
            var chunk = [UInt8](repeating: 0, count: count)
            _ = CFStringGetBytes(
                single, CFRange(location: 0, length: scalarLength), cp949CFEncoding, 0, false, &chunk, count, nil)
            output.append(contentsOf: chunk)
        } else {
            output.append(UInt8(ascii: "?"))
        }
    }
    return output
}

// MARK: - Reading

private struct RowReader {
    private var decoder: TextDecoder
    private var sniffing: Bool
    private var sniffer = DelimiterSniffer()
    private var parser = RecordParser()

    init(_ options: CSVReadOptions) throws {
        decoder = TextDecoder(options.encoding)
        sniffing = options.delimiter == .auto
        parser.delimiter = try delimiterScalar(options.delimiter)
        parser.maxTotalFields = options.limits.maxCells
    }

    mutating func feed(_ chunk: Data, isFinal: Bool, _ body: ([String]) throws -> Bool) throws -> Bool {
        var text = try decoder.decode(chunk, isFinal: isFinal)
        if sniffing {
            guard let delimiter = sniffer.feed(text, isFinal: isFinal) else { return true }
            parser.delimiter = delimiter
            text = sniffer.buffer
            sniffer = DelimiterSniffer()
            sniffing = false
        }
        guard try parser.feed(text, body) else { return false }
        if isFinal {
            try parser.finish(body)
        }
        return true
    }
}

private struct TextDecoder {
    private enum Mode { case undecided, utf8, cp949 }

    private var mode: Mode
    private var checkBOM: Bool
    private var pending: [UInt8] = []

    init(_ encoding: CSVEncoding) {
        switch encoding {
        case .auto: mode = .undecided
        case .utf8, .utf8WithBOM: mode = .utf8
        case .cp949: mode = .cp949
        }
        checkBOM = encoding != .cp949
    }

    mutating func decode(_ chunk: Data, isFinal: Bool) throws -> String {
        var bytes = pending
        bytes.append(contentsOf: chunk)
        pending = []
        if checkBOM {
            guard bytes.count >= 3 || isFinal else {
                pending = bytes
                return ""
            }
            checkBOM = false
            if bytes.starts(with: utf8BOM) {
                bytes.removeFirst(3)
                if mode == .undecided {
                    mode = .utf8
                }
            }
        }
        if mode == .undecided {
            let split = utf8Boundary(bytes)
            let complete = !isFinal || split == bytes.count
            let head = Array(bytes[..<split])
            if complete && head.allSatisfy({ $0 < 0x80 }) {
                pending = Array(bytes[split...])
                return String(decoding: head, as: UTF8.self)
            }
            mode = complete && String(data: Data(head), encoding: .utf8) != nil ? .utf8 : .cp949
        }
        let split = mode == .utf8 ? utf8Boundary(bytes) : cp949Boundary(bytes)
        guard !isFinal || split == bytes.count else {
            throw SheetError.invalidEncoding("Truncated multi-byte sequence at end of input")
        }
        pending = Array(bytes[split...])
        let encoding = mode == .utf8 ? String.Encoding.utf8 : cp949Encoding
        guard let text = String(data: Data(bytes[..<split]), encoding: encoding) else {
            throw SheetError.invalidEncoding("Input is not valid \(mode == .utf8 ? "UTF-8" : "CP949")")
        }
        return text
    }

    private func utf8Boundary(_ bytes: [UInt8]) -> Int {
        for back in stride(from: 1, through: min(3, bytes.count), by: 1) {
            let byte = bytes[bytes.count - back]
            guard byte & 0xC0 == 0x80 else {
                let needed = byte >= 0xF0 ? 4 : byte >= 0xE0 ? 3 : byte >= 0xC0 ? 2 : 1
                return needed > back ? bytes.count - back : bytes.count
            }
        }
        return bytes.count
    }

    private func cp949Boundary(_ bytes: [UInt8]) -> Int {
        var index = 0
        while index < bytes.count {
            guard (0x81...0xFE).contains(bytes[index]) else {
                index += 1
                continue
            }
            if index + 1 == bytes.count {
                return index
            }
            index += 2
        }
        return bytes.count
    }
}

private enum FieldState { case fieldStart, unquoted, quoted, quoteInQuoted }

private struct DelimiterSniffer {
    private(set) var buffer = ""
    private var state = FieldState.fieldStart
    private var counts: [Unicode.Scalar: Int] = [:]

    mutating func feed(_ text: String, isFinal: Bool) -> Unicode.Scalar? {
        buffer += text
        for scalar in text.unicodeScalars {
            switch state {
            case .quoted:
                if scalar == "\"" {
                    state = .quoteInQuoted
                }
            case .quoteInQuoted where scalar == "\"":
                state = .quoted
            default:
                if scalar == "\r" || scalar == "\n" {
                    if state != .fieldStart || !counts.isEmpty {
                        return best
                    }
                } else if sniffCandidates.contains(scalar) {
                    counts[scalar, default: 0] += 1
                    state = .fieldStart
                } else {
                    state = scalar == "\"" && state == .fieldStart ? .quoted : .unquoted
                }
            }
        }
        return isFinal ? best : nil
    }

    private var best: Unicode.Scalar {
        sniffCandidates.max { counts[$0, default: 0] < counts[$1, default: 0] } ?? ","
    }
}

private struct RecordParser {
    private static let maxFieldsPerRow = 65_536

    var delimiter: Unicode.Scalar = ","
    var maxTotalFields = SheetLimits.default.maxCells
    private var totalFields = 0
    private var state = FieldState.fieldStart
    private var field = String.UnicodeScalarView()
    private var row: [String] = []
    private var rowStarted = false
    private var skipLF = false

    mutating func feed(_ text: String, _ emit: ([String]) throws -> Bool) throws -> Bool {
        for scalar in text.unicodeScalars {
            if skipLF {
                skipLF = false
                if scalar == "\n" { continue }
            }
            switch state {
            case .quoted:
                if scalar == "\"" {
                    state = .quoteInQuoted
                } else {
                    field.append(scalar)
                }
            case .quoteInQuoted where scalar == "\"":
                field.append(scalar)
                state = .quoted
            default:
                if scalar == "\r" || scalar == "\n" {
                    skipLF = scalar == "\r"
                    guard try endRow(emit) else { return false }
                } else {
                    rowStarted = true
                    if scalar == delimiter {
                        try endField()
                    } else if scalar == "\"" && state == .fieldStart {
                        state = .quoted
                    } else {
                        field.append(scalar)
                        state = .unquoted
                    }
                }
            }
        }
        return true
    }

    mutating func finish(_ emit: ([String]) throws -> Bool) throws {
        guard state != .quoted else {
            throw SheetError.invalidEncoding("Unterminated quoted field at end of input")
        }
        _ = try endRow(emit)
    }

    private mutating func endField() throws {
        guard row.count < Self.maxFieldsPerRow else {
            throw SheetError.resourceLimitExceeded("CSV row exceeds \(Self.maxFieldsPerRow) fields")
        }
        totalFields += 1
        guard totalFields <= maxTotalFields else {
            throw SheetError.resourceLimitExceeded("CSV exceeds \(maxTotalFields) total fields")
        }
        row.append(String(field))
        field = String.UnicodeScalarView()
        state = .fieldStart
    }

    private mutating func endRow(_ emit: ([String]) throws -> Bool) throws -> Bool {
        guard rowStarted else { return true }
        try endField()
        let completed = row
        row = []
        rowStarted = false
        return try emit(completed)
    }
}
