from copy import deepcopy
from io import BytesIO
from math import isfinite
from xml.etree import ElementTree as ET

from openpyxl import Workbook
from openpyxl.utils import get_column_letter
from .package import NS, TEMPLATES, child, find, tag


def _ref(series, path, formula, values):
    ref = find(series, path)
    find(ref, "c:f").text = formula
    cache = list(ref)[1]
    for point in cache.findall("c:pt", NS):
        cache.remove(point)
    find(cache, "c:ptCount").set("val", str(len(values)))
    for index, value in enumerate(values):
        child(child(cache, "c:pt", idx=str(index)), "c:v").text = str(value)


def add_chart(package, owner, spec):
    labels = [str(item) for item in spec["categories"]]
    series = spec["series"]
    if not labels or not series:
        raise ValueError("Chart requires categories and series")
    chart = ET.parse(TEMPLATES / "chart.xml").getroot()
    plot = find(chart, ".//c:barChart")
    exemplar = find(plot, "c:ser")
    insert_at = list(plot).index(exemplar)
    plot.remove(exemplar)
    book = Workbook()
    sheet = book.active
    sheet.title = "Data"
    for row, label in enumerate(labels, 2):
        sheet.cell(row, 1, label).data_type = "s"
    last = len(labels) + 1
    for i, item in enumerate(series):
        name = str(item["name"])
        values = item["values"]
        if len(values) != len(labels) or any(type(v) not in (float, int) or not isfinite(v) for v in values):
            raise ValueError("Every series needs a finite value for each category")
        col = get_column_letter(i + 2)
        sheet.cell(1, i + 2, name).data_type = "s"
        for row, value in enumerate(values, 2):
            sheet.cell(row, i + 2, value)
        node = deepcopy(exemplar)
        find(node, "c:idx").set("val", str(i))
        find(node, "c:order").set("val", str(i))
        _ref(node, "c:tx/c:strRef", f"Data!${col}$1", [name])
        _ref(node, "c:cat/c:strRef", f"Data!$A$2:$A${last}", labels)
        _ref(node, "c:val/c:numRef", f"Data!${col}$2:${col}${last}", values)
        plot.insert(insert_at + i, node)
    if len(series) > 1:
        chart_node = find(chart, "c:chart")
        legend = ET.Element(tag("c:legend"))
        child(legend, "c:legendPos", val="b")
        chart_node.insert(list(chart_node).index(find(chart_node, "c:plotArea")) + 1, legend)
    root = owner.split("/")[0]
    serial = package.counter + 1
    workbook_part = f"{root}/embeddings/chart{serial}.xlsx"
    chart_part = f"{root}/charts/chart{serial}.xml"
    data = BytesIO()
    book.save(data)
    package.set_part(workbook_part, data.getvalue(), "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet")
    embed = package.relate(chart_part, workbook_part, "package")
    find(chart, "c:externalData").set(tag("r:id"), embed)
    package.set_part(chart_part, chart, "application/vnd.openxmlformats-officedocument.drawingml.chart+xml")
    return package.relate(owner, chart_part, "chart")
