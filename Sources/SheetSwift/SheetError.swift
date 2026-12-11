// Copyright (c) 2026 Sooho Jang
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.
//
// SPDX-License-Identifier: MPL-2.0

import Foundation

/// Errors thrown by SheetSwift.
public enum SheetError: Error, LocalizedError, Equatable, Sendable {
    /// The file is not a valid ZIP archive.
    case invalidArchive(String)
    /// An archive entry uses an unsupported compression method.
    case unsupportedCompression(UInt16)
    /// The archive structure or entry data is corrupt.
    case corruptArchive(String)
    /// An entry path is absolute or escapes the archive root.
    case unsafePath(String)
    /// The archive contains the same entry path more than once.
    case duplicateEntry(String)
    /// A configured ``SheetLimits`` value was exceeded.
    case resourceLimitExceeded(String)
    /// An XML part is malformed or violates the expected schema.
    case invalidXML(String)
    /// The requested worksheet does not exist.
    case sheetNotFound(String)
    /// A cell reference such as `A1` is malformed or out of range.
    case invalidCellReference(String)
    /// Text could not be decoded or encoded.
    case invalidEncoding(String)
    /// A file system operation failed.
    case fileIOFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidArchive(let detail): "Invalid archive: \(detail)"
        case .unsupportedCompression(let method): "Unsupported compression method: \(method)"
        case .corruptArchive(let detail): "Corrupt archive: \(detail)"
        case .unsafePath(let path): "Unsafe entry path: \(path)"
        case .duplicateEntry(let path): "Duplicate archive entry: \(path)"
        case .resourceLimitExceeded(let detail): "Resource limit exceeded: \(detail)"
        case .invalidXML(let detail): "Invalid XML: \(detail)"
        case .sheetNotFound(let name): "Sheet not found: \(name)"
        case .invalidCellReference(let ref): "Invalid cell reference: \(ref)"
        case .invalidEncoding(let detail): "Invalid encoding: \(detail)"
        case .fileIOFailed(let detail): "File I/O failed: \(detail)"
        }
    }
}

/// Resource limits applied while reading and writing workbooks.
public struct SheetLimits: Equatable, Sendable {
    /// Maximum number of entries in the archive.
    public var maxArchiveEntries: Int
    /// Maximum uncompressed size of a single buffered entry, in bytes.
    public var maxEntryUncompressedBytes: Int
    /// Maximum uncompressed size of a streamed worksheet, in bytes.
    public var maxStreamedSheetBytes: Int
    /// Maximum total uncompressed size of all entries, in bytes.
    public var maxTotalUncompressedBytes: Int
    /// Maximum uncompressed-to-compressed ratio per entry.
    public var maxCompressionRatio: Double
    /// Entries smaller than this many uncompressed bytes skip the ratio check.
    public var compressionRatioFloorBytes: Int
    /// Maximum XML element nesting depth.
    public var maxXMLDepth: Int
    /// Maximum number of shared strings.
    public var maxSharedStrings: Int
    /// Maximum number of cells per worksheet read.
    public var maxCells: Int
    /// Maximum CSV input size, in bytes.
    public var maxCSVBytes: Int

    /// Creates limits. Defaults match ``default``.
    public init(
        maxArchiveEntries: Int = 4_096,
        maxEntryUncompressedBytes: Int = 64 * 1024 * 1024,
        maxStreamedSheetBytes: Int = 512 * 1024 * 1024,
        maxTotalUncompressedBytes: Int = 512 * 1024 * 1024,
        maxCompressionRatio: Double = 100.0,
        compressionRatioFloorBytes: Int = 1_048_576,
        maxXMLDepth: Int = 64,
        maxSharedStrings: Int = 2_000_000,
        maxCells: Int = 10_000_000,
        maxCSVBytes: Int = 256 * 1024 * 1024
    ) {
        self.maxArchiveEntries = maxArchiveEntries
        self.maxEntryUncompressedBytes = maxEntryUncompressedBytes
        self.maxStreamedSheetBytes = maxStreamedSheetBytes
        self.maxTotalUncompressedBytes = maxTotalUncompressedBytes
        self.maxCompressionRatio = maxCompressionRatio
        self.compressionRatioFloorBytes = compressionRatioFloorBytes
        self.maxXMLDepth = maxXMLDepth
        self.maxSharedStrings = maxSharedStrings
        self.maxCells = maxCells
        self.maxCSVBytes = maxCSVBytes
    }

    /// Balanced limits for typical workbooks.
    public static let `default` = SheetLimits()

    /// Tight limits for untrusted input.
    public static let strict = SheetLimits(
        maxArchiveEntries: 512,
        maxEntryUncompressedBytes: 16 * 1024 * 1024,
        maxStreamedSheetBytes: 64 * 1024 * 1024,
        maxTotalUncompressedBytes: 64 * 1024 * 1024,
        maxCompressionRatio: 50.0,
        compressionRatioFloorBytes: 262_144,
        maxXMLDepth: 32,
        maxSharedStrings: 250_000,
        maxCells: 1_000_000,
        maxCSVBytes: 32 * 1024 * 1024
    )

    /// Relaxed limits for large trusted workbooks.
    public static let largeFile = SheetLimits(
        maxArchiveEntries: 16_384,
        maxEntryUncompressedBytes: 256 * 1024 * 1024,
        maxStreamedSheetBytes: Int(clamping: Int64(2) * 1024 * 1024 * 1024),
        maxTotalUncompressedBytes: Int(clamping: Int64(2) * 1024 * 1024 * 1024),
        maxCompressionRatio: 150.0,
        compressionRatioFloorBytes: 1_048_576,
        maxXMLDepth: 64,
        maxSharedStrings: 10_000_000,
        maxCells: 100_000_000,
        maxCSVBytes: 1024 * 1024 * 1024
    )
}
