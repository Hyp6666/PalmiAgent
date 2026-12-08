---
name: office-sheets
description: Create, inspect and edit Excel workbooks on device with openpyxl, formulas, number formats, tables, filters and editable charts.
---

Use the python tool and bundled openpyxl. For existing sheets inspect sheet names, dimensions, merged ranges, formula cells and source data, then update only the requested ranges. Keep formula strings by loading with data_only=False. For xlsm supply keep_vba=True and keep the macro-enabled extension. openpyxl does not calculate formula results or preserve all unsupported drawings. If preserving such a part is essential, edit the selected XML directly and copy every other ZIP member.

    from openpyxl import Workbook, load_workbook
    from openpyxl.chart import BarChart, Reference
    from openpyxl.styles import Font, PatternFill
    from openpyxl.worksheet.table import Table, TableStyleInfo
    from palmi_office import atomic_output
    book = Workbook()
    ws = book.active
    ws.title = "Revenue"
    for row in [["Quarter","Revenue"],["Q1",12500],["Q2",14200]]:
        ws.append(row)
    table = Table(displayName="RevenueData",ref="A1:B3")
    table.tableStyleInfo = TableStyleInfo(name="TableStyleMedium2",showRowStripes=True)
    ws.add_table(table)
    ws.freeze_panes = "A2"
    ws.column_dimensions["A"].width = 18
    ws.column_dimensions["B"].width = 18
    for row in ws["B2:B3"]:
        row[0].number_format = '#,##0'
    ws["A5"], ws["B5"] = "Total", "=SUM(B2:B3)"
    chart = BarChart()
    chart.title = "Revenue by quarter"
    chart.add_data(Reference(ws,min_col=2,min_row=1,max_row=3),titles_from_data=True)
    chart.set_categories(Reference(ws,min_col=1,min_row=2,max_row=3))
    ws.add_chart(chart,"D2")
    with atomic_output("revenue.xlsx") as tmp:
        book.save(tmp)
    check = load_workbook("revenue.xlsx",data_only=False)
    assert check["Revenue"]["B5"].value == "=SUM(B2:B3)"

Match the workbook layout and language to its readers. Label units and data sources. Reopen the saved file and validate key cell values, formulas, chart ranges and dimensions, then link the workbook.
