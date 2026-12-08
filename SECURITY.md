# Security Policy

## Threat model

SheetSwift is designed to open XLSX and CSV files from untrusted sources (user uploads, email attachments, downloads). An attacker controls every byte of the input. The reader defends against:

| Threat | Defense |
|---|---|
| Zip bomb | Limits on total uncompressed size, per-entry size, entry count and compression ratio, enforced while inflating |
| Zip64 abuse | Zip64 sizes and offsets are bounds-checked against the real file size |
| Overlapping local entries | Entries whose data ranges overlap are rejected |
| Duplicate paths | Archives containing the same entry path twice are rejected |
| Path traversal | `..`, absolute paths and backslash tricks are rejected in ZIP entry names and in `_rels` relationship targets |
| XML DTD / entity expansion / XXE | DTDs and external entities are refused; no network or file access during parsing |
| XML depth | Element nesting depth is capped to prevent stack exhaustion |
| CSV formula injection | Optional `CSVFormulaEscaping` neutralizes cells starting with `=`, `+`, `-`, `@`, tab or carriage return |

Out of scope: macros (SheetSwift never executes them), encrypted workbooks, and denial of service below the configured limits.

## Choosing limits

- Untrusted files: use `SheetLimits.strict`.
- Trusted, very large files you produced yourself: use `SheetLimits.largeFile`.
- Everything else: `SheetLimits.default`.

When writing CSV that will be opened in a spreadsheet application, enable `CSVFormulaEscaping` (for example `.owaspAllowNumbers`) if any cell may contain user-supplied text. This keeps negative numbers intact while escaping formulas. Leave escaping off only when the output must round-trip exactly for Excel-compatible formula import and the data is trusted.

## Reporting a vulnerability

Please do not open a public issue.

Report privately through GitHub Security Advisories ("Report a vulnerability" on the repository's Security tab), or contact the maintainer directly. Include a minimal reproducing file if possible.

You will receive an acknowledgement within 7 days. Fixes are released as soon as practical, and reporters are credited unless they ask otherwise.
