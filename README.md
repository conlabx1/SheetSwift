# SheetSwift

[![](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fconlabx1%2FSheetSwift%2Fbadge%3Ftype%3Dswift-versions)](https://swiftpackageindex.com/conlabx1/SheetSwift) [![](https://img.shields.io/endpoint?url=https%3A%2F%2Fswiftpackageindex.com%2Fapi%2Fpackages%2Fconlabx1%2FSheetSwift%2Fbadge%3Ftype%3Dplatforms)](https://swiftpackageindex.com/conlabx1/SheetSwift)

Zero-dependency Swift package for reading and writing XLSX and CSV on Apple platforms, licensed under MPL-2.0.

| | SheetSwift | [CoreXLSX](https://github.com/CoreOffice/CoreXLSX) |
|---|---|---|
| XLSX | Read & write (streaming supported) | Read-only |
| CSV / CP949 | Read & write (UTF-8, CP949) | Not included |
| Third-party dependencies | None (`zlib`, `libxml2`, CoreFoundation) | `ZIPFoundation`, `XMLCoder` |
| Platforms | macOS 13+, iOS 16+, watchOS 9+ | Apple platforms, Linux |

## Features

- macOS 13+ / iOS 16+ / watchOS 9+
- Swift 5.10 and Swift 6 strict concurrency (value types, errors, options, and `XLSXWorkbook` are `Sendable`; sequential stream writers are non-`Sendable`)
- Uses only system `zlib`, `libxml2` and CoreFoundation. No third-party packages.
- CSV: UTF-8 (with or without BOM), CP949 (strict or lossy), delimiter detection, streaming rows, formula escaping
- XLSX: streaming reader (shared strings, dates, inline strings), in-memory writer and streaming writer
- Hardened against Zip bombs, XXE and path traversal through `SheetLimits`

## Installation

```swift
.package(url: "https://github.com/conlabx1/SheetSwift.git", from: "1.1.1")
```

## CSV

`formulaEscaping` defaults to `.none` for backwards compatibility and exact round trips. When exporting untrusted data to a spreadsheet application, use `.owasp` or `.owaspAllowNumbers`. The latter preserves signed decimals such as `-42.5`.

```swift
import SheetSwift

// Auto-detects UTF-8 (with/without BOM), CP949, and delimiter (`,`, `;`, `\t`)
let rows = try CSV.read(from: url)

// Explicit CP949 read & write (strict throws on unrepresentable chars; lossy replaces with `?`)
let cp949Rows = try CSV.read(from: url, options: CSVReadOptions(encoding: .cp949))
try CSV.write(rows, to: outURL, options: CSVWriteOptions(encoding: .utf8WithBOM))
try CSV.write(rows, to: cp949URL, options: CSVWriteOptions(encoding: .cp949, cp949Mode: .lossy))

// Constant-memory streaming: return `false` to stop early
try CSV.forEachRow(in: url) { row in
    print(row)
    return true
}

try CSV.write(rows, to: safeURL, options: CSVWriteOptions(formulaEscaping: .owaspAllowNumbers))
```

## XLSX reading

```swift
let workbook = try XLSXWorkbook(url: url)
print(workbook.sheetNames)

try workbook.forEachRow(in: workbook.sheetNames[0]) { cells in
    for cell in cells {
        switch cell {
        case .string(let s): print(s)
        case .int(let n): print(n)
        case .double(let d): print(d)
        case .bool(let b): print(b)
        case .date(let date): print(date)
        case .time(let seconds): print(seconds)
        case .empty: break
        }
    }
    return true
}
```

## XLSX writing

```swift
// In-memory writer (defaults to sharedStrings + native Excel date serials & numFmt)
let sheet = XLSXSheet(
    name: "Report",
    headers: ["Item", "Amount", "Created"],
    rows: [
        [.string("Alpha"), .int(1200), .date(Date())],
        [.string("Beta"), .double(45.5), .time(9 * 3600 + 30 * 60)],
    ],
    freezeTopRow: true,
    autoFilter: true
)
try XLSXWriter.write([sheet], to: outURL)

// Disk-backed streaming writer for large exports (defaults to inlineStrings for constant row memory)
let stream = try XLSXStreamWriter(to: largeURL)
try stream.beginSheet(name: "Data", headers: ["ID", "Score"])
for i in 1...100_000 {
    try stream.writeRow([.int(i), .double(Double(i) * 0.5)])
}
try stream.finish()
```

## Security limits

| Preset | Intended use | maxEntries | maxEntryBytes | maxStreamedSheet | maxTotal | maxRatio | maxXMLDepth |
|---|---|---|---|---|---|---|---|
| `SheetLimits.default` | Balanced limits for typical files | 4,096 | 64 MiB | 512 MiB | 512 MiB | 100x (>= 1 MiB) | 64 |
| `SheetLimits.strict` | Untrusted uploads | 512 | 16 MiB | 64 MiB | 64 MiB | 50x (>= 256 KiB) | 32 |
| `SheetLimits.largeFile` | Trusted large files | 16,384 | 256 MiB | 2 GiB | 2 GiB | 150x (>= 1 MiB) | 64 |

Protections applied when reading:

- Zip bomb: caps on total uncompressed size, per-entry size, entry count and compression ratio
- Zip64 bounds, overlapping local entries and duplicate paths are rejected
- Path traversal in ZIP entry names and `_rels` targets is rejected
- XML: DTDs and external entities are refused (no XXE), nesting depth is capped

CSV export keeps `formulaEscaping` at `.none` by default for backwards compatibility. Set it to `.owasp` or `.owaspAllowNumbers` when exporting untrusted data to spreadsheet applications to reduce the risk of formula injection.

See [SECURITY.md](SECURITY.md) for the threat model.

## License

Mozilla Public License 2.0. See [LICENSE](LICENSE).
