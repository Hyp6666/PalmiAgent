import base64
from io import BytesIO
from hashlib import sha256
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch as environment
from xml.etree import ElementTree as ET
from zipfile import ZipFile

from openpyxl import load_workbook
from palmi_office import arrange_slides, create_slides, create_word, edit_paragraphs, paragraphs, patch, runs
from palmi_office.package import NS


class OfficeFilesTests(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.root = Path(work.name)
        context = environment.dict(os.environ, PALMI_WORKSPACE_ROOT=work.name)
        context.start()
        self.addCleanup(context.stop)
        (self.root / "photo.png").write_bytes(base64.b64decode(
            "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+Xl1sAAAAASUVORK5CYII="))
        self.items = [
            {"type": "image", "path": "photo.png", "box": [1, 1, 2, 2]},
            {"type": "table", "rows": [["A", "B"], ["a", "b"]], "box": [1, 3, 4, 2]},
            {"type": "chart", "categories": ["One", "Two"],
             "series": [{"name": "Results", "values": [1, 2]}], "box": [7, 1, 4, 4]},
        ]

    def test_word_and_slides_have_native_parts_and_editable_chart_workbook(self):
        create_word("word.docx", [{"type": "title", "text": "Draft"}] + self.items)
        create_slides("slides.pptx", [{"title": "Slide 1", "notes": "Check facts", "elements": self.items},
                                      {"title": "Slide 2", "notes": "Second note"}])
        for name, prefix in [("word.docx", "word"), ("slides.pptx", "ppt")]:
            with ZipFile(self.root / name) as archive:
                self.assertIsNone(archive.testzip())
                names = archive.namelist()
                for part in names:
                    if part.endswith((".xml", ".rels")):
                        ET.fromstring(archive.read(part))
                workbook = next(n for n in names if n.startswith(prefix + "/embeddings/"))
                sheet = load_workbook(BytesIO(archive.read(workbook))).active
                self.assertEqual(sheet["B3"].value, 2)
                chart = next(n for n in names if n.startswith(prefix + "/charts/") and n.endswith(".xml"))
                self.assertEqual(ET.fromstring(archive.read(chart)).find(".//c:val/c:numRef/c:f", NS).text,
                                 "Data!$B$2:$B$3")
        self.assertEqual(runs("slides.pptx", "ppt/notesSlides/notesSlide2.xml")[0]["text"], "Second note")
        self.assertIn({"index": 4, "text": "b"}, runs("word.docx", "word/document.xml"))

    def test_template_paragraph_and_slide_structure_edits(self):
        create_word("word.docx", [{"type":"heading","text":"Review"},{"type":"paragraph","text":"Old"}])
        edit_paragraphs("word.docx", "word2.docx", [
            {"index":0,"before":"Review","operation":"insert_after","text":"Updated"},
            {"index":1,"before":"Old","operation":"delete"}])
        self.assertEqual([p["text"] for p in paragraphs("word2.docx")], ["Review", "Updated"])
        with ZipFile(self.root / "word2.docx") as z:
            doc = ET.fromstring(z.read("word/document.xml"))
            self.assertEqual([p.attrib for p in doc.findall(".//w:pStyle",NS)], [
                {"{%s}val" % NS["w"]: "Heading1"}] * 2)
        create_slides("deck.pptx", [{"title":"Keep","notes":"Original notes","elements":self.items},
                                    {"title":"Discard","notes":"Discard notes"}])
        arrange_slides("deck.pptx","changes.pptx",[1,1])
        with ZipFile(self.root / "changes.pptx") as z:
            parts = z.namelist()
            self.assertNotIn("ppt/slides/slide2.xml", parts)
            self.assertNotIn("ppt/notesSlides/notesSlide2.xml", parts)
            self.assertEqual(len([p for p in parts if p.startswith("ppt/embeddings/")]), 2)
            self.assertEqual(len([p for p in parts if p.startswith("ppt/charts/chart")]), 2)
            self.assertEqual(len([p for p in parts if p.startswith("ppt/media/")]), 1)
            self.assertIsNone(z.testzip())
        self.assertEqual(runs("changes.pptx","ppt/slides/slide3.xml")[0]["text"], "Keep")

    def test_picture_patch_changes_only_the_requested_media_part(self):
        create_word("original.docx", [self.items[0]])
        with ZipFile(self.root / "original.docx") as archive:
            part = next(name for name in archive.namelist() if name.startswith("word/media/"))
            digest = sha256(archive.read(part)).hexdigest()
        import struct
        import zlib

        def chunk(kind, payload):
            return struct.pack(">I", len(payload)) + kind + payload + struct.pack(">I", zlib.crc32(kind + payload))
        png = (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 1, 1, 8, 2, 0, 0, 0))
               + chunk(b"IDAT", zlib.compress(b"\x00\xff\x00\x00")) + chunk(b"IEND", b""))
        (self.root / "other.png").write_bytes(png)
        patch("original.docx", "edited.docx", images=[{"part":part, "path":"other.png", "before_sha256":digest}])
        with ZipFile(self.root / "original.docx") as before, ZipFile(self.root / "edited.docx") as after:
            self.assertEqual([n for n in before.namelist() if before.read(n) != after.read(n)], [part])
            self.assertEqual(after.read(part), png)

    def test_targeted_edit_preserves_unrelated_parts_and_rejects_stale_run_atomically(self):
        create_slides("src.pptx", [{"title": "Original", "notes": "Private note"}])
        part = "ppt/slides/slide1.xml"
        edit = {"part": part, "index": 0, "before": "Original", "after": "Updated"}
        patch("src.pptx", "result.pptx", [edit])
        with ZipFile(self.root / "src.pptx") as before, ZipFile(self.root / "result.pptx") as after:
            self.assertEqual(before.namelist(), after.namelist())
            self.assertEqual([n for n in before.namelist() if before.read(n) != after.read(n)], [part])
        saved = (self.root / "result.pptx").read_bytes()
        with self.assertRaises(ValueError):
            patch("result.pptx", "result.pptx", [edit])
        self.assertEqual((self.root / "result.pptx").read_bytes(), saved)


if __name__ == "__main__":
    unittest.main()
