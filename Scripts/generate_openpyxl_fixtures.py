# Copyright (c) 2026 Sooho Jang
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.
#
# SPDX-License-Identifier: MPL-2.0

import datetime as dt
import platform
import xml.etree.ElementTree as ET
import zipfile
from pathlib import Path

import openpyxl
from openpyxl import Workbook
from openpyxl.cell import WriteOnlyCell
from openpyxl.cell.rich_text import CellRichText, TextBlock
from openpyxl.cell.text import InlineFont
from openpyxl.utils.datetime import CALENDAR_MAC_1904

OUT = Path(__file__).resolve().parent.parent / "Tests" / "SheetSwiftTests" / "Fixtures"
MAIN_NS = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"


def leading_slash_1900():
    wb = Workbook()
    overview = wb.active
    overview.title = "Overview"
    overview["A1"] = "Title"
    overview["B1"] = CellRichText(
        [TextBlock(InlineFont(b=True), "  Bold"), " plain ", TextBlock(InlineFont(i=True), "한글  ")]
    )
    overview["A3"] = dt.datetime(2024, 3, 15, 13, 45, 30)
    overview["A3"].number_format = "yyyy-mm-dd hh:mm:ss"
    overview["B3"] = 1234.5
    overview["B3"].number_format = '"USD "#,##0.00'
    overview["C3"] = -42
    overview["D3"] = True

    sparse = wb.create_sheet("Sparse")
    sparse["B2"] = "x"
    sparse["D2"] = 7
    sparse["A5"] = 2.5
    sparse["C5"] = False
    wb.save(OUT / "openpyxl_1900_leading_slash.xlsx")


def write_only_1904():
    wb = Workbook(write_only=True)
    wb.epoch = CALENDAR_MAC_1904
    log = wb.create_sheet("Log")
    log.append(["id", "when", "gap", "note"])
    log.append([])
    when = WriteOnlyCell(log, value=dt.datetime(2024, 3, 15, 9, 30))
    when.number_format = "yyyy-mm-dd hh:mm"
    log.append([1, when, None, CellRichText(["ok ", TextBlock(InlineFont(b=True), "확인")])])
    log.append([None, None, 2.75])
    wb.save(OUT / "openpyxl_1904_write_only.xlsx")


def omitted_ref():
    path = OUT / "openpyxl_omitted_ref.xlsx"
    wb = Workbook()
    data = wb.active
    data.title = "Data"
    for row in [["name", "qty", "ok"], ["alpha", 3, True], ["베타", 4.5, False]]:
        data.append(row)
    wb.save(path)
    strip_cell_and_row_refs(path, "xl/worksheets/sheet1.xml")


def strip_cell_and_row_refs(path, part):
    with zipfile.ZipFile(path) as source:
        items = [(info, source.read(info.filename)) for info in source.infolist()]
    ET.register_namespace("", MAIN_NS)
    with zipfile.ZipFile(path, "w") as target:
        for info, payload in items:
            if info.filename == part:
                root = ET.fromstring(payload)
                for tag in ("row", "c"):
                    for element in root.iter(f"{{{MAIN_NS}}}{tag}"):
                        element.attrib.pop("r", None)
                payload = ET.tostring(root, encoding="UTF-8", xml_declaration=True)
            target.writestr(info, payload)


if __name__ == "__main__":
    OUT.mkdir(parents=True, exist_ok=True)
    leading_slash_1900()
    write_only_1904()
    omitted_ref()
    print(f"Python {platform.python_version()}, openpyxl {openpyxl.__version__}")
