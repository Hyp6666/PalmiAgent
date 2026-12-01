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
