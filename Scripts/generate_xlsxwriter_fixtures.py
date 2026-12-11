# Copyright (c) 2026 Sooho Jang
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.
#
# SPDX-License-Identifier: MPL-2.0

import datetime as dt
import platform
from pathlib import Path

import xlsxwriter

OUT = Path(__file__).resolve().parent.parent / "Tests" / "SheetSwiftTests" / "Fixtures"


def shared_1900():
    wb = xlsxwriter.Workbook(str(OUT / "xlsxwriter_1900_shared.xlsx"))
    bold = wb.add_format({"bold": True})
    italic = wb.add_format({"italic": True})
    red = wb.add_format({"color": "red"})
    builtin_date = wb.add_format({"num_format": 14})
    ymd = wb.add_format({"num_format": "yyyy-mm-dd"})
    stamp = wb.add_format({"num_format": "yyyy/mm/dd hh:mm:ss"})
    clock = wb.add_format({"num_format": "hh:mm:ss"})
    money = wb.add_format({"num_format": "#,##0.00"})

    catalog = wb.add_worksheet("Catalog")
    catalog.write_string("A1", "Item")
    catalog.write_string("B1", "수량")
    catalog.write_string("D1", "  padded  ")
    catalog.write_rich_string("A3", bold, "  Bold ", italic, "italic", red, " 한글 text  ")
    catalog.write_number("B3", 1000)
    catalog.write_number("C3", -42)
    catalog.write_number("D3", 3.14159)
    catalog.write_number("E3", 1234.5, money)
    catalog.write_datetime("A6", dt.date(1999, 12, 31), builtin_date)
    catalog.write_datetime("B6", dt.date(2024, 3, 15), ymd)
    catalog.write_datetime("C6", dt.datetime(2024, 3, 15, 13, 45, 30), stamp)
    catalog.write_datetime("D6", dt.time(8, 30, 15), clock)
    catalog.write_boolean("E6", True)
    catalog.write_number("F6", -0.125)

    formulas = wb.add_worksheet("Formulas")
    formulas.write_row("A1", ["Left", "Right", "Sum", "Text"])
    formulas.write_number("A2", 40)
    formulas.write_number("B2", 2)
    formulas.write_formula("C2", "=SUM(A2:B2)", None, 42)
    formulas.write_formula("D2", '=CONCAT("Hi","!")', None, "Hi!")
    formulas.write_boolean("A4", False)
    formulas.write_number("C4", -7.5)
    wb.close()


def inline_1904():
    wb = xlsxwriter.Workbook(
        str(OUT / "xlsxwriter_1904_inline.xlsx"), {"constant_memory": True, "date_1904": True}
    )
    ymd = wb.add_format({"num_format": "yyyy-mm-dd"})
    stamp = wb.add_format({"num_format": "yyyy-mm-dd hh:mm"})
    sheet = wb.add_worksheet("Inline")
    sheet.write_string("A1", "Label")
    sheet.write_string("C1", "Value")
    sheet.write_string("A3", "  spaced 한글  ")
    sheet.write_datetime("C3", dt.date(2024, 3, 15), ymd)
    sheet.write_string("A5", "stamp")
    sheet.write_datetime("B5", dt.datetime(2000, 1, 1, 6, 0), stamp)
    sheet.write_number("C5", 123)
    sheet.write_number("D5", 4.5)
    wb.close()


if __name__ == "__main__":
    OUT.mkdir(parents=True, exist_ok=True)
    shared_1900()
    inline_1904()
    print(f"Python {platform.python_version()}, xlsxwriter {xlsxwriter.__version__}")
