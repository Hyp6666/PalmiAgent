---
name: office-slides
description: Create and edit native PowerPoint presentations, retain templates, add slide tables, pictures, charts and speaker notes, and review selected slide images.
---

For an existing presentation, use break_down to read its first text excerpt and relevant slide part paths. Select the slide by its order in ppt/presentation.xml and its relationship in ppt/_rels/presentation.xml.rels; after rearranging slides the part number can differ from the onscreen number. Use palmi_office.runs(path,part) to inspect text and palmi_office.patch(source,output,[{"part":part,"index":i,"before":old,"after":new}]) to change exactly the selected runs. Apply the same procedure to table cells and notes parts. This retains slide masters, layout, theme, animations, media and unrelated XML parts. Keep macro-enabled files' extension.

For a new deck, create editable objects with palmi_office.create_slides. Each canvas is 13.33 by 7.5 inches. Each box is [left,top,width,height] in inches. Place one conclusion in the title and give tables/charts their own space. Fit image boxes to the original aspect ratio. Use actual user data. Title and notes are optional. Each text element supports font_size (points), bold, color (six hex digits) and name.

    from palmi_office import create_slides
    create_slides("results.pptx", [
        {"title":"Quarterly demand grew", "notes":"Explain the comparison and source.",
         "elements":[{"type":"text","text":"Sales volume by region","box":[0.6,1.3,7.4,0.7]},
                     {"type":"chart","categories":["East","West"],"series":[
                         {"name":"Q1","values":[12,14]},{"name":"Q2","values":[17,19]}],
                      "box":[0.6,2.1,7.6,4.6]},
                     {"type":"table","rows":[["Region","Q2"],["East",17],["West",19]],
                      "box":[8.7,2.1,3.9,2.6]}]},
        {"title":"Field observations","elements":[
            {"type":"image","path":"assets/site.jpg","alt":"Site visit","box":[1,1.5,7.5,5]}]}
    ])

Tables, charts and chart data are editable. Use edit(operation="render_page", path="review/slide-2.png", source="results.pptx", page=2), then vision(path=the returned workspace image, prompt=the exact question). Page numbers start at one. Inspect the renderer note returned with the PNG. A static DrawingML projection reports unsupported or approximated objects, chart styling and master effects; preserve these qualifications when answering. Review hierarchy, contrast, overlap and clipping. Never claim visual verification when rendering or vision failed.


To replace an embedded PNG or JPEG in place, inspect the drawing's relationship to its media part and hash that part using hashlib.sha256(zipfile.ZipFile(source).read(part)).hexdigest(). Use palmi_office.patch(source, output, images=[{"part": part, "path": "assets/new.png", "before_sha256": digest}]). Keep the image encoding and aspect ratio consistent with the original. Existing crop, placement, effects and styling remain in the drawing XML. All references to a shared media part show the new picture.

Use palmi_office.arrange_slides(source, output, [1, 3, 3, 2]) to change slide order. Omit a slide number to delete it; repeat a number to add a new slide based on that template. Duplicates retain the master, layout and visuals, with their own notes and editable chart/workbook parts. Inspect the new presentation relationships, then use runs and patch to fill the added slide. Remove references and check custom shows when changing narrative order.
