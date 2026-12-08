import Foundation
import UIKit

/// A static DrawingML projection for systems without an Office Quick Look provider.
/// Retains the selected slide's canvas, positioning and stacking. Reports omitted content.
@MainActor
final class OfficeSlideDrawing {
    struct Result {
        let data: Data
        let note: String
    }

    private final class Node {
        let name: String
        let attributes: [String: String]
        var children: [Node] = []
        var text = ""
        init(_ name: String, _ attributes: [String: String]) { self.name = name; self.attributes = attributes }
        func child(_ name: String) -> Node? { children.first { $0.name == name } }
        func first(_ name: String) -> Node? {
            if self.name == name { return self }
            for child in children { if let found = child.first(name) { return found } }
            return nil
        }
        func all(_ name: String) -> [Node] {
            (self.name == name ? [self] : []) + children.flatMap { $0.all(name) }
        }
        func points(_ key: String) -> CGFloat { CGFloat(Double(attributes[key] ?? "") ?? 0) / 12700 }
        var relation: String? { attributes.first { $0.key.hasSuffix(":id") }?.value }
    }

    private final class Parser: NSObject, XMLParserDelegate {
        var stack: [Node] = []
        var root: Node?
        var elements = 0
        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                    attributes: [String: String]) {
            elements += 1
            guard elements <= 120_000, stack.count < 100 else { parser.abortParsing(); return }
            let node = Node(String(name.split(separator: ":").last ?? ""), attributes)
            if let parent = stack.last { parent.children.append(node) } else { root = node }
            stack.append(node)
        }
        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            if !stack.isEmpty { stack.removeLast() }
        }
        func parser(_ parser: XMLParser, foundCharacters string: String) { stack.last?.text += string }
    }

    private let archive: Archive
    private var omissions = Set<String>()
    private var painted = 0
    private var palette: [String: UIColor] = ["tx1": .black, "bg1": .white, "dk1": .black, "lt1": .white,
                                               "accent1": .systemBlue, "accent2": .systemOrange, "accent3": .systemGreen]

    init(url: URL) throws {
        archive = try Archive(url: url, accessMode: .read)
        _ = try ZIPPackageReader.validatedEntries(in: archive)
    }

    private func bytes(_ path: String, limit: UInt64? = nil) throws -> Data {
        guard let entry = archive[path], entry.uncompressedSize <= (limit ?? UInt64(BreakdownBudget.maximumXMLPartBytes)) else { throw BreakdownError.unsupportedFormat }
        var data = Data()
        _ = try archive.extract(entry) { data.append($0) }
        return data
    }

    private func xml(_ path: String) throws -> Node {
        let parser = XMLParser(data: try bytes(path))
        let delegate = Parser()
        parser.delegate = delegate
        parser.shouldResolveExternalEntities = false
        guard parser.parse(), let root = delegate.root else { throw BreakdownError.unsupportedFormat }
        return root
    }

    private struct Relation { let path: String; let kind: String }

    private func relationships(_ owner: String) throws -> [String: Relation] {
        let item = URL(fileURLWithPath: "/" + owner)
        let folder = item.deletingLastPathComponent()
        let path = folder.appendingPathComponent("_rels").appendingPathComponent(item.lastPathComponent + ".rels").path
        guard archive[String(path.dropFirst())] != nil else { return [:] }
        var result: [String: Relation] = [:]
        for r in try xml(String(path.dropFirst())).children where r.attributes["TargetMode"] != "External" {
            guard let id = r.attributes["Id"], let target = r.attributes["Target"], let kind = r.attributes["Type"] else { continue }
            let resolved = target.hasPrefix("/") ? URL(fileURLWithPath: target) : folder.appendingPathComponent(target.removingPercentEncoding ?? target)
            result[id] = Relation(path: String(resolved.standardizedFileURL.path.dropFirst()), kind: String(kind.split(separator: "/").last ?? ""))
        }
        return result
    }

    private func selection(_ page: Int) throws -> (String, Node) {
        let part = "ppt/presentation.xml"
        let presentation = try xml(part)
        let ids = presentation.child("sldIdLst")?.children.filter { $0.name == "sldId" } ?? []
        guard page > 0, ids.indices.contains(page - 1), let rid = ids[page - 1].relation,
              let selected = try relationships(part)[rid], let canvas = presentation.child("sldSz") else {
            throw AppError.invalidState("Slide outside the presentation.")
        }
        return (selected.path, canvas)
    }

    func canvasSize(page: Int) throws -> CGSize {
        let (_, canvas) = try selection(page)
        return try size(of: canvas)
    }

    private func size(of canvas: Node) throws -> CGSize {
        let size = CGSize(width: canvas.points("cx"), height: canvas.points("cy"))
        guard (10...4096).contains(size.width), (10...4096).contains(size.height), max(size.width, size.height) / min(size.width, size.height) < 20 else {
            throw BreakdownError.resourceLimit
        }
        return size
    }

    func sampleText(page: Int) throws -> [String] {
        let (path, _) = try selection(page)
        return Array(try xml(path).all("t").map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count >= 2 }.prefix(8))
    }

    func render(page: Int) throws -> Result {
        let (path, canvas) = try selection(page)
        let size = try size(of: canvas)
        let slide = try xml(path)
        let rels = try relationships(path)
        let layoutPart = rels.values.first { $0.kind == "slideLayout" }?.path
        let layout = try layoutPart.map(xml)
        let masterPart = try layoutPart.flatMap { try relationships($0).values.first { $0.kind == "slideMaster" }?.path }
        let master = try masterPart.map(xml)
        if let masterPart, let theme = try relationships(masterPart).values.first(where: { $0.kind == "theme" }),
           let colors = try xml(theme.path).first("clrScheme") {
            for entry in colors.children {
                if let value = color(entry) { palette[entry.name] = value }
            }
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1600 / max(size.width, size.height)
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            let context = renderer.cgContext
            let bg = slide.first("bgPr") ?? layout?.first("bgPr") ?? master?.first("bgPr")
            (color(bg?.child("solidFill")) ?? .white).setFill()
            renderer.fill(CGRect(origin: .zero, size: size))
            guard let tree = slide.first("spTree") else { return }
            for shape in tree.children {
                let ph = shape.first("ph")
                let inherited = ph.flatMap { placeholder in
                    layout?.first("spTree")?.children.first { other in
                        guard let match = other.first("ph") else { return false }
                        return (match.attributes["idx"] ?? "0") == (placeholder.attributes["idx"] ?? "0")
                    }
                }
                draw(shape, inheritance: inherited, rels: rels, context: context)
            }
        }
        guard painted > 0, let data = image.pngData() else { throw BreakdownError.unsupportedFormat }
        var note = "DrawingML static preview of slide \(page). Text, pictures, tables and column charts use source coordinates. Font metrics can differ in PowerPoint; master decorations and effects are omitted."
        if !omissions.isEmpty { note += " Omitted or approximated: " + omissions.sorted().joined(separator: ", ") + "." }
        return Result(data: data, note: note)
    }

    private func color(_ node: Node?) -> UIColor? {
        if let value = node?.child("srgbClr")?.attributes["val"] ?? node?.child("sysClr")?.attributes["lastClr"],
           value.count == 6, let rgb = UInt32(value, radix: 16) {
            return UIColor(red: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        }
        if let key = node?.child("schemeClr")?.attributes["val"] { return palette[key] }
        return nil
    }

    private func draw(_ shape: Node, inheritance: Node?, rels: [String: Relation], context: CGContext) {
        if ["nvGrpSpPr", "grpSpPr", "extLst"].contains(shape.name) { return }
        guard let xf = shape.first("xfrm") ?? inheritance?.first("xfrm"),
              let off = xf.child("off"), let ext = xf.child("ext") else { omissions.insert(shape.name); return }
        let rect = CGRect(x: off.points("x"), y: off.points("y"), width: ext.points("cx"), height: ext.points("cy"))
        guard rect.width > 0, rect.height > 0 else { return }
        context.saveGState()
        defer { context.restoreGState() }
        let rotation = CGFloat(Double(xf.attributes["rot"] ?? "") ?? 0) / 60000 * .pi / 180
        context.translateBy(x: rect.midX, y: rect.midY)
        context.rotate(by: rotation)
        context.scaleBy(x: xf.attributes["flipH"] == "1" ? -1 : 1, y: xf.attributes["flipV"] == "1" ? -1 : 1)
        context.translateBy(x: -rect.midX, y: -rect.midY)
        switch shape.name {
        case "grpSp":
            guard let origin = xf.child("chOff"), let box = xf.child("chExt"), box.points("cx") > 0, box.points("cy") > 0 else { return }
            context.translateBy(x: rect.minX, y: rect.minY)
            context.scaleBy(x: rect.width / box.points("cx"), y: rect.height / box.points("cy"))
            context.translateBy(x: -origin.points("x"), y: -origin.points("y"))
            for sub in shape.children { draw(sub, inheritance: nil, rels: rels, context: context) }
        case "sp", "cxnSp":
            let props = shape.child("spPr")
            let geometry = props?.child("prstGeom")?.attributes["prst"]
            let path: UIBezierPath
            switch geometry {
            case "ellipse": path = UIBezierPath(ovalIn: rect)
            case "roundRect": path = UIBezierPath(roundedRect: rect, cornerRadius: min(rect.width, rect.height) * 0.1)
            case "line":
                path = UIBezierPath(); path.move(to: rect.origin); path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            default:
                path = UIBezierPath(rect: rect)
                if let geometry, geometry != "rect" { omissions.insert(geometry) }
            }
            if let fill = color(props?.child("solidFill")) { fill.setFill(); path.fill(); painted += 1 }
            if let stroke = color(props?.child("ln")?.child("solidFill")) {
                stroke.setStroke(); path.lineWidth = max(0.5, props?.child("ln")?.points("w") ?? 1); path.stroke(); painted += 1
            }
            if let body = shape.child("txBody") { drawText(body, rect: rect, defaultSize: shape.first("ph")?.attributes["type"] == "title" ? 30 : 18) }
        case "pic":
            guard let rid = shape.first("blip")?.attributes.first(where: { $0.key.hasSuffix(":embed") })?.value,
                  let part = rels[rid], let data = try? bytes(part.path, limit: 32 * 1024 * 1024), let image = UIImage(data: data) else {
                omissions.insert("picture"); return
            }
            if let crop = shape.first("srcRect") {
                let fraction = { (key: String) in CGFloat(Double(crop.attributes[key] ?? "0") ?? 0) / 100000 }
                let w = max(0.001, 1 - fraction("l") - fraction("r"))
                let h = max(0.001, 1 - fraction("t") - fraction("b"))
                context.clip(to: rect)
                image.draw(in: CGRect(x: rect.minX - rect.width * fraction("l") / w, y: rect.minY - rect.height * fraction("t") / h,
                                      width: rect.width / w, height: rect.height / h))
            } else { image.draw(in: rect) }
            painted += 1
        case "graphicFrame":
            if let table = shape.first("tbl") { drawTable(table, rect: rect) }
            else if let rid = shape.first("chart")?.relation, let target = rels[rid], let chart = try? xml(target.path) {
                drawChart(chart, rect: rect)
            } else { omissions.insert("diagram or embedded object") }
        default: omissions.insert(shape.name)
        }
    }

    private func drawText(_ body: Node, rect: CGRect, defaultSize: CGFloat) {
        let output = NSMutableAttributedString(string: "")
        for (index, p) in body.children.filter({ $0.name == "p" }).enumerated() {
            if index > 0 { output.append(NSAttributedString(string: "\n")) }
            let paragraph = NSMutableParagraphStyle()
            switch p.child("pPr")?.attributes["algn"] {
            case "ctr": paragraph.alignment = .center
            case "r": paragraph.alignment = .right
            default: paragraph.alignment = .left
            }
            if let bullet = p.child("pPr")?.child("buChar")?.attributes["char"] { output.append(NSAttributedString(string: bullet + " ")) }
            for run in p.children {
                if run.name == "br" { output.append(NSAttributedString(string: "\n")); continue }
                guard let text = run.child("t")?.text else { continue }
                let pr = run.child("rPr") ?? p.child("pPr")?.child("defRPr")
                let pointSize = CGFloat(Double(pr?.attributes["sz"] ?? "") ?? Double(defaultSize * 100)) / 100
                let size = min(400, max(1, pointSize))
                var font = pr?.child("latin")?.attributes["typeface"].flatMap { UIFont(name: $0, size: size) } ?? .systemFont(ofSize: size)
                var traits = font.fontDescriptor.symbolicTraits
                if pr?.attributes["b"] == "1" { traits.insert(.traitBold) }
                if pr?.attributes["i"] == "1" { traits.insert(.traitItalic) }
                if let descriptor = font.fontDescriptor.withSymbolicTraits(traits) { font = UIFont(descriptor: descriptor, size: size) }
                output.append(NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color(pr?.child("solidFill")) ?? .black, .paragraphStyle: paragraph]))
            }
        }
        guard output.length > 0 else { return }
        let insets = body.child("bodyPr")
        let left = insets?.attributes["lIns"] != nil ? insets!.points("lIns") : 7.2
        let top = insets?.attributes["tIns"] != nil ? insets!.points("tIns") : 3.6
        var box = rect.insetBy(dx: min(left, rect.width / 4), dy: min(top, rect.height / 4))
        let opt: NSStringDrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
        let height = output.boundingRect(with: CGSize(width: box.width, height: .greatestFiniteMagnitude), options: opt, context: nil).height
        if insets?.attributes["anchor"] == "ctr" { box.origin.y += max(0, (box.height - height) / 2) }
        if insets?.attributes["anchor"] == "b" { box.origin.y += max(0, box.height - height) }
        output.draw(with: box, options: opt, context: nil)
        painted += 1
    }

    private func drawTable(_ table: Node, rect: CGRect) {
        let columns = table.child("tblGrid")?.children.map { $0.points("w") } ?? []
        let rows = table.children.filter { $0.name == "tr" }
        let totalWidth = columns.reduce(0, +), totalHeight = rows.reduce(CGFloat.zero) { $0 + $1.points("h") }
        guard totalWidth > 0, totalHeight > 0 else { return }
        var y = rect.minY
        for (index, row) in rows.enumerated() {
            var x = rect.minX
            let height = rect.height * row.points("h") / totalHeight
            for (cell, col) in zip(row.children.filter { $0.name == "tc" }, columns) {
                let width = rect.width * col / totalWidth
                let box = CGRect(x: x, y: y, width: width, height: height)
                (color(cell.child("tcPr")?.child("solidFill")) ?? (index == 0 ? UIColor(white: 0.89, alpha: 1) : .white)).setFill()
                UIBezierPath(rect: box).fill()
                UIColor.lightGray.setStroke(); let path = UIBezierPath(rect: box); path.lineWidth = 0.5; path.stroke()
                if let body = cell.child("txBody") { drawText(body, rect: box, defaultSize: 15) }
                x += width
            }
            y += height
        }
        painted += 1
    }

    private func drawChart(_ chart: Node, rect: CGRect) {
        guard let plot = chart.first("barChart"), plot.child("barDir")?.attributes["val"] == "col",
              plot.child("grouping")?.attributes["val"] == "clustered" else { omissions.insert("unsupported chart"); return }
        let series = plot.children.filter { $0.name == "ser" }
        let values = series.map { $0.child("val")?.first("numCache")?.all("pt").map { Double($0.child("v")?.text ?? "") ?? 0 } ?? [] }
        let labels = series.first?.child("cat")?.first("strCache")?.all("pt").compactMap { $0.child("v")?.text } ?? []
        guard !labels.isEmpty, !values.isEmpty else { omissions.insert("uncached chart"); return }
        let largest = max(values.flatMap { $0 }.max() ?? 0, 0), smallest = min(values.flatMap { $0 }.min() ?? 0, 0)
        let scale = (rect.height - 32) / max(1, CGFloat(largest - smallest))
        let baseline = rect.minY + 10 + CGFloat(largest) * scale
        let step = rect.width / CGFloat(labels.count), bar = step * 0.72 / CGFloat(values.count)
        for (i, items) in values.enumerated() {
            for (j, value) in items.prefix(labels.count).enumerated() {
                let x = rect.minX + (CGFloat(j) + 0.14) * step + CGFloat(i) * bar
                let y = baseline - CGFloat(value) * scale
                (palette["accent\(i % 6 + 1)"] ?? .systemBlue).setFill()
                UIBezierPath(rect: CGRect(x: x, y: min(y, baseline), width: bar, height: abs(y - baseline))).fill()
            }
        }
        for (i, label) in labels.enumerated() {
            let p = NSMutableParagraphStyle(); p.alignment = .center
            (label as NSString).draw(in: CGRect(x: rect.minX + CGFloat(i) * step, y: rect.maxY - 21, width: step, height: 21),
                                     withAttributes: [.font: UIFont.systemFont(ofSize: 11), .paragraphStyle: p, .foregroundColor: UIColor.black])
        }
        omissions.insert("chart axis and legend styling")
        painted += 1
    }
}
