"""Create editable report and widescreen presentation files from structured blocks."""
from copy import deepcopy
from xml.etree import ElementTree as ET
from .charts import add_chart
from .package import NS, TEMPLATES, Package, child, find, tag

WORD = "word/document.xml"
PRESENTATION = "ppt/presentation.xml"
EMU = 914400


def _dimensions(box):
    x, y, width, height = [round(float(value) * EMU) for value in box]
    if width <= 0 or height <= 0:
        raise ValueError("Width and height must be positive")
    return x, y, width, height


def _table(node, rows, grid_path, col_tag, row_tag, cell_tag, text_tag, width, height):
    if not rows or not rows[0] or any(len(row) != len(rows[0]) for row in rows):
        raise ValueError("A table needs non-empty rectangular rows")
    grid = find(node, grid_path)
    col = find(grid, col_tag)
    grid.remove(col)
    row = find(node, row_tag)
    node.remove(row)
    cell = find(row, cell_tag)
    row.remove(cell)
    word = col_tag.startswith("w:")
    col_width = str(width // len(rows[0]))
    for _ in rows[0]:
        item = deepcopy(col)
        item.set(tag("w:w") if word else "w", col_width)
        grid.append(item)
    for values in rows:
        tr = deepcopy(row)
        if not word:
            tr.set("h", str(height // len(rows)))
        for value in values:
            tc = deepcopy(cell)
            find(tc, ".//" + text_tag).text = str(value)
            if word:
                find(tc, "w:tcPr/w:tcW").set(tag("w:w"), col_width)
            tr.append(tc)
        node.append(tr)


def _paragraph(text, style):
    node = ET.Element(tag("w:p"))
    child(child(node, "w:pPr"), "w:pStyle", **{tag("w:val"): style})
    run = child(node, "w:r")
    for i, line in enumerate(str(text).split("\n")):
        if i:
            child(run, "w:br")
        child(run, "w:t", **{"{http://www.w3.org/XML/1998/namespace}space": "preserve"}).text = line
    return node


def _fit_picture(width, height, pixels):
    scale = min(width / pixels[0], height / pixels[1])
    return max(1, round(scale * pixels[0])), max(1, round(scale * pixels[1]))


def _word_drawing(package, sample, item, number):
    paragraph = deepcopy(sample)
    size = item.get("size", [5.7, 3.1])
    _, _, width, height = _dimensions([0, 0] + list(size))
    if item["type"] == "image":
        rid, pixels = package.picture(WORD, item["path"])
        width, height = _fit_picture(width, height, pixels)
    dims = dict(cx=str(width), cy=str(height))
    find(paragraph, ".//wp:extent").attrib.update(dims)
    props = find(paragraph, ".//wp:docPr")
    props.attrib.update(id=str(number), name=str(item.get("name", item["type"])))
    data = find(paragraph, ".//a:graphicData")
    if item["type"] == "image":
        find(data, ".//a:blip").set(tag("r:embed"), rid)
        find(data, ".//a:xfrm/a:ext").attrib.update(dims)
    else:
        data.clear()
        data.set("uri", NS["c"])
        child(data, "c:chart", **{tag("r:id"): add_chart(package, WORD, item)})
    return paragraph


def create_word(output, blocks):
    """Block types: title, heading, subheading, paragraph, page_break, table, image, chart."""
    package = Package("report.docx")
    samples = ET.parse(TEMPLATES / "wordparts.xml").getroot()
    styles = {"title": "Title", "heading": "Heading1", "subheading": "Heading2", "paragraph": "Normal"}
    content = []
    for number, item in enumerate(blocks, 1):
        kind = item["type"]
        if kind in styles:
            node = _paragraph(item["text"], styles[kind])
        elif kind == "table":
            node = deepcopy(find(samples, "w:tbl"))
            _table(node, item["rows"], "w:tblGrid", "w:gridCol", "w:tr", "w:tc", "w:t", 8640, 0)
        elif kind in ("image", "chart"):
            node = _word_drawing(package, find(samples, "w:p"), item, number)
        elif kind == "page_break":
            node = ET.Element(tag("w:p"))
            child(child(node, "w:r"), "w:br", **{tag("w:type"): "page"})
        else:
            raise ValueError(f"Unknown Word block: {kind}")
        content.append(ET.tostring(node, encoding="utf-8"))
    package.parts[WORD] = package.parts[WORD].replace(b"<w:body>", b"<w:body>" + b"".join(content), 1)
    package.save(output)


def _slide_text(shape, item):
    body = find(shape, "p:txBody")
    para = find(body, "a:p")
    body.remove(para)
    for line in str(item["text"]).split("\n"):
        p = deepcopy(para)
        find(p, "a:r/a:t").text = line
        props = find(p, "a:r/a:rPr")
        props.set("sz", str(round(float(item.get("font_size", 20)) * 100)))
        props.set("b", "1" if item.get("bold") else "0")
        color = item.get("color", "17394B")
        if len(color) != 6 or any(ch not in "0123456789abcdefABCDEF" for ch in color):
            raise ValueError("A text color needs six hexadecimal digits")
        find(props, ".//a:srgbClr").set("val", color)
        body.append(p)


def _new_slide(package, part, spec):
    root = ET.parse(TEMPLATES / "slide.xml").getroot()
    tree = find(root, "p:cSld/p:spTree")
    prototypes = dict(zip(("text", "image", "table", "chart"), list(tree)[2:]))
    for node in prototypes.values():
        tree.remove(node)
    elements = list(spec.get("elements", []))
    if spec.get("title"):
        elements.insert(0, dict(type="text", text=spec["title"], font_size=32, bold=True,
                                color="235C65", box=[0.55, 0.36, 12.2, 0.82]))
    for number, item in enumerate(elements, 2):
        kind = item["type"]
        node = deepcopy(prototypes[kind])
        x, y, width, height = _dimensions(item["box"])
        transform = node.find(".//a:xfrm", NS)
        if transform is None:
            transform = find(node, "p:xfrm")
        find(transform, "a:off").attrib.update(x=str(x), y=str(y))
        find(transform, "a:ext").attrib.update(cx=str(width), cy=str(height))
        props = find(node, ".//p:cNvPr")
        props.attrib.update(id=str(number), name=str(item.get("name", f"{kind} {number}")))
        if kind == "text":
            _slide_text(node, item)
        elif kind == "image":
            props.set("descr", str(item.get("alt", "")))
            rid, pixels = package.picture(part, item["path"])
            fit_w, fit_h = _fit_picture(width, height, pixels)
            find(transform, "a:off").attrib.update(x=str(x + (width - fit_w) // 2), y=str(y + (height - fit_h) // 2))
            find(transform, "a:ext").attrib.update(cx=str(fit_w), cy=str(fit_h))
            find(node, ".//a:blip").set(tag("r:embed"), rid)
        elif kind == "table":
            _table(find(node, ".//a:tbl"), item["rows"], "a:tblGrid", "a:gridCol",
                   "a:tr", "a:tc", "a:t", width, height)
        elif kind == "chart":
            find(node, ".//c:chart").set(tag("r:id"), add_chart(package, part, item))
        tree.append(node)
    return root


def create_slides(output, slides):
    """Each slide has title, elements, and optional notes. Element boxes are in inches."""
    if not slides:
        raise ValueError("A presentation requires slides")
    package = Package("wide.pptx")
    master = "ppt/notesMasters/notesMaster1.xml"
    slide_ids = ET.Element(tag("p:sldIdLst"))
    for number, spec in enumerate(slides, 1):
        part = f"ppt/slides/slide{number}.xml"
        slide = _new_slide(package, part, spec)
        package.set_part(part, slide, "application/vnd.openxmlformats-officedocument.presentationml.slide+xml")
        package.relate(part, "ppt/slideLayouts/slideLayout7.xml", "slideLayout")
        rid = package.relate(PRESENTATION, part, "slide")
        child(slide_ids, "p:sldId", id=str(255 + number), **{tag("r:id"): rid})
        if spec.get("notes"):
            path = f"ppt/notesSlides/notesSlide{number}.xml"
            notes = ET.parse(TEMPLATES / "notes.xml").getroot()
            body = find(notes, ".//p:txBody")
            template = find(body, "a:p")
            body.remove(template)
            for line in str(spec["notes"]).split("\n"):
                p = deepcopy(template)
                find(p, "a:r/a:t").text = line
                body.append(p)
            package.set_part(path, notes, "application/vnd.openxmlformats-officedocument.presentationml.notesSlide+xml")
            package.relate(part, path, "notesSlide")
            package.relate(path, master, "notesMaster")
            package.relate(path, part, "slide")
    pres = package.parts[PRESENTATION]
    # The template comes with the master relationship, but leaves its ID list implicit.
    masters = b'<p:notesMasterIdLst><p:notesMasterId r:id="rId7"/></p:notesMasterIdLst>'
    package.parts[PRESENTATION] = pres.replace(b"<p:sldSz ", masters + ET.tostring(slide_ids) + b"<p:sldSz ", 1)
    package.save(output)
