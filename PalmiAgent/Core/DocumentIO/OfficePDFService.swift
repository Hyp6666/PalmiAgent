import Foundation
import CryptoKit
import PDFKit
import QuickLookThumbnailing
import UIKit
import WebKit

/// A WebKit print formatter paginates the DOM, preserving text and vector paths.
@MainActor
enum OfficePDFService {
    static func styledTextPDF(_ text: String, title: String, markdown: Bool) async throws -> Data {
        let body = markdown
            ? MarkdownAttributedTextRenderer.markdownToHTML(text)
            : "<pre class='plain'>" + escaped(text) + "</pre>"
        return try await htmlPDF("""
        <title>\(escaped(title))</title><meta name="palmi-footer" content="{page} / {pages}">
        <style>
        body{font:13pt/1.52 -apple-system,sans-serif;color:#182431}header{font:600 21pt -apple-system;
        border-bottom:2pt solid #287a78;padding-bottom:12pt;margin-bottom:20pt}h1,h2,h3{break-after:avoid}
        h1{font-size:20pt}h2{font-size:16pt;color:#225461}p{orphans:3;widows:3}
        pre,code{font-family:ui-monospace,monospace;background:#f1f4f5}pre{padding:8pt;white-space:pre-wrap}
        .plain{background:none;padding:0}td,th{border:0.6pt solid #b7c5ca;padding:5pt}
        th{background:#e4eff0}table{border-collapse:collapse;max-width:100%}tr,img{break-inside:avoid}
        img{max-width:100%}blockquote{margin-left:0;border-left:3pt solid #538c88;padding-left:10pt}
        </style><header>\(escaped(title))</header>\(body)
        """)
    }

    static func htmlPDF(_ html: String) async throws -> Data {
        let pageSize = CGSize(width: 595.28, height: 841.89)
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let renderer = PaperRenderer(pageSize: pageSize)
        let view = WKWebView(frame: renderer.printableRect, configuration: config)
        // Imported HTML may contain external resources. Printing is an offline operation.
        let policy = "default-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src data:; base-uri 'none'; form-action 'none'"
        let loader = PrintNavigation()
        try await loader.load("<meta charset='utf-8'><meta http-equiv='Content-Security-Policy' content=\"\(policy)\">" + html, in: view)
        defer { view.stopLoading() }
        let metadata = try await view.callAsyncJavaScript("""
            const meta = name => document.querySelector('meta[name="' + name + '"]')?.content || '';
            return {title: document.title, author: meta('author'), subject: meta('description'),
                    header: meta('palmi-header'), footer: meta('palmi-footer')};
            """, arguments: [:], in: nil, contentWorld: .defaultClient) as? [String: String] ?? [:]
        renderer.header = metadata["header"] ?? ""
        renderer.footer = metadata["footer"] ?? ""
        renderer.headerHeight = renderer.header.isEmpty ? 0 : 18
        renderer.footerHeight = renderer.footer.isEmpty ? 0 : 18
        let format = UIGraphicsPDFRendererFormat()
        var attributes: [String: Any] = [kCGPDFContextCreator as String: "Palmi"]
        for (name, key) in [("title", kCGPDFContextTitle), ("author", kCGPDFContextAuthor), ("subject", kCGPDFContextSubject)] {
            if let value = metadata[name], !value.isEmpty { attributes[key as String] = value }
        }
        format.documentInfo = attributes
        view.layoutIfNeeded()
        return try printPDF(view: view, renderer: renderer, format: format)
    }

