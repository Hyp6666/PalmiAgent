import Foundation

/// The extension only reads text-bearing OOXML parts. It never unpacks a package to disk.
enum OfficeExcerpt {
    static let extensions: Set<String> = ["docx", "pptx", "xlsx"]

    static func read(_ url: URL, ext: String, size: Int) throws -> String {
        guard size < 12_000_000 else { throw unavailable }
        let archive = try Archive(url: url, accessMode: .read)
        var parts: [Entry] = []
        for (index, entry) in archive.enumerated() {
            guard index < 2_048 else { throw unavailable }
            guard entry.type == .file else { continue }
            switch ext {
            case "docx" where entry.path == "word/document.xml": parts.append(entry)
            case "pptx" where entry.path.range(of: #"^ppt/slides/slide[0-9]+\.xml$"#, options: .regularExpression) != nil: parts.append(entry)
            case "xlsx" where entry.path == "xl/sharedStrings.xml" || entry.path.range(of: #"^xl/worksheets/sheet[0-9]+\.xml$"#, options: .regularExpression) != nil: parts.append(entry)
            default: continue
            }
        }
        var dictionary: [String] = []
        func parse(_ entry: Entry, strings: Bool = false) throws -> OfficeTextParser {
            let limit = 768 * 1024
            guard entry.uncompressedSize <= limit else { throw unavailable }
            var data = Data()
            _ = try archive.extract(entry, bufferSize: 16 * 1024) { chunk in
                guard data.count + chunk.count <= limit else { throw unavailable }
                data.append(chunk)
            }
            let parser = XMLParser(data: data)
            parser.shouldProcessNamespaces = true
            parser.shouldResolveExternalEntities = false
            let delegate = OfficeTextParser(strings: strings, dictionary: dictionary)
            parser.delegate = delegate
            guard parser.parse() || delegate.full else { throw unavailable }
            return delegate
        }
        if let index = parts.firstIndex(where: { $0.path == "xl/sharedStrings.xml" }) {
            dictionary = try parse(parts.remove(at: index), strings: true).strings
        }
        let ordered = parts.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        var result = ""
        for part in ordered.prefix(4) {
            try Task.checkCancellation()
            result += try parse(part).text + "\n"
            if result.count > 5_000 { break }
        }
        guard !result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw unavailable }
        return String(result.prefix(5_000))
    }

    static var unavailable: NSError {
        NSError(domain: "PalmiShare", code: 3, userInfo: [NSLocalizedDescriptionKey: ShareInbox.label("fileUnavailable")])
    }
}

private final class OfficeTextParser: NSObject, XMLParserDelegate {
    let collectingStrings: Bool
    let dictionary: [String]
    var text = ""
    var strings: [String] = []
    var full = false
    private var capture = false
    private var fragment = ""
    private var stringItem = ""
    private var sharedCell = false

    init(strings: Bool, dictionary: [String]) {
        collectingStrings = strings
        self.dictionary = dictionary
    }

    func parser(_ parser: XMLParser, foundInternalEntityDeclarationWithName name: String, value: String?) {
        parser.abortParsing()
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?,
                attributes attributeDict: [String: String] = [:]) {
        if elementName == "c" { sharedCell = attributeDict["t"] == "s" }
        if elementName == "si" { stringItem = "" }
        if elementName == "t" || elementName == "v" {
            fragment = ""
            capture = true
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if capture && fragment.count < 4_000 { fragment += string.prefix(4_000 - fragment.count) }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        switch elementName {
        case "t", "v":
            capture = false
            if collectingStrings { stringItem += fragment.prefix(max(0, 2_000 - stringItem.count)) }
            else if sharedCell && elementName == "v" {
                if let index = Int(fragment), dictionary.indices.contains(index) { text += dictionary[index] + " " }
            } else { text += fragment + " " }
        case "si": strings.append(stringItem)
        case "p", "row": text += "\n"
        case "c": sharedCell = false
        default: break
        }
        if text.utf8.count > 8_000 || strings.count == 512 {
            full = true
            parser.abortParsing()
        }
    }
}
