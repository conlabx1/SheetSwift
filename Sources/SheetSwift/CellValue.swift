// Copyright (c) 2026 Sooho Jang
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.
//
// SPDX-License-Identifier: MPL-2.0

import Foundation

/// The base date system used to encode dates as Excel serial numbers.
public enum XLSXDateEpoch: Equatable, Hashable, Sendable {
    /// The Windows 1900 date system, including Excel's fictional 1900-02-29.
    case epoch1900
    /// The legacy Mac 1904 date system.
    case epoch1904
}

/// A single typed cell value.
public enum CellValue: Equatable, Hashable, Sendable {
    /// No value.
    case empty
    /// A text value.
    case string(String)
    /// An integer value.
    case int(Int)
    /// A floating-point value.
    case double(Double)
    /// A Boolean value.
    case bool(Bool)
    /// A point in time, interpreted in UTC.
    case date(Date)
    /// A time of day, in seconds since midnight.
    case time(TimeInterval)

    /// A human-readable representation of the value.
    ///
    /// Dates use `YYYY-MM-DD HH:MM:SS` in UTC, times use `HH:MM:SS[.fff]`,
    /// Booleans use `true` or `false`, and ``empty`` is an empty string.
    public var stringValue: String {
        switch self {
        case .empty: ""
        case .string(let value): value
        case .int(let value): String(value)
        case .double(let value): Self.formatDouble(value)
        case .bool(let value): value ? "true" : "false"
        case .date(let value):
            Self.formatISO8601(value).replacingOccurrences(of: "T", with: " ").replacingOccurrences(of: "Z", with: "")
        case .time(let value): Self.formatTime(value)
        }
    }

    /// Whether the value is ``empty`` or an empty string.
    public var isEmpty: Bool {
        switch self {
        case .empty: true
        case .string(let value): value.isEmpty
        default: false
        }
    }
}

extension CellValue {
    static let epoch1900Base: TimeInterval = -2_209_161_600
    static let epoch1904Base: TimeInterval = -2_082_844_800

    static func base(for epoch: XLSXDateEpoch) -> TimeInterval {
        epoch == .epoch1900 ? epoch1900Base : epoch1904Base
    }

    static func fromExcelSerial(_ serial: Double, epoch: XLSXDateEpoch, hasCalendarDate: Bool = false) -> CellValue {
        if serial >= 0 && serial < 1 && !(epoch == .epoch1904 && hasCalendarDate) {
            let ms = (serial * 86_400_000).rounded()
            if ms < 86_400_000 {
                return .time(ms / 1000)
            }
        }
        // Excel treats 1900 as a leap year, so serials before the fictional 1900-02-29 sit one day early.
        let days = epoch == .epoch1900 && serial > 0 && serial < 60 ? serial + 1 : serial
        let seconds = (days * 86_400_000).rounded() / 1000
        return .date(Date(timeIntervalSince1970: base(for: epoch) + seconds))
    }

    static func toExcelSerial(_ date: Date, epoch: XLSXDateEpoch) -> Double {
        let raw = (date.timeIntervalSince1970 - base(for: epoch)) / 86_400
        return epoch == .epoch1900 && raw > 1 && raw < 61 ? raw - 1 : raw
    }

    static func toExcelTimeSerial(_ seconds: TimeInterval) -> Double {
        seconds / 86_400
    }

    private static let isoLock = NSLock()
    nonisolated(unsafe) private static let isoFormatter = ISO8601DateFormatter()
    nonisolated(unsafe) private static let fractionalISOFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    static func parseISO8601(_ string: String) -> Date? {
        let trimmed = string.trimmingCharacters(in: .whitespaces)
        let hasOffset =
            trimmed.hasSuffix("Z") || trimmed.dropFirst(10).contains("+") || trimmed.dropFirst(10).contains("-")
        let normalized = hasOffset ? trimmed : trimmed + "Z"
        return isoLock.withLock { isoFormatter.date(from: normalized) ?? fractionalISOFormatter.date(from: normalized) }
    }

    static func formatISO8601(_ date: Date) -> String {
        isoLock.withLock { isoFormatter.string(from: date) }
    }

    private static func formatDouble(_ value: Double) -> String {
        value.isFinite && value == value.rounded() && abs(value) < 1e15 ? String(Int64(value)) : String(value)
    }

    private static func formatTime(_ seconds: TimeInterval) -> String {
        let ms = Int((seconds * 1000).rounded())
        let base = String(format: "%02d:%02d:%02d", ms / 3_600_000, ms / 60_000 % 60, ms / 1000 % 60)
        return ms % 1000 == 0 ? base : base + String(format: ".%03d", ms % 1000)
    }
}
