#!/bin/bash
# Optional independent reader test. Requires Swift and openpyxl on the test host.
set -euo pipefail
cd "$(dirname "$0")/.."
sample=$(mktemp -d)
trap 'rm -rf "$sample"' EXIT
cat > "$sample/main.swift" <<'SWIFT'
import Foundation
let destination = URL(fileURLWithPath: CommandLine.arguments[1])
let rows = [
    ["流水 / Invoice", "", "", ""],
    ["编号", "总额", "比例", "备注"],
    ["000123", "-15.30", "12.5%", "=1+1"],
    ["12345678901234567890", "0.25", "", "1.2E-7"]
]
let title = ExtractedTable.Cell(rows:0...0, columns:0...3, text:rows[0][0])
var original = ExtractedTable(page:1,number:1,estimated:false,rows:rows,merged:[title])
var corrected = original
corrected.page = 2
corrected.rows[0][1] = "补录"
let url = try ExcelWorkbook.write([original,corrected],into:destination)
try original.csv().write(to:destination.appendingPathComponent("test.csv"))
print(url.lastPathComponent)
SWIFT
swiftc Core/OfficeArchive.swift Core/ExtractedTable.swift Core/ExcelWorkbook.swift "$sample/main.swift" -o "$sample/export"
"$sample/export" "$sample"
python3 - "$sample" <<'PY'
from pathlib import Path
import csv,sys,openpyxl
folder=Path(sys.argv[1])
workbook=openpyxl.load_workbook(next(folder.glob("*.xlsx")))
original, edited = workbook.worksheets
assert "A1:D1" in original.merged_cells
assert original["A1"].value=="流水 / Invoice"
assert original["A3"].value=="000123" and original["A4"].value=="12345678901234567890"
assert original["B3"].value==-15.30 and original["B4"].value==0.25
assert original["D3"].value=="=1+1" and original["D3"].data_type=="s"
assert original["C3"].value=="12.5%" and original["C4"].value is None
assert original["D4"].value=="1.2E-7"
assert not edited.merged_cells.ranges and edited["B1"].value=="补录"
with (folder/"test.csv").open(encoding="utf-8-sig") as stream:
    row=list(csv.reader(stream))[2]
    assert row==["000123","-15.30","12.5%","'=1+1"]
print("Independent OOXML and CSV checks passed")
PY
