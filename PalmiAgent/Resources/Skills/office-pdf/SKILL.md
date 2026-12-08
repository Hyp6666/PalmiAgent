---
name: office-pdf
description: Design paginated vector PDFs from HTML and CSS, assemble or rotate pages, add text stamps, extract text and inspect rendered pages with vision.
---

Use edit with operation render_pdf, output path ending in .pdf, and a complete UTF-8 HTML document in content. The native WebKit print formatter paginates on A4 with print margins. It preserves selectable type and SVG vector geometry. Use print CSS, break-before:page, break-inside:avoid, table headers and explicit column widths. Use inline CSS and SVG or data-URL images. Set document metadata with HTML title and meta name="author" or "description". Optional meta name="palmi-header" and "palmi-footer" content prints on each page; {page} and {pages} expand to current and total page counts. The renderer blocks remote resources and scripts.

For composition, use edit(operation="compose_pdf", path="result.pdf", sources=[...]). The sources array defines output order. Each source has path and optional pages (one-based numbers in desired order), rotate (additional multiples of 90), header and footer (text annotations supporting {page}/{pages} in the assembled output), and stamp (a right-aligned text annotation at the foot). Omit pages to include the whole source. To split, write one output per desired selection. To repeat, include a page number again. Preserve source documents by saving a new output.

    edit(operation="compose_pdf", path="result.pdf", sources=[
        {"path":"report.pdf","pages":[3,1],"rotate":90,"stamp":"Review copy"},
        {"path":"appendix.pdf"}])

To extract text, use break_down(path,start,count), which returns the first text excerpt and workspace-relative part paths directly. Read further pages through those paths or the index. Its start is zero-based. For scanned text, use edit(operation="render_page", path="review/page-3.png", source="report.pdf", page=3), then ocr. To inspect the chart or layout, pass the resulting PNG to vision with the user's question. Check page count and inspect a representative page before sharing the output link.
