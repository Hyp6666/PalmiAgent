"""Atomic Open Packaging Convention edits. No native Python extensions are required."""
from contextlib import contextmanager
from hashlib import sha256
from pathlib import Path
from shutil import copyfileobj
from tempfile import NamedTemporaryFile
from xml.dom import minidom
from xml.etree import ElementTree as ET
from zipfile import ZIP_DEFLATED, ZipFile
import os
import posixpath
import struct

SCHEMA = "http://schemas.openxmlformats.org"
NS = {
    "w": SCHEMA + "/wordprocessingml/2006/main",
    "a": SCHEMA + "/drawingml/2006/main",
    "p": SCHEMA + "/presentationml/2006/main",
    "wp": SCHEMA + "/drawingml/2006/wordprocessingDrawing",
    "pic": SCHEMA + "/drawingml/2006/picture",
    "c": SCHEMA + "/drawingml/2006/chart",
    "r": SCHEMA + "/officeDocument/2006/relationships",
}
for prefix, uri in NS.items():
    ET.register_namespace(prefix, uri)
PACKAGE_RELS = SCHEMA + "/package/2006/relationships"
TYPES = SCHEMA + "/package/2006/content-types"
TEMPLATES = Path(__file__).with_name("templates")


def tag(name):
    prefix, local = name.split(":")
    return "{%s}%s" % (NS[prefix], local)


def child(node, name, **attrs):
    return ET.SubElement(node, tag(name), attrs)


def find(node, path):
    found = node.find(path, NS)
    if found is None:
        raise ValueError(f"Missing XML element {path}")
    return found


def location(path):
    root = Path(os.environ.get("PALMI_WORKSPACE_ROOT", ".")).resolve()
    target = (root / path).resolve()
    if target == root or not target.is_relative_to(root):
        raise ValueError("Path outside the workspace")
    return target


@contextmanager
def atomic_output(path):
    target = location(path)
    target.parent.mkdir(parents=True, exist_ok=True)
    def version():
        try:
            stat = target.stat()
            return (stat.st_dev, stat.st_ino, stat.st_size, stat.st_mtime_ns)
        except FileNotFoundError:
            return None

    original = version()
    with NamedTemporaryFile(dir=target.parent, delete=False) as handle:
        staging = Path(handle.name)
    try:
        yield staging
        if version() != original:
            raise ValueError("The output changed while the document was being prepared")
        if original is None:
            os.link(staging, target)
        else:
            os.replace(staging, target)
    finally:
        staging.unlink(missing_ok=True)


def _texts(document):
    return [node for node in document.getElementsByTagName("*")
            if node.localName == "t" and node.namespaceURI in (NS["a"], NS["w"])]


def _text(node):
    return "".join(c.data for c in node.childNodes
                   if c.nodeType in (c.TEXT_NODE, c.CDATA_SECTION_NODE))


def _read_xml(archive, part):
    if archive.getinfo(part).file_size > 32 * 1024 * 1024:
        raise ValueError("XML part exceeds the document size limit")
    return minidom.parseString(archive.read(part))


def runs(source, part):
    """List zero-based text-run addresses in one ZIP part (includes table cells)."""
    with ZipFile(location(source)) as archive:
        doc = _read_xml(archive, part)
        return [{"index": i, "text": _text(node)} for i, node in enumerate(_texts(doc))]


def patch(source, output, edits=(), *, images=()):
    """Replace exactly the addressed runs, verifying their old values before committing."""
    grouped = {}
    for edit in edits:
        grouped.setdefault(edit["part"], []).append(edit)
    pictures = {}
    for image in images:
        part = image["part"]
        if part in pictures or part in grouped or not part.startswith(("word/media/", "ppt/media/")):
            raise ValueError("Select a unique media part in the document or presentation")
        pictures[part] = image
    with atomic_output(output) as staging, ZipFile(location(source)) as src:
        names = src.namelist()
        selected = grouped.keys() | pictures.keys()
        if len(names) != len(set(names)) or not selected or not selected <= set(names):
            raise ValueError("Missing, ambiguous or empty selection of package parts")
        with ZipFile(staging, "w") as dst:
            dst.comment = src.comment
            for info in src.infolist():
                if info.filename in pictures:
                    image = pictures[info.filename]
                    original = src.read(info)
                    replacement = location(image["path"]).read_bytes()
                    if sha256(original).hexdigest() != image["before_sha256"]:
                        raise ValueError("The selected media part has changed")
                    signatures = (b"\x89PNG\r\n\x1a\n", b"\xff\xd8\xff")
                    if not any(original.startswith(sig) and replacement.startswith(sig) for sig in signatures):
                        raise ValueError("The replacement must use the same PNG or JPEG encoding")
                    dst.writestr(info, replacement)
                elif info.filename in grouped:
                    doc = _read_xml(src, info.filename)
                    nodes = _texts(doc)
                    seen = set()
                    for edit in grouped[info.filename]:
                        index = edit["index"]
                        if type(index) is not int or not 0 <= index < len(nodes) or index in seen:
                            raise ValueError(f"Invalid or duplicate text run {index}")
                        node = nodes[index]
                        if _text(node) != edit["before"]:
                            raise ValueError(f"Text changed at {info.filename} run {index}")
                        seen.add(index)
                        while node.firstChild:
                            node.removeChild(node.firstChild)
                        value = edit["after"]
                        if value != value.strip() and node.namespaceURI == NS["w"]:
                            node.setAttribute("xml:space", "preserve")
                        node.appendChild(doc.createTextNode(value))
                    dst.writestr(info, doc.toxml(encoding="UTF-8"))
                else:
                    # Stream large photos and embedded objects without buffering the archive.
                    with src.open(info) as reader, dst.open(info, "w") as writer:
                        copyfileobj(reader, writer)



