# External XLSX interoperability fixtures

The five binary `.xlsx` files are frozen third-party reference snapshots kept for interoperability testing.
`ExternalXLSXFixtureTests.swift` checks their archive parts and the cell values decoded by `XLSXWorkbook`.
All repository code is pure Swift. Synthetic OOXML fixtures are built in memory by `WorkbookFixture.swift`
and tested in `ExternalXLSXFixtureTests.swift`.

## Tool versions at generation time

| Tool | Version |
| --- | --- |
| Python used with `openpyxl` | 3.14.11 |
| `openpyxl` | 3.1.5 |
| Python used with `xlsxwriter` | 3.13.15 |
| `xlsxwriter` | 3.3.5 |
| `uv` | 0.13.13 |

## Provenance

| File | Generator | Changes after generation |
| --- | --- | --- |
| `xlsxwriter_1900_shared.xlsx` | `xlsxwriter`, default options | None |
| `xlsxwriter_1904_inline.xlsx` | `xlsxwriter`, `{'constant_memory': True, 'date_1904': True}` | None |
| `openpyxl_1900_leading_slash.xlsx` | `openpyxl`, `Workbook()` | None |
| `openpyxl_1904_write_only.xlsx` | `openpyxl`, `Workbook(write_only=True)` with `CALENDAR_MAC_1904` | None |
| `openpyxl_omitted_ref.xlsx` | `openpyxl`, `Workbook()` | One transformation, described below |

### The single transformation in `openpyxl_omitted_ref.xlsx`

When this snapshot was created, a one-time rewrite removed the `r` attribute from every `<row>` and `<c>`
in `xl/worksheets/sheet1.xml` and copied the contents of every other part verbatim. The sheet has no gaps,
so reading rows and cells in document order reproduces the original grid.

`Tests/SheetSwiftTests/WorkbookFixture.swift` provides pure Swift helpers for stripping these attributes and
building synthetic OOXML workbooks. `Tests/SheetSwiftTests/ExternalXLSXFixtureTests.swift` tests both paths.

## OOXML features verified

| Fixture | Features |
| --- | --- |
| `xlsxwriter_1900_shared.xlsx` | Relative `worksheets/sheetN.xml` targets; `xl/sharedStrings.xml` with rich text `<r>` runs (bold, italic, colored), `xml:space="preserve"` leading and trailing spaces, Korean and ASCII text; 1900 epoch; built-in date `numFmtId` 14; custom `yyyy-mm-dd`, `yyyy/mm/dd hh:mm:ss`, `hh:mm:ss`; `#,##0.00` stays numeric; skipped rows and columns; `SUM` formula cached as `42` and `CONCAT` string formula (`t="str"`) cached as `Hi!`; Booleans, integers, doubles, negative numbers; two sheets `Catalog` and `Formulas` |
| `xlsxwriter_1904_inline.xlsx` | `t="inlineStr"` cells with no `xl/sharedStrings.xml`; `date1904="1"`; custom date formats; relative `worksheets/sheet1.xml` target; skipped rows and cells |
| `openpyxl_1900_leading_slash.xlsx` | Leading slash `/xl/worksheets/sheetN.xml` targets; rich text `<r>` runs inside `inlineStr`; 1900 epoch; custom `yyyy-mm-dd hh:mm:ss`; quoted text in `"USD "#,##0.00` stays numeric; empty rows and sparse cells on sheets `Overview` and `Sparse` |
| `openpyxl_1904_write_only.xlsx` | Write-only mode; leading slash `/xl/worksheets/sheet1.xml`; `date1904="1"`; explicit empty `<row r="2">`; sparse cells; `inlineStr`; no `<dimension>`, so `dimension(of:)` returns `nil` |
| `openpyxl_omitted_ref.xlsx` | `<row>` and `<c>` without `r`; cells placed sequentially |
