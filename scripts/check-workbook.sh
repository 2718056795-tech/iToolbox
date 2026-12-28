#!/bin/bash
# Optional independent reader test. Requires Swift and openpyxl on the test host.
# Set CHECK_WORKBOOK_CALC=1 to also recalculate a disposable copy with LibreOffice.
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
let numeric = destination.appendingPathComponent("numeric")
try FileManager.default.createDirectory(at: numeric, withIntermediateDirectories: false)
let currency = ExtractedTable(page: 2, number: 1, estimated: false, rows: [
    ["Currency", "Amount", "Code"],
    ["A", "$1,200.50", "$001.00"], ["B", "−$12.25", "$1,23.00"], ["C", "$-25.25", "$1.00+2"],
    ["D", "8.00", "$0.000"], ["E", "¥ 75.30", "￥-0.00"], ["F", "€1.40", "=99.00"]
])
_ = try ExcelWorkbook.write([original, currency], into: numeric, calculateFormattedNumbers: true)

func fragment(_ text: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat,
              _ height: CGFloat = 0.04) -> ExtractedTable.Fragment {
    .init(bounds: CGRect(x: x, y: y, width: width, height: height), text: text, confidence: 0.98)
}
let grid = [fragment("项目 Item", 0.05, 0.8, 0.21), fragment("金额 Amount", 0.67, 0.8, 0.23),
            fragment("茶 Tea", 0.05, 0.7, 0.14), fragment("100.00", 0.78, 0.7, 0.12)]
let refund = [fragment("退款 Refund", 0.05, 0.6, 0.2), fragment("−", 0.77, 0.612, 0.023, 0.006),
              fragment("17.25", 0.8, 0.6, 0.10)]
let laptop = [fragment("电脑 Laptop", 0.05, 0.6, 0.16), fragment("1,", 0.73, 0.6, 0.04),
              fragment("234.56", 0.774, 0.6, 0.126)]
let lines = [["项目 Item", "金额 Amount"], ["电脑 Laptop", "1,234.50"], ["退款 Refund", "-1,000.00"], ["运费 Fee", "36.00"]]
let cells = lines.enumerated().flatMap { r, line in
    line.enumerated().map { c, text in ExtractedTable.Cell(rows: r...r, columns: c...c, text: text) }
}
guard let short = ExtractedTable.estimate(grid + refund, page: 1),
      let split = ExtractedTable.estimate(grid + laptop, page: 2),
      let grouped = ExtractedTable.structured(cells, page: 3, number: 1) else { fatalError("Missing amount table") }
var changed = grouped
changed.page = 4
changed.correct(.init(row: 2, column: 1), to: "−1,100.25")
let tables = [short, split, grouped, changed]
let amounts = destination.appendingPathComponent("amounts")
try FileManager.default.createDirectory(at: amounts, withIntermediateDirectories: false)
_ = try ExcelWorkbook.write(tables, into: amounts)
for table in tables {
    try table.csv().write(to: amounts.appendingPathComponent("\(table.page).csv"))
}
SWIFT
swiftc Core/OfficeArchive.swift Core/ExtractedTable.swift Core/ExcelWorkbook.swift "$sample/main.swift" -o "$sample/export"
"$sample/export" "$sample"
python3 - "$sample" <<'PY'
from pathlib import Path
from decimal import Decimal
import csv,os,subprocess,sys,openpyxl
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
numeric = openpyxl.load_workbook(next((folder/"numeric").glob("*.xlsx"))).active
assert numeric["C3"].value == .125 and numeric["C3"].number_format == "0.0%"
assert numeric["D4"].value == 1.2e-7 and numeric["D4"].number_format == "0.0E+00"
assert numeric["D3"].data_type == "s" and numeric["A3"].value == "000123"
assert numeric["A4"].value == "12345678901234567890"
money = numeric.parent.worksheets[1]
assert [c.data_type for c in money["B"][1:]] == ["n"] * 6
assert [Decimal(str(c.value)) for c in money["B"][1:]] == list(map(Decimal, ("1200.50", "-12.25", "-25.25", "8.00", "75.30", "1.40")))
assert money["B2"].number_format == '"$"#,##0.00;-"$"#,##0.00'
assert money["B4"].number_format == '"$"0.00;"$"-0.00'
assert money["B6"].number_format == '"¥ "0.00;-"¥ "0.00'
assert money["B7"].number_format == '"€"0.00;-"€"0.00'
assert [c.data_type for c in money["C"][1:]] == ["s"] * 6
assert [c.value for c in money["C"][1:]] == ["$001.00", "$1,23.00", "$1.00+2", "$0.000", "￥-0.00", "=99.00"]
assert not edited.merged_cells.ranges and edited["B1"].value=="补录"
with (folder/"test.csv").open(encoding="utf-8-sig") as stream:
    row=list(csv.reader(stream))[2]
    assert row==["000123","-15.30","12.5%","'=1+1"]

amounts = folder / "amounts"
book = openpyxl.load_workbook(next(amounts.glob("*.xlsx")))
cases = [(["100.00", "-17.25"], "82.75"), (["100.00", "1234.56"], "1334.56"),
         (["1234.50", "-1000.00", "36.00"], "270.50"), (["1234.50", "-1100.25", "36.00"], "170.25")]
assert len(book.worksheets) == len(cases)
for i, (sheet, (values, total)) in enumerate(zip(book.worksheets, cases), 1):
    assert sheet.max_column == 2 and sheet.max_row == len(values) + 1
    cells = sheet["B"][1:]
    assert all(c.data_type == "n" and c.number_format == "0.00" for c in cells)
    numbers = [Decimal(str(c.value)) for c in cells]
    assert numbers == list(map(Decimal, values)) and sum(numbers) == Decimal(total)
    with (amounts / f"{i}.csv").open(encoding="utf-8-sig", newline="") as stream:
        rows = list(csv.reader(stream))
        assert all(len(row) == 2 for row in rows)
        assert [row[1] for row in rows[1:]] == values
        assert [row[0] for row in rows] == [c.value for c in sheet["A"]]

if os.environ.get("CHECK_WORKBOOK_CALC") == "1":
    numeric["E3"] = "=C3*8"
    numeric["E4"] = "=D4*100000000"
    # Keep separate currencies out of the total. These formulas live only on the disposable copy.
    money["D1"] = "=SUM(B2:B5)"
    money["D2"] = "=COUNT(B2:B7)"
    money["D3"] = "=COUNT(C2:C7)"
    rates = folder / "rates.xlsx"
    numeric.parent.save(rates)
    for sheet in book:
        sheet["C1"] = f"=SUM(B2:B{sheet.max_row})"
    sample = folder / "totals.xlsx"
    book.save(sample)
    subprocess.run(["soffice", "-env:UserInstallation=" + (folder / "profile").resolve().as_uri(),
                    "--headless", "--convert-to", "xlsx", "--outdir", str(amounts), str(sample), str(rates)],
                   check=True, timeout=120)
    result = openpyxl.load_workbook(amounts / sample.name, data_only=True)
    calculated = openpyxl.load_workbook(amounts / rates.name, data_only=True).active
    assert calculated["E3"].value == 1 and abs(calculated["E4"].value - 12) < 1e-10
    money_calc = calculated.parent.worksheets[1]
    assert [money_calc[f"D{r}"].value for r in (1, 2, 3)] == [1171, 6, 0]
    print("Grouped currency, both negative positions and numeric counts passed")
    assert [Decimal(str(s["C1"].value)) for s in result] == [Decimal(t) for _, t in cases]
    print("LibreOffice SUM checks passed")
print("Independent OOXML and CSV checks passed")
PY
