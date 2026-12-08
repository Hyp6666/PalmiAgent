import PDFKit
import Foundation
import QuickLookThumbnailing
import UIKit

/// Quick Look thumbnails the first slide. Give it a private copy whose slide list contains
/// only the requested slide. Keep the original masters, relationships, charts and media.
@MainActor
enum OfficeSlidePreview {
    static func png(at source: URL, page: Int) async throws -> OfficeSlideDrawing.Result {
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            .appendingPathExtension(source.pathExtension)
        defer { try? FileManager.default.removeItem(at: copy) }
        try FileManager.default.copyItem(at: source, to: copy)
        try selectSlide(in: copy, page: page)
        let drawing = try OfficeSlideDrawing(url: source)
        let expectedText = try drawing.sampleText(page: page)
        let canvas = try drawing.canvasSize(page: page)
        let scale = 1600 / max(canvas.width, canvas.height)
        let thumbnailSize = canvas.applying(.init(scaleX: scale, y: scale))
        if let printed = try? await OfficePDFService.printPresentation(at: copy, size: canvas),
           let document = PDFDocument(data: printed), document.pageCount == 1, let slide = document.page(at: 0) {
            let text = (slide.string ?? "").split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            let nativeImage = slide.thumbnail(of: thumbnailSize, for: .cropBox)
            let matchesSource = expectedText.contains {
                text.localizedCaseInsensitiveContains($0.split(whereSeparator: { $0.isWhitespace }).joined(separator: " "))
            }
            if (matchesSource || (expectedText.isEmpty && hasVisibleContent(nativeImage))), let data = nativeImage.pngData() {
                return .init(data: data, note: "Native WebKit PowerPoint preview, slide " + String(page) + ".")
            }
        }
        try Task.checkCancellation()
        let request = QLThumbnailGenerator.Request(fileAt: copy, size: CGSize(width: 1600, height: 1600),
                                                   scale: 1, representationTypes: .thumbnail)
        request.iconMode = false
        do {
            let result = try await ThumbnailRequest().run(request)
            guard result.type == .thumbnail, let data = result.uiImage.pngData() else { throw BreakdownError.unsupportedFormat }
            return .init(data: data, note: "Native Quick Look PowerPoint preview, slide " + String(page) + ".")
        } catch {
            try Task.checkCancellation()
            return try drawing.render(page: page)
        }
    }

    /// Image-only slides have no text to verify. Reject a blank native print surface.
    private static func hasVisibleContent(_ image: UIImage) -> Bool {
        guard let bitmap = image.cgImage else { return false }
        var gray = [UInt8](repeating: 255, count: 32 * 32)
        gray.withUnsafeMutableBytes { raw in
            let context = CGContext(data: raw.baseAddress, width: 32, height: 32, bitsPerComponent: 8,
                                    bytesPerRow: 32, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
            context?.draw(bitmap, in: CGRect(x: 0, y: 0, width: 32, height: 32))
        }
        return gray.contains { $0 < 225 }
    }

    private final class ThumbnailRequest {
        private var continuation: CheckedContinuation<QLThumbnailRepresentation, Error>?

        func run(_ request: QLThumbnailGenerator.Request) async throws -> QLThumbnailRepresentation {
            let generator = QLThumbnailGenerator.shared
            let timer = Task {
                try await Task.sleep(for: .seconds(8))
                finish(.failure(URLError(.timedOut)))
                generator.cancel(request)
            }
            defer { timer.cancel() }
            return try await withTaskCancellationHandler {
                try Task.checkCancellation()
                return try await withCheckedThrowingContinuation { pending in
                    continuation = pending
                    generator.generateBestRepresentation(for: request) { image, error in
                        Task { @MainActor in
                            if let image { self.finish(.success(image)) }
                            else { self.finish(.failure(error ?? BreakdownError.unsupportedFormat)) }
                        }
                    }
                }
            } onCancel: {
                Task { @MainActor in
                    self.finish(.failure(CancellationError()))
                    generator.cancel(request)
                }
            }
        }

        private func finish(_ result: Swift.Result<QLThumbnailRepresentation, Error>) {
            continuation?.resume(with: result)
            continuation = nil
        }
    }

    static func selectSlide(in copy: URL, page: Int) throws {
        let archive = try Archive(url: copy, accessMode: .update)
        _ = try ZIPPackageReader.validatedEntries(in: archive)
        let path = "ppt/presentation.xml"
        guard let entry = archive[path], entry.uncompressedSize <= BreakdownBudget.maximumXMLPartBytes else {
            throw BreakdownError.unsupportedFormat
        }
        var source = Data()
        _ = try archive.extract(entry) { source.append($0) }
        let index = SlideIndexWriter(selected: page)
        let parser = XMLParser(data: source)
        parser.delegate = index
        parser.shouldResolveExternalEntities = false
        guard parser.parse(), page > 0, page <= index.count else { throw AppError.invalidState("Slide outside the presentation.") }
        try archive.remove(entry)
        let bytes = Data(index.output.utf8)
        try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(bytes.count),
                             compressionMethod: .deflate) { position, count in
            bytes.subdata(in: Int(position)..<(Int(position) + count))
        }
        for old in Array(archive).filter({ $0.path.lowercased().hasPrefix("docprops/thumbnail.") }) {
            if let entry = archive[old.path] { try archive.remove(entry) }
        }
    }

    private final class SlideIndexWriter: NSObject, XMLParserDelegate {
        let selected: Int
        var count = 0
        var output = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
        var stack: [String] = []
        var skipDepth: Int?

        init(selected: Int) { self.selected = selected }

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            let localName = String(elementName.split(separator: ":").last ?? "")
            if localName == "sldId", stack.last == "sldIdLst" {
                count += 1
                if count != selected { skipDepth = stack.count }
            }
            stack.append(localName)
            guard skipDepth == nil else { return }
            output += "<" + elementName
            for (key, value) in attributeDict {
                output += " " + key + "=\"" + escaped(value).replacingOccurrences(of: "\"", with: "&quot;") + "\""
            }
            output += ">"
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            if skipDepth == nil { output += "</" + elementName + ">" }
            stack.removeLast()
            if skipDepth == stack.count { skipDepth = nil }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if skipDepth == nil { output += escaped(string) }
        }

        private func escaped(_ value: String) -> String {
            value.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
        }
    }
}