def _image_size(data, ext):
    if ext == "png" and len(data) >= 24 and data[12:16] == b"IHDR":
        width, height = struct.unpack_from(">II", data, 16)
        if width and height:
            return width, height
    if ext == "jpeg":
        offset = 2
        while offset + 4 < len(data) and data[offset] == 0xFF:
            offset += 1
            if data[offset] == 0xFF:
                continue
            marker = data[offset]
            offset += 1
            if marker in (0xDA, 0xD9):
                break
            length = int.from_bytes(data[offset:offset + 2], "big")
            if length < 2 or offset + length > len(data):
                break
            if marker in (0xC0, 0xC1, 0xC2, 0xC3, 0xC5, 0xC6, 0xC7, 0xC9, 0xCA, 0xCB, 0xCD, 0xCE, 0xCF) and length >= 7:
                height, width = struct.unpack_from(">HH", data, offset + 3)
                if width and height:
                    return width, height
            offset += length
    raise ValueError("Could not read the picture dimensions")


class Package:
    """Writer for fresh files. Template editing uses patch() to preserve extension XML."""

    def __init__(self, template):
        with ZipFile(TEMPLATES / template) as seed:
            self.parts = {part: seed.read(part) for part in seed.namelist()}
        # The blank template preview depicts the seed, not the newly authored content.
        root_rels = ET.fromstring(self.parts["_rels/.rels"])
        for relation in list(root_rels):
            if relation.get("Type", "").endswith("/thumbnail"):
                self.parts.pop(relation.get("Target", "").lstrip("/"), None)
                root_rels.remove(relation)
        self.parts["_rels/.rels"] = ET.tostring(root_rels, encoding="utf-8")
        self.types = ET.fromstring(self.parts["[Content_Types].xml"])
        self.rels = {}
        self.counter = 0

    def set_part(self, name, content, mime):
        self.parts[name] = content if isinstance(content, bytes) else ET.tostring(content, encoding="utf-8")
        ET.SubElement(self.types, "{%s}Override" % TYPES, PartName="/" + name, ContentType=mime)

    def relate(self, owner, target, kind):
        folder, filename = posixpath.split(owner)
        path = posixpath.join(folder, "_rels", filename + ".rels")
        if path not in self.rels:
            self.rels[path] = (ET.fromstring(self.parts[path]) if path in self.parts
                               else ET.Element("{%s}Relationships" % PACKAGE_RELS))
        self.counter += 1
        rid = f"palmi{self.counter}"
        ET.SubElement(self.rels[path], "{%s}Relationship" % PACKAGE_RELS,
                      Id=rid, Target=posixpath.relpath(target, folder),
                      Type=NS["r"] + "/" + kind)
        return rid

    def picture(self, owner, path):
        file = location(path)
        data = file.read_bytes()
        if data.startswith(b"\x89PNG\r\n\x1a\n"):
            ext, mime = "png", "image/png"
        elif data.startswith(b"\xff\xd8\xff"):
            ext, mime = "jpeg", "image/jpeg"
        else:
            raise ValueError("Expected a PNG or JPEG image")
        folder = owner.split("/")[0]
        target = f"{folder}/media/palmi{self.counter + 1}.{ext}"
        self.set_part(target, data, mime)
        return self.relate(owner, target, "image"), _image_size(data, ext)

    def save(self, path):
        self.parts["[Content_Types].xml"] = ET.tostring(self.types, encoding="utf-8")
        for name, root in self.rels.items():
            self.parts[name] = ET.tostring(root, encoding="utf-8")
        with atomic_output(path) as staging, ZipFile(staging, "w", ZIP_DEFLATED) as archive:
            for name, data in self.parts.items():
                archive.writestr(name, data)
