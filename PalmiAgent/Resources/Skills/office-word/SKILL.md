---
name: office-word
description: Create polished editable DOCX reports with native tables, images and charts, or precisely edit chosen runs in an existing Word template.
---

Use the on-device python tool. Files are relative to the active workspace. For an existing file, first use break_down to read the initial text excerpt and returned workspace part paths. Preserve the supplied document by changing only the requested runs and saving a copy. Headers, footers, footnotes and tables may be in separate parts. List package parts with zipfile.ZipFile(path).namelist(). Embedded macros and media are preserved by patch; keep the source extension.

    from palmi_office import runs, patch
    part = "word/document.xml"
    print(runs("brief.docx", part)[:40])
    # After inspecting actual indices and text:
    patch("brief.docx", "brief-updated.docx", [
        {"part": part, "index": 4, "before": "May", "after": "June"}
    ])

For phrases spanning styled runs, address each run separately. To target a table cell or a repeated name, inspect the containing XML using ElementTree before editing. Only use the observed index and original value. Untouched package parts retain their bytes.

Create a new report using editable Word styles and drawings. Start with the reader's main finding. Use headings, short paragraphs and page breaks deliberately. Use the supplied data and assets. Image size is [width,height] in inches; match the source aspect ratio and keep content within the six-inch text column.

    from palmi_office import create_word
    create_word("report.docx", [
        {"type":"title", "text":"Operations review"},
        {"type":"paragraph", "text":"Unit sales increased in both regions."},
        {"type":"heading", "text":"Quarterly results"},
        {"type":"table", "rows":[["Region","Q1","Q2"],["North",18,23],["South",12,15]]},
        {"type":"chart", "categories":["North","South"], "series":[
            {"name":"Q1","values":[18,12]}, {"name":"Q2","values":[23,15]}]},
        {"type":"page_break"}, {"type":"subheading","text":"Source image"},
        {"type":"image","path":"assets/photo.jpg","size":[5.4,3.6]}
    ])

Charts are editable clustered columns with embedded Excel data. Remove unneeded example blocks. Open the saved ZIP, verify it with testzip(), and confirm requested content through break_down. Use a relative workspace link in the reply.


To replace an embedded PNG or JPEG in place, inspect the drawing's relationship to its media part and hash that part using hashlib.sha256(zipfile.ZipFile(source).read(part)).hexdigest(). Use palmi_office.patch(source, output, images=[{"part": part, "path": "assets/new.png", "before_sha256": digest}]). Keep the image encoding and aspect ratio consistent with the original. Existing crop, placement, effects and styling remain in the drawing XML. All references to a shared media part show the new picture.

To add or remove top-level body paragraphs without rebuilding the template, inspect palmi_office.paragraphs(source). Then use palmi_office.edit_paragraphs(source, output, [{"index": 3, "before": "Exact original paragraph", "operation": "insert_after", "text": "New paragraph"}]). Operations are insert_before, insert_after and delete. Indices are zero-based and address the original snapshot. New paragraphs inherit the anchor's paragraph and first-run formatting. Use runs/patch for text in tables, headers, notes and text boxes.