    /// iOS provides a WebKit Office document content provider independently of thumbnail extensions.
    static func printPresentation(at url: URL, size: CGSize) async throws -> Data {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        let rules = #"[{"trigger":{"url-filter":"^https?://"},"action":{"type":"block"}}]"#
        let offline = try await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "palmi-office-offline", encodedContentRuleList: rules)
        if let offline { config.userContentController.add(offline) }
        let page = PaperRenderer(pageSize: size, margins: .zero)
        let view = WKWebView(frame: page.paperRect, configuration: config)
        let loader = PrintNavigation()
        try await loader.loadFile(url, in: view)
        defer { view.stopLoading() }
        view.layoutIfNeeded()
        return try printPDF(view: view, renderer: page, format: UIGraphicsPDFRendererFormat())
    }

    private static func printPDF(view: WKWebView, renderer: PaperRenderer, format: UIGraphicsPDFRendererFormat) throws -> Data {
        renderer.addPrintFormatter(view.viewPrintFormatter(), startingAtPageAt: 0)
        let count = renderer.numberOfPages
        guard (1...1500).contains(count) else { throw AppError.operationFailed("Invalid print page count: \(count)") }
        renderer.prepare(forDrawingPages: NSRange(location: 0, length: count))
        try Task.checkCancellation()
        return UIGraphicsPDFRenderer(bounds: renderer.paperRect, format: format).pdfData { context in
            for page in 0..<count {
                context.beginPage()
                renderer.drawPage(at: page, in: renderer.paperRect)
            }
        }
    }

    private static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    private final class PaperRenderer: UIPrintPageRenderer {
        let size: CGSize
        let margins: CGSize
        init(pageSize: CGSize, margins: CGSize = CGSize(width: 38, height: 42)) {
            self.size = pageSize
            self.margins = margins
            super.init()
        }
        var header = ""
        var footer = ""

        override func drawHeaderForPage(at pageIndex: Int, in headerRect: CGRect) {
            drawLabel(header, page: pageIndex, rect: headerRect, align: .left)
        }

        override func drawFooterForPage(at pageIndex: Int, in footerRect: CGRect) {
            drawLabel(footer, page: pageIndex, rect: footerRect, align: .right)
        }

        private func drawLabel(_ label: String, page: Int, rect: CGRect, align: NSTextAlignment) {
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = align
            let text = label.replacingOccurrences(of: "{page}", with: String(page + 1))
                .replacingOccurrences(of: "{pages}", with: String(numberOfPages))
            (text as NSString).draw(in: rect, withAttributes: [
                .font: UIFont.systemFont(ofSize: 9), .foregroundColor: UIColor.darkGray, .paragraphStyle: paragraph
            ])
        }

        override var paperRect: CGRect { CGRect(origin: .zero, size: size) }
        override var printableRect: CGRect { paperRect.insetBy(dx: margins.width, dy: margins.height) }
    }

    private final class PrintNavigation: NSObject, WKNavigationDelegate {
        private var pending: CheckedContinuation<Void, Error>?

        private var allowedFile: URL?

        func loadFile(_ url: URL, in webView: WKWebView) async throws {
            allowedFile = url
            try await navigate(in: webView) { webView.loadFileURL(url, allowingReadAccessTo: url) }
        }

        func load(_ html: String, in webView: WKWebView) async throws {
            try await navigate(in: webView) { webView.loadHTMLString(html, baseURL: nil) }
        }

        private func navigate(in webView: WKWebView, start: () -> WKNavigation?) async throws {
            webView.navigationDelegate = self
            defer { webView.navigationDelegate = nil }
            let timeout = Task {
                try await Task.sleep(for: .seconds(30))
                finish(.failure(URLError(.timedOut)))
                webView.stopLoading()
            }
            defer { timeout.cancel() }
            try await withTaskCancellationHandler {
                try Task.checkCancellation()
                try await withCheckedThrowingContinuation { continuation in
                    pending = continuation
                    _ = start()
                }
            } onCancel: {
                Task { @MainActor in
                    self.finish(.failure(CancellationError()))
                    webView.stopLoading()
                }
            }
        }

        private func finish(_ result: Result<Void, Error>) {
            let continuation = pending
            pending = nil
            continuation?.resume(with: result)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish(.success(())) }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish(.failure(error)) }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finish(.failure(error)) }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { finish(.failure(URLError(.cannotDecodeContentData))) }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            decisionHandler(action.request.url?.absoluteString == "about:blank" || (allowedFile != nil && action.request.url == allowedFile) ? .allow : .cancel)
        }
    }
}

