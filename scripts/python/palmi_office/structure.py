"""Structural edits on existing OOXML packages; preserve unrelated members."""
from copy import copy
from pathlib import PurePosixPath
from shutil import copyfileobj
from xml.dom import minidom
from zipfile import ZipFile
import posixpath
import re
from .package import NS, atomic_output, location, _read_xml, _text

WORD = "word/document.xml"
PRES = "ppt/presentation.xml"


def _write(archive, staging, changed, removed=()):
    with ZipFile(staging, "w") as out:
        out.comment = archive.comment
        for info in archive.infolist():
            name = info.filename
            if name in removed:
                continue
            if name in changed:
                out.writestr(copy(info), changed.pop(name))
            else:
                with archive.open(info) as reader, out.open(copy(info), "w") as writer:
                    copyfileobj(reader, writer)
        for name, data in changed.items():
            from zipfile import ZIP_DEFLATED
            out.writestr(name, data, compress_type=ZIP_DEFLATED)


def _body_paragraphs(doc):
    body = doc.getElementsByTagNameNS(NS["w"], "body")[0]
    return [n for n in body.childNodes if n.localName == "p" and n.namespaceURI == NS["w"]]


def _paragraph_text(p):
    return "".join(_text(t) for t in p.getElementsByTagNameNS(NS["w"], "t"))


def paragraphs(source):
    with ZipFile(location(source)) as archive:
        return [{"index": i, "text": _paragraph_text(p)}
                for i, p in enumerate(_body_paragraphs(_read_xml(archive, WORD)))]


def edit_paragraphs(source, output, changes):
    """Indices address original top-level body paragraphs. Each operation verifies the anchor."""
    with atomic_output(output) as staging, ZipFile(location(source)) as archive:
        doc = _read_xml(archive, WORD)
        nodes = _body_paragraphs(doc)
        seen = set()
        for change in changes:
            i = change["index"]
            if type(i) is not int or not 0 <= i < len(nodes) or i in seen:
                raise ValueError("Select a unique original paragraph for each change")
            seen.add(i)
            anchor = nodes[i]
            if _paragraph_text(anchor) != change["before"]:
                raise ValueError("The anchor paragraph changed")
            operation = change["operation"]
            if operation == "delete":
                if anchor.getElementsByTagNameNS(NS["w"], "sectPr"):
                    raise ValueError("Deleting this paragraph would remove a section break")
                anchor.parentNode.removeChild(anchor)
                continue
            if operation not in ("insert_before", "insert_after"):
                raise ValueError("Choose insert_before, insert_after or delete")
            reference = anchor if operation == "insert_before" else anchor.nextSibling
            qualified = lambda name: (anchor.prefix + ":" if anchor.prefix else "") + name
            for line in str(change["text"]).split("\n"):
                p = doc.createElementNS(NS["w"], qualified("p"))
                for props in [n for n in anchor.childNodes if n.localName == "pPr"]:
                    formatting = props.cloneNode(True)
                    for section in list(formatting.getElementsByTagNameNS(NS["w"], "sectPr")):
                        section.parentNode.removeChild(section)
                    p.appendChild(formatting)
                run = doc.createElementNS(NS["w"], qualified("r"))
                source_runs = anchor.getElementsByTagNameNS(NS["w"], "r")
                if source_runs:
                    for rp in [n for n in source_runs[0].childNodes if n.localName == "rPr"]:
                        run.appendChild(rp.cloneNode(True))
                t = doc.createElementNS(NS["w"], qualified("t"))
                t.setAttribute("xml:space", "preserve")
                t.appendChild(doc.createTextNode(line))
                run.appendChild(t)
                p.appendChild(run)
                anchor.parentNode.insertBefore(p, reference)
        _write(archive, staging, {WORD: doc.toxml(encoding="UTF-8")})


def _rels_path(part):
    folder, name = posixpath.split(part)
    return posixpath.join(folder, "_rels", name + ".rels")


def _target(owner, relation):
    target = relation.getAttribute("Target")
    if target.startswith("/"):
        path = target[1:]
    else:
        path = posixpath.normpath(posixpath.join(posixpath.dirname(owner), target))
    if path.startswith("../"):
        raise ValueError("Invalid package relationship")
    return path


