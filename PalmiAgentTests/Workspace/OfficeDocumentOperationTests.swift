import PDFKit
import UIKit
import XCTest
@testable import PalmiAgent

@MainActor
final class OfficeDocumentOperationTests: XCTestCase {
    func testPreviewPrintsHTMLMarkupAsFormattedText() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("html")
        defer { try? FileManager.default.removeItem(at: url) }
        try "<title>Review</title><h1>Project review</h1><p>可行性</p>".write(to: url, atomically: true, encoding: .utf8)
        let data = try await WorkspacePreviewContentLoader.exportPDF(at: url)
        let text = try XCTUnwrap(PDFDocument(data: data)?.string)
        XCTAssertTrue(text.contains("Project review"))
        XCTAssertFalse(text.contains("<h1>"))
    }

    func testHTMLPrintProducesSelectableVectorPagesAndPreservesRotationStampAndOrder() async throws {
        let source = """
        <html><head><title>Quarterly draft</title><meta name="author" content="Office QA">
        <meta name="palmi-header" content="Review"><meta name="palmi-footer" content="Page {page}/{pages}">
        <style>.next{break-before:page;page-break-before:always}</style></head><body>
        <h1>Alpha report</h1><section class="next"><h1>Omega report</h1></section></body></html>
        """
        let output = try await OfficePDFService.htmlPDF(source)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        try output.write(to: url)
        let doc = try XCTUnwrap(PDFDocument(data: output))
        XCTAssertEqual(doc.pageCount, 2)
        XCTAssertEqual(doc.documentAttributes?[PDFDocumentAttribute.authorAttribute] as? String, "Office QA")
        XCTAssertEqual(doc.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String, "Quarterly draft")
        let workspaceRoot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: workspaceRoot) }
        let workspace = WorkspaceManager(storageRootURL: workspaceRoot)
        _ = try workspace.createProject(named: "PDF metadata")
        try output.write(to: workspace.url(for: "report.pdf"))
        let breakdown = try await DocumentBreakdownService(workspaceManager: workspace)
            .breakDown(at: "report.pdf", start: 1, count: 1, items: [])
        XCTAssertTrue(breakdown.preview.contains("\"author\":\"Office QA\""))
        XCTAssertTrue(breakdown.preview.contains("Omega report"))
        XCTAssertTrue(doc.page(at: 1)?.string?.contains("Omega report") == true)
        XCTAssertTrue(doc.page(at: 1)?.string?.contains("Review") == true)
        XCTAssertTrue(doc.page(at: 1)?.string?.contains("Page 2/2") == true)
        let selection = OfficeDocumentOperation.PDFSource(path: "input.pdf", pages: [2, 1, 2], rotate: 90, stamp: "Proof", header: "Internal", footer: "{page} of {pages}")
        let merged = try OfficeDocumentOperation.compose([selection], resolve: { _ in url })
        let result = try XCTUnwrap(PDFDocument(data: merged))
        XCTAssertEqual(result.pageCount, 3)
        XCTAssertEqual(result.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String, "Quarterly draft")
        let first = try XCTUnwrap(result.page(at: 0))
        XCTAssertTrue(first.string?.contains("Omega report") == true)
        XCTAssertEqual(first.rotation, 90)
        XCTAssertTrue(first.annotations.contains(where: { $0.contents == "Proof" }))
        XCTAssertTrue(first.annotations.contains(where: { $0.contents == "Internal" }))
        XCTAssertTrue(first.annotations.contains(where: { $0.contents == "1 of 3" }))
        XCTAssertEqual(doc.page(at: 1)?.rotation, 0)
    }

    func testEmbeddedPythonAndSelectedSlideRendering() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let workspace = WorkspaceManager(storageRootURL: root)
        _ = try workspace.createProject(named: "Office QA")
        let python = PythonNotebookSandboxService(workspaceManager: workspace)
        _ = try await python.runInlineScript("""
        from openpyxl import Workbook, load_workbook
        from openpyxl.chart import BarChart, Reference
        from palmi_office import create_slides, atomic_output
        create_slides("deck.pptx", [
            {"title":"FIRST PAGE"},
            {"title":"SECOND PAGE","notes":"Requested page", "elements":[
                {"type":"text","text":"ORANGE","font_size":80,"color":"EE6500","bold":True,"box":[1,1.5,10,2]},
                {"type":"table","rows":[["Q1","Q2"],[10,12]],"box":[1,4,4,2]},
                {"type":"chart","categories":["Q1","Q2"],"series":[{"name":"Units","values":[10,12]}],"box":[6,4,5,2.5]}]}
        ])
        book = Workbook()
        ws = book.active
        ws.append(["Quarter","Value"])
        ws.append(["Q1",10])
        ws.append(["Q2",12])
        ws["B5"] = "=SUM(B2:B3)"
        chart = BarChart()
        chart.add_data(Reference(ws, min_col=2, min_row=1, max_row=3), titles_from_data=True)
        ws.add_chart(chart,"D2")
        with atomic_output("book.xlsx") as temp:
            book.save(temp)
        reopened = load_workbook("book.xlsx")
        assert reopened.active["B5"].value == "=SUM(B2:B3)" and len(reopened.active._charts) == 1
        """)
        var method = ""
        let url = try await OfficeDocumentOperation.execute(operation: "render_page", content: #"{"source":"deck.pptx","page":2}"#,
                                                            path: "review/page.png", workspaceManager: workspace,
                                                            report: { method = $0 })
        let image = try XCTUnwrap(UIImage(data: Data(contentsOf: url))?.cgImage)
        XCTAssertGreaterThan(image.width, 400)
        XCTAssertFalse(method.isEmpty)
        print("Office slide renderer: " + method)
        let artifact = XCTAttachment(image: UIImage(cgImage: image))
        artifact.name = "Selected slide 2"
        artifact.lifetime = .keepAlways
        add(artifact)
        XCTAssertGreaterThan(try orangePixelCount(image), 8, "Only slide two contains this saturated orange.")

        let source = try workspace.url(for: "deck.pptx")
        if method.hasPrefix("Native WebKit") {
            let isolated = root.appendingPathComponent("isolated.pptx")
            try FileManager.default.copyItem(at: source, to: isolated)
            try OfficeSlidePreview.selectSlide(in: isolated, page: 2)
            let canvas = try OfficeSlideDrawing(url: source).canvasSize(page: 2)
            let printed = try await OfficePDFService.printPresentation(at: isolated, size: canvas)
            let native = try XCTUnwrap(PDFDocument(data: printed)?.page(at: 0))
            let normalized = (native.string ?? "").split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
            XCTAssertTrue(normalized.contains("SECOND PAGE") && normalized.contains("ORANGE"), normalized)
            XCTAssertFalse(normalized.contains("FIRST PAGE"))
            let attachment = XCTAttachment(data: printed, uniformTypeIdentifier: "com.adobe.pdf")
            attachment.name = "Native selected slide"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        let first = try OfficeSlideDrawing(url: source).render(page: 1)
        let second = try OfficeSlideDrawing(url: source).render(page: 2)
        XCTAssertEqual(try orangePixelCount(XCTUnwrap(UIImage(data: first.data)?.cgImage)), 0)
        XCTAssertGreaterThan(try orangePixelCount(XCTUnwrap(UIImage(data: second.data)?.cgImage)), 50)
        XCTAssertTrue(second.note.contains("axis"))
    }

    private func orangePixelCount(_ image: CGImage) throws -> Int {
        let width = 240, height = 135
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        try bytes.withUnsafeMutableBytes { raw in
            let bitmap = try XCTUnwrap(CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                                  bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
            bitmap.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        return stride(from: 0, to: bytes.count, by: 4).filter {
            bytes[$0] > 170 && bytes[$0 + 1] > 48 && bytes[$0 + 1] < 170 && bytes[$0 + 2] < 65
        }.count
    }

    func testQuickEditPreservesBOMAndRejectsStaleChanges() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let bytes = Data([0xFF, 0xFE]) + (try XCTUnwrap("行\r\n".data(using: .utf16LittleEndian)))
        try bytes.write(to: url)
        let edit = try WorkspaceEditableText(url: url)
        try edit.save("改\r\n", at: url)
        XCTAssertEqual(try Data(contentsOf: url), Data([0xFF, 0xFE]) + (try XCTUnwrap("改\r\n".data(using: .utf16LittleEndian))))
        XCTAssertThrowsError(try edit.save("stale", at: url))
    }
}