@MainActor
enum OfficeDocumentOperation {
    static let names = ["render_pdf", "compose_pdf", "render_page"]

    private struct OutputKey: Hashable {
        let url: URL
        let session: WorkspaceSelection
    }
    private static var outputVersions: [OutputKey: SHA256.Digest] = [:]

    private static func version(_ url: URL) throws -> SHA256.Digest? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return SHA256.hash(data: try Data(contentsOf: url, options: .mappedIfSafe))
    }

    private static func decode<T: Decodable>(_ type: T.Type, content: String, example: String) throws -> T {
        do { return try JSONDecoder().decode(type, from: Data(content.utf8)) }
        catch { throw AppError.invalidState("Supply JSON in content, for example " + example) }
    }

    struct PDFSource: Decodable {
        let path: String
        let pages: [Int]?
        let rotate: Int?
        let stamp: String?
        var header: String? = nil
        var footer: String? = nil
    }

    private struct Composition: Decodable { let sources: [PDFSource] }
    private struct Preview: Decodable { let source: String; let page: Int }

    static func execute(operation: String, content: String, path: String, workspaceManager: WorkspaceManager, report: (String) -> Void = { _ in }) async throws -> URL {
        let root = try workspaceManager.ensureWorkspace().standardizedFileURL.resolvingSymlinksInPath()
        func file(_ relative: String) throws -> URL {
            let url = try workspaceManager.url(for: relative).standardizedFileURL.resolvingSymlinksInPath()
            guard !relative.hasPrefix("/"), url.pathComponents.count > root.pathComponents.count,
                  url.pathComponents.starts(with: root.pathComponents) else { throw RawTextReadError.outsideWorkspace }
            return url
        }
        let target = try file(path)
        guard target.pathExtension.lowercased() == (operation == "render_page" ? "png" : "pdf") else {
            throw AppError.invalidState("The output extension must match the document operation.")
        }
        let original = try version(target)
        let key = try OutputKey(url: target, session: workspaceManager.currentSelection())
        func checkOverwrite(readsTarget: Bool = false) throws {
            if let original, outputVersions[key] != original && !readsTarget {
                throw AppError.invalidState("Output already exists. Choose a new output path to preserve this file.")
            }
        }
        let output: Data
        switch operation {
        case "render_pdf":
            try checkOverwrite()
            output = try await OfficePDFService.htmlPDF(content)
        case "compose_pdf":
            let spec = try decode(Composition.self, content: content, example: #"{"sources":[{"path":"source.pdf","pages":[2,1]}]}"#)
            try checkOverwrite(readsTarget: spec.sources.contains { try file($0.path) == target })
            output = try compose(spec.sources, resolve: file)
        case "render_page":
            let spec = try decode(Preview.self, content: content, example: #"{"source":"slides.pptx","page":2}"#)
            try checkOverwrite()
            let source = try file(spec.source)
            guard spec.page > 0 else { throw AppError.invalidState("Page numbers start at 1.") }
            if source.pathExtension.lowercased() == "pdf" {
                let document = try pdf(at: source)
                guard let page = spec.page <= document.pageCount ? document.page(at: spec.page - 1) : nil else {
                    throw AppError.invalidState("Page outside the PDF.")
                }
                let box = page.bounds(for: .cropBox)
                let size = box.size.applying(CGAffineTransform(scaleX: 1600 / max(1, box.width, box.height), y: 1600 / max(1, box.width, box.height)))
                guard let data = page.thumbnail(of: size, for: .cropBox).pngData() else { throw BreakdownError.unsupportedFormat }
                output = data
            } else {
                guard ["pptx", "pptm", "ppsx"].contains(source.pathExtension.lowercased()) else { throw BreakdownError.unsupportedFormat }
                let preview = try await OfficeSlidePreview.png(at: source, page: spec.page)
                output = preview.data
                report(preview.note)
            }
        default:
            throw AppError.invalidState("Unknown document operation.")
        }
        try Task.checkCancellation()
        guard try file(path) == target, try version(target) == original else { throw RawTextReadError.fileChanged }
        if original != nil {
            try output.write(to: target, options: .atomic)
        } else {
            let parent = target.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            let staged = parent.appendingPathComponent(".palmi-" + UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: staged) }
            try output.write(to: staged, options: .withoutOverwriting)
            // Install a complete file only if a concurrent writer hasn't created this path.
            try FileManager.default.linkItem(at: staged, to: target)
        }
        if outputVersions.count >= 256, let first = outputVersions.keys.first { outputVersions.removeValue(forKey: first) }
        outputVersions[key] = SHA256.hash(data: output)
        try workspaceManager.touchActiveThread()
        return target
    }

    private static func pdf(at url: URL) throws -> PDFDocument {
        guard let document = PDFDocument(url: url) else { throw BreakdownError.unsupportedFormat }
        guard !document.isLocked else { throw BreakdownError.passwordRequired }
        return document
    }

    static func compose(_ sources: [PDFSource], resolve: (String) throws -> URL) throws -> Data {
        let result = PDFDocument()
        var labels: [(PDFPage, String?, String?)] = []
        for source in sources {
            let document = try pdf(at: resolve(source.path))
            if result.pageCount == 0 { result.documentAttributes = document.documentAttributes }
            guard document.pageCount > 0, (source.rotate ?? 0).isMultiple(of: 90) else {
                throw AppError.invalidState("Each source needs pages and rotations in 90-degree increments.")
            }
            let pages = source.pages ?? Array(1...document.pageCount)
            guard !pages.isEmpty, pages.count <= 1500 - result.pageCount else { throw BreakdownError.resourceLimit }
            for number in pages {
                try Task.checkCancellation()
                guard (1...document.pageCount).contains(number), let original = document.page(at: number - 1),
                      let page = original.copy() as? PDFPage else { throw AppError.invalidState("Page outside the PDF.") }
                page.rotation = (page.rotation + (source.rotate ?? 0) % 360 + 360) % 360
                if let text = source.stamp, !text.isEmpty {
                    annotate(text, on: page, header: false, align: .right, size: 15)
                }
                result.insert(page, at: result.pageCount)
                labels.append((page, source.header, source.footer))
            }
        }
        for (index, label) in labels.enumerated() {
            for (text, header) in [(label.1, true), (label.2, false)] {
                guard let text, !text.isEmpty else { continue }
                let expanded = text.replacingOccurrences(of: "{page}", with: String(index + 1))
                    .replacingOccurrences(of: "{pages}", with: String(result.pageCount))
                annotate(expanded, on: label.0, header: header, align: .left, size: 10)
            }
        }
        guard result.pageCount > 0, let output = result.dataRepresentation() else { throw BreakdownError.unsupportedFormat }
        return output
    }

    private static func annotate(_ text: String, on page: PDFPage, header: Bool, align: NSTextAlignment, size: CGFloat) {
        let transform = page.transform(for: .cropBox)
        let bounds = page.bounds(for: .cropBox).applying(transform).insetBy(dx: 18, dy: 18)
        let rect = CGRect(x: bounds.minX, y: header ? bounds.maxY - 23 : bounds.minY, width: bounds.width, height: 23)
        let annotation = PDFAnnotation(bounds: rect.applying(transform.inverted()), forType: .freeText, withProperties: nil)
        if page.rotation != 0 { annotation.setValue(page.rotation, forAnnotationKey: PDFAnnotationKey(rawValue: "/Rotate")) }
        annotation.font = .boldSystemFont(ofSize: size)
        annotation.fontColor = .darkGray
        annotation.color = .clear
        annotation.alignment = align
        annotation.contents = text
        page.addAnnotation(annotation)
    }

}