class _SlideEditor:
    def __init__(self, archive):
        self.archive = archive
        self.names = set(archive.namelist())
        self.changed = {}
        self.types = _read_xml(archive, "[Content_Types].xml")
        self.pres = _read_xml(archive, PRES)
        self.rels = _read_xml(archive, _rels_path(PRES))
        self.sequence = self.pres.getElementsByTagNameNS(NS["p"], "sldIdLst")[0]
        self.slide_ids = [n for n in self.sequence.childNodes if n.localName == "sldId"]
        self.by_id = {r.getAttribute("Id"): r for r in self.rels.documentElement.childNodes
                      if r.localName == "Relationship"}
        self.max_id = max(int(n.getAttribute("id")) for n in self.slide_ids)
        self.allocated = set(self.names)

    def duplicate(self, old_part, mapping):
        if old_part in mapping:
            return mapping[old_part]
        path = PurePosixPath(old_part)
        stem = re.sub(r"\d+$", "", path.stem)
        serial = 1
        while True:
            new = str(path.with_name(f"{stem}{serial}{path.suffix}"))
            if new not in self.allocated:
                break
            serial += 1
        self.allocated.add(new)
        mapping[old_part] = new
        self.changed[new] = self.archive.read(old_part)
        for override in list(self.types.documentElement.childNodes):
            if override.localName == "Override" and override.getAttribute("PartName") == "/" + old_part:
                clone = override.cloneNode(True)
                clone.setAttribute("PartName", "/" + new)
                self.types.documentElement.appendChild(clone)
                break
        if _rels_path(old_part) in self.names:
            rels = _read_xml(self.archive, _rels_path(old_part))
            for r in rels.documentElement.childNodes:
                if r.localName != "Relationship" or r.getAttribute("TargetMode") == "External":
                    continue
                target = _target(old_part, r)
                kind = r.getAttribute("Type").split("/")[-1]
                if target in mapping:
                    target = mapping[target]
                elif kind in ("notesSlide", "chart", "package", "oleObject", "chartUserShapes",
                              "diagramColors", "diagramData", "diagramLayout", "diagramQuickStyle"):
                    target = self.duplicate(target, mapping)
                r.setAttribute("Target", posixpath.relpath(target, posixpath.dirname(new)))
            self.changed[_rels_path(new)] = rels.toxml(encoding="UTF-8")
        return new

    def arrange(self, order):
        if not order or any(type(n) is not int or not 1 <= n <= len(self.slide_ids) for n in order):
            raise ValueError("Supply a nonempty sequence of existing one-based slide numbers")
        for node in self.slide_ids:
            self.sequence.removeChild(node)
        used = set()
        for number in order:
            entry = self.slide_ids[number - 1]
            if number in used:
                old = self.by_id[entry.getAttributeNS(NS["r"], "id")]
                target = self.duplicate(_target(PRES, old), {})
                self.max_id += 1
                rid = "palmiSlide" + str(self.max_id)
                while rid in self.by_id:
                    rid += "x"
                new_rel = old.cloneNode(True)
                new_rel.setAttribute("Id", rid)
                new_rel.setAttribute("Target", posixpath.relpath(target, "ppt"))
                self.rels.documentElement.appendChild(new_rel)
                self.by_id[rid] = new_rel
                entry = entry.cloneNode(True)
                entry.setAttribute("id", str(self.max_id))
                rid_attr = entry.getAttributeNodeNS(NS["r"], "id")
                rid_attr.value = rid
            used.add(number)
            self.sequence.appendChild(entry)
        for i, entry in enumerate(self.slide_ids, 1):
            if i not in used:
                rid = entry.getAttributeNS(NS["r"], "id")
                self.rels.documentElement.removeChild(self.by_id[rid])
                for custom in list(self.pres.getElementsByTagNameNS(NS["p"], "sld")):
                    if custom.getAttributeNS(NS["r"], "id") == rid:
                        custom.parentNode.removeChild(custom)
        self.changed[PRES] = self.pres.toxml(encoding="UTF-8")
        self.changed[_rels_path(PRES)] = self.rels.toxml(encoding="UTF-8")

    def reachable(self, changed):
        found = set()
        pending = [""]
        while pending:
            owner = pending.pop()
            relpath = _rels_path(owner)
            if relpath not in self.names and relpath not in changed:
                continue
            rels = minidom.parseString(changed[relpath]) if relpath in changed else _read_xml(self.archive, relpath)
            for r in rels.documentElement.childNodes:
                if r.localName != "Relationship" or r.getAttribute("TargetMode") == "External":
                    continue
                target = _target(owner, r)
                if target not in found:
                    found.add(target)
                    pending.append(target)
        return found


def arrange_slides(source, output, order):
    """Reorder, omit or duplicate one-based template slides. Clone mutable charts and notes."""
    with atomic_output(output) as staging, ZipFile(location(source)) as archive:
        editor = _SlideEditor(archive)
        original = editor.reachable({})
        editor.arrange(order)
        removed = original - editor.reachable(editor.changed)
        for override in list(editor.types.documentElement.childNodes):
            if override.localName == "Override" and override.getAttribute("PartName")[1:] in removed:
                editor.types.documentElement.removeChild(override)
        editor.changed["[Content_Types].xml"] = editor.types.toxml(encoding="UTF-8")
        _write(archive, staging, editor.changed, removed | {_rels_path(part) for part in removed})
