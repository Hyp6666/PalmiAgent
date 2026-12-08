import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import Vision

enum ShareContent {
    static func load(_ provider: NSItemProvider, into folder: URL) async throws -> SharedSource {
        let identifiers = provider.registeredTypeIdentifiers
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier),
           let source = try await sharedFileURL(provider, into: folder) { return source }
        if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
           let url = try await urlItem(provider, type: .url), !url.isFileURL {
            return SharedSource(id: UUID(), kind: .link, title: url.host ?? url.absoluteString,
                                type: UTType.url.identifier, text: url.absoluteString)
        }
        if let type = identifiers.compactMap({ UTType($0) }).first(where: { $0.conforms(to: .image) }) {
            return try await file(provider, type: type, into: folder)
        }
        if provider.canLoadObject(ofClass: NSString.self), provider.suggestedName == nil,
           provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
            let string: String = try await withCheckedThrowingContinuation { continuation in
                _ = provider.loadObject(ofClass: NSString.self) { object, error in
                    if let string = object as? String { continuation.resume(returning: string) }
                    else { continuation.resume(throwing: error ?? CocoaError(.fileReadUnknown)) }
                }
            }
            if string.utf8.count > 16_384 {
                let source = SharedSource(id: UUID(), kind: .text, title: "Text.txt", type: UTType.plainText.identifier,
                                          text: String(string.prefix(4_000)), hasFile: true)
                try string.write(to: folder.appendingPathComponent(source.id.uuidString), atomically: true, encoding: .utf8)
                return source
            }
            return SharedSource(id: UUID(), kind: .text, title: String(string.prefix(60)),
                                type: UTType.plainText.identifier, text: string)
        }
        guard let type = identifiers.compactMap({ UTType($0) }).first(where: { $0.conforms(to: .data) }) else {
            throw CocoaError(.fileReadUnsupportedScheme)
        }
        return try await file(provider, type: type, into: folder)
    }

    private static func sharedFileURL(_ provider: NSItemProvider, into folder: URL) async throws -> SharedSource? {
        try await withCheckedThrowingContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) { value, error in
                let url = (value as? URL) ?? (value as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
                guard let url, url.isFileURL else {
                    if let error { continuation.resume(throwing: error) } else { continuation.resume(returning: nil) }
                    return
                }
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                do {
                    let type = (try? url.resourceValues(forKeys: [.contentTypeKey]).contentType) ?? UTType(filenameExtension: url.pathExtension) ?? .data
                    let source = SharedSource(id: UUID(), kind: type.conforms(to: .image) ? .image : .file,
                                              title: url.lastPathComponent, type: type.identifier, hasFile: true)
                    try copyRegularFile(url, to: folder.appendingPathComponent(source.id.uuidString))
                    continuation.resume(returning: source)
                } catch { continuation.resume(throwing: error) }
            }
        }
    }

    private static func urlItem(_ provider: NSItemProvider, type: UTType) async throws -> URL? {
        try await withCheckedThrowingContinuation { continuation in
            provider.loadItem(forTypeIdentifier: type.identifier) { value, error in
                if let error { continuation.resume(throwing: error) }
                else if let data = value as? Data { continuation.resume(returning: URL(dataRepresentation: data, relativeTo: nil)) }
                else { continuation.resume(returning: value as? URL) }
            }
        }
    }

    private static func copyRegularFile(_ url: URL, to destination: URL) throws {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else { throw CocoaError(.fileReadUnsupportedScheme) }
        try FileManager.default.copyItem(at: url, to: destination)
    }

    private static func file(_ provider: NSItemProvider, type: UTType, into folder: URL) async throws -> SharedSource {
        let name = provider.suggestedName
        return try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, error in
                guard let url else { continuation.resume(throwing: error ?? CocoaError(.fileReadUnknown)); return }
                let id = UUID()
                do {
                    try copyRegularFile(url, to: folder.appendingPathComponent(id.uuidString))
                    var title = name ?? url.lastPathComponent
                    if (title as NSString).pathExtension.isEmpty, let ext = type.preferredFilenameExtension { title += "." + ext }
                    continuation.resume(returning: SharedSource(id: id, kind: type.conforms(to: .image) ? .image : .file,
                                                                title: title, type: type.identifier, hasFile: true))
                } catch { continuation.resume(throwing: error) }
            }
        }
    }

    static func thumbnail(at url: URL, pixels: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceThumbnailMaxPixelSize: pixels]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    @concurrent static func modelImage(at url: URL) async throws -> Data {
        try Task.checkCancellation()
        guard let image = thumbnail(at: url, pixels: 1152) else { throw CocoaError(.fileReadCorruptFile) }
        let bytes = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(bytes, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw CocoaError(.fileWriteUnknown) }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.74] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
        return bytes as Data
    }

    @concurrent static func context(for source: SharedSource, folder: URL, ocrOnly: Bool) async throws -> String {
        try Task.checkCancellation()
        let url = folder.appendingPathComponent(source.id.uuidString)
        switch source.kind {
        case .text: return String(source.text.prefix(5_000))
        case .link:
            guard let link = URL(string: source.text), ["http", "https"].contains(link.scheme?.lowercased() ?? "") else { return source.text }
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 12
            let session = URLSession(configuration: config)
            defer { session.invalidateAndCancel() }
            let (bytes, response) = try await session.bytes(from: link)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  response.mimeType?.hasPrefix("text/") == true else { throw URLError(.cannotDecodeContentData) }
            var data = Data()
            for try await byte in bytes {
                if data.count >= 128 * 1024 { break }
                data.append(byte)
            }
            let content = String(decoding: data, as: UTF8.self)
                .replacingOccurrences(of: #"(?is)<(script|style)\b[^>]*>.*?</\1>"#, with: " ", options: .regularExpression)
                .replacingOccurrences(of: #"<[^>]*>"#, with: " ", options: .regularExpression)
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                .replacingOccurrences(of: "&amp;", with: "&")
            return source.text + "\n" + String(content.prefix(5_000))
        case .file:
            let type = UTType(source.type) ?? UTType(filenameExtension: (source.title as NSString).pathExtension) ?? .data
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            let metadata = "\(source.title) · \(type.localizedDescription ?? type.identifier) · \(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))"
            let ext = (source.title as NSString).pathExtension.lowercased()
            if OfficeExcerpt.extensions.contains(ext) {
                do { return metadata + "\n" + (try OfficeExcerpt.read(url, ext: ext, size: size)) }
                catch is CancellationError { throw CancellationError() }
                catch { throw OfficeExcerpt.unavailable }
            }
            if type.conforms(to: .text) || type.conforms(to: .json) || type.conforms(to: .xml) {
                let handle = try FileHandle(forReadingFrom: url)
                defer { try? handle.close() }
                return metadata + "\n" + String(decoding: try handle.read(upToCount: 8192) ?? Data(), as: UTF8.self)
            }
            if type.conforms(to: .pdf), size < 12_000_000, let pdf = PDFDocument(url: url) {
                let text = (0..<min(pdf.pageCount, 4)).compactMap { pdf.page(at: $0)?.string.map { String($0.prefix(1500)) } }
                return metadata + "\n" + text.joined(separator: "\n")
            }
            throw OfficeExcerpt.unavailable
        case .image:
            guard let image = thumbnail(at: url, pixels: 1440) else { throw CocoaError(.fileReadCorruptFile) }
            let ocr = VNRecognizeTextRequest()
            ocr.automaticallyDetectsLanguage = true
            let handler = VNImageRequestHandler(cgImage: image)
            try handler.perform([ocr])
            let text = ocr.results?.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n") ?? ""
            if ocrOnly { return text }
            let classify = VNClassifyImageRequest()
            try handler.perform([classify])
            let labels = classify.results?.filter { $0.confidence > 0.25 }.prefix(6).map(\.identifier) ?? []
            return ([source.title] + labels + [text]).joined(separator: "\n")
        }
    }
}
