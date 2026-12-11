# External XLSX interoperability fixtures

These workbooks were written by third-party XLSX libraries, not by SheetSwift's `XLSXWriter`.
`ExternalXLSXFixtureTests.swift` checks both their raw archive parts and the values `XLSXWorkbook` decodes from them.

## Regenerating

Run from the repository root:

```sh
uv run --with xlsxwriter python3 Scripts/generate_xlsxwriter_fixtures.py
/opt/homebrew/bin/python3 Scripts/generate_openpyxl_fixtures.py
```

Each script prints the Python and library versions it used. Copy them into the table below when you regenerate.

## Tool versions at generation time

| Tool | Version |
| --- | --- |
| Python used with `openpyxl` (`/opt/homebrew/bin/python3`) | 3.14.11 |
| `openpyxl` | 3.1.5 |
| Python used with `xlsxwriter` (`uv run`) | 3.13.15 |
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

ECMA-376 Part 1, section 18.3.1.4 makes the `r` attribute of `<c>` optional, and `<row>` also allows it to be omitted.
Some exporters, such as Google Sheets and Apache POI, write worksheets without these references.
`openpyxl` always writes them, so `Scripts/generate_openpyxl_fixtures.py` rewrites the saved file once:
it parses `xl/worksheets/sheet1.xml` with Python's `xml.etree.ElementTree`, removes the `r` attribute from every
`<row>` and `<c>` element, and writes the archive back with Python's `zipfile`, leaving the content of every other part unchanged.
The sheet is dense (no skipped rows or columns), so the sequential placement a reader must apply gives the same grid.

## OOXML features verified

| Fixture | Features |
| --- | --- |
| `xlsxwriter_1900_shared.xlsx` | Relative `worksheets/sheetN.xml` targets; `xl/sharedStrings.xml` with rich text `<r>` runs (bold, italic, colored), `xml:space="preserve"` leading and trailing spaces, Korean and ASCII text; 1900 epoch; built-in date `numFmtId` 14; custom `yyyy-mm-dd`, `yyyy/mm/dd hh:mm:ss`, `hh:mm:ss`; `#,##0.00` stays numeric; skipped rows and columns; `SUM` formula cached as `42` and `CONCAT` string formula (`t="str"`) cached as `Hi!`; Booleans, integers, doubles, negative numbers; two sheets `Catalog` and `Formulas` |
| `xlsxwriter_1904_inline.xlsx` | `t="inlineStr"` cells with no `xl/sharedStrings.xml`; `date1904="1"`; custom date formats; relative `worksheets/sheet1.xml` target; skipped rows and cells |
| `openpyxl_1900_leading_slash.xlsx` | Leading slash `/xl/worksheets/sheetN.xml` targets; rich text `<r>` runs inside `inlineStr`; 1900 epoch; custom `yyyy-mm-dd hh:mm:ss`; quoted text in `"USD "#,##0.00` stays numeric; empty rows and sparse cells on sheets `Overview` and `Sparse` |
| `openpyxl_1904_write_only.xlsx` | Write-only mode; leading slash `/xl/worksheets/sheet1.xml`; `date1904="1"`; explicit empty `<row r="2">`; sparse cells; `inlineStr`; no `<dimension>`, so `dimension(of:)` returns `nil` |
| `openpyxl_omitted_ref.xlsx` | `<row>` and `<c>` without `r`; cells placed sequentially |
