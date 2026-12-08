import CryptoKit
import Foundation

/// Only fingerprints and delivered line ranges survive a call. Text lives in the
/// tool transcript and can be requested again after context compaction.
actor WorkspaceTextHarness {
    private struct Key: Hashable {
        let session: WorkspaceSelection
        let url: URL
    }

    private struct Receipt {
        let digest: SHA256.Digest
        var lines = IndexSet()
    }

    private var receipts: [Key: Receipt] = [:]

    func read(url: URL, session: WorkspaceSelection, startLine: Int, limit: Int, force: Bool) throws -> String {
        guard startLine >= 1, (1...500).contains(limit) else {
            throw AppError.invalidState("Use start_line >= 1 and limit in 1...500.")
        }
        let snapshot = try WorkspaceTextSnapshot(url: url)
        let key = Key(session: session, url: url.standardizedFileURL)
        let digest = SHA256.hash(data: snapshot.bytes)
        var receipt = Receipt(digest: digest)
        if let known = receipts[key], known.digest == digest { receipt = known }
        var rows: [String] = []
        var usedBytes = 0
        var lastLine = 0
        var nextLine: Int?
        var reused = false
        var truncatedLine: Int?
        try snapshot.visitLines { number, bytes in
            guard number >= startLine else { return true }
            if number - startLine >= limit || usedBytes >= 8_000 {
                nextLine = number
                return false
            }
            lastLine = number
            if !force, receipt.lines.contains(number) {
                reused = true
            } else {
                let content = try snapshot.decodeLine(bytes)
                let available = 8_000 - usedBytes
                if content.utf8.count > available {
                    if !rows.isEmpty {
                        lastLine = number - 1
                        nextLine = number
                        return false
                    }
                    let prefix = String(decoding: content.utf8.prefix(available), as: UTF8.self)
                    rows.append("\(number)\t\(prefix)")
                    truncatedLine = number
                    usedBytes = 8_000
                } else {
                    rows.append("\(number)\t\(content)")
                    usedBytes += content.utf8.count + 12
                }
            }
            return true
        }
        guard lastLine > 0 else { throw AppError.invalidState("start_line is past EOF. Retry from line 1.") }
        receipt.lines.insert(integersIn: startLine...lastLine)
        if let truncatedLine { receipt.lines.remove(truncatedLine) }
        remember(receipt, for: key)
        var header = "lines=\(startLine)-\(lastLine) " + (nextLine.map { "next_line=\($0)" } ?? "EOF")
        if reused { header += "\nunchanged=true " + PalmiL10n.tr("workspace.harness.unchanged") }
        if let truncatedLine {
            header += "\ntruncated_line=\(truncatedLine) Use python for the remaining columns, or read with start/count scalar offsets."
        }
        return ([header] + rows).joined(separator: "\n")
    }

    func edit(url: URL, session: WorkspaceSelection, operation: String, content: String, old: String?) throws {
        let key = Key(session: session, url: url.standardizedFileURL)
        let exists = FileManager.default.fileExists(atPath: url.path)
        let replacement: Data
        if exists {
            let snapshot = try WorkspaceTextSnapshot(url: url)
            guard let receipt = receipts[key], receipt.digest == SHA256.hash(data: snapshot.bytes) else {
                throw AppError.invalidState(PalmiL10n.tr("workspace.harness.readFirst"))
            }
            var text = try snapshot.fullText()
            switch operation {
            case "replace":
                guard let old, !old.isEmpty, let range = text.range(of: old, options: .literal) else {
                    throw AppError.invalidState(PalmiL10n.tr("workspace.harness.noExactMatch"))
                }
                guard text.range(of: old, options: .literal, range: range.upperBound..<text.endIndex) == nil else {
                    throw AppError.invalidState(PalmiL10n.tr("workspace.harness.ambiguous"))
                }
                text.replaceSubrange(range, with: content)
            case "append":
                if !text.isEmpty && !text.hasSuffix("\n") && !text.hasSuffix("\r\n") {
                    text += text.contains("\r\n") ? "\r\n" : "\n"
                }
                text += content
            case "write":
                text = content
            default:
                throw AppError.invalidState("Choose replace, write or append.")
            }
            replacement = try snapshot.encode(text)
            // Re-read the path immediately before committing. Atomic writers,
            // including the workspace editor, can replace the inode during a call.
            var coordinationError: NSError?
            var write: Result<Void, Error>?
            NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { coordinated in
                write = Result {
                    let current = try Data(contentsOf: coordinated, options: .mappedIfSafe)
                    guard receipt.digest == SHA256.hash(data: current) else { throw RawTextReadError.fileChanged }
                    try replacement.write(to: coordinated, options: .atomic)
                }
            }
            if let coordinationError { throw coordinationError }
            guard let write else { throw CocoaError(.fileWriteUnknown) }
            try write.get()
        } else {
            guard receipts.removeValue(forKey: key) == nil, operation != "replace" else {
                throw AppError.invalidState(PalmiL10n.tr("workspace.harness.missing"))
            }
            replacement = Data(content.utf8)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try replacement.write(to: url, options: .withoutOverwriting)
        }
        remember(Receipt(digest: SHA256.hash(data: replacement)), for: key)
    }

    private func remember(_ receipt: Receipt, for key: Key) {
        if receipts.count >= 256, receipts[key] == nil, let evicted = receipts.keys.first {
            receipts.removeValue(forKey: evicted)
        }
        receipts[key] = receipt
    }
}

/// Scan mapped bytes for line boundaries. Only selected lines need decoding,
/// including in UTF-16/32 and the legacy encodings accepted by the raw reader.
nonisolated struct WorkspaceTextSnapshot {
    let bytes: Data
    let encoding: DetectedTextEncoding

    init(url: URL) throws {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey])
        guard values.isRegularFile == true else { throw RawTextReadError.isDirectory }
        bytes = try Data(contentsOf: url, options: .mappedIfSafe)
        let sample = bytes.prefix(65536)
        encoding = try TextEncodingDetector.detect(sample: sample)
        if encoding.encoding == .utf8 && sample.contains(0) { throw RawTextReadError.binaryFile }
    }

    func visitLines(_ visit: (Int, Range<Int>) throws -> Bool) throws {
        let width: Int
        let littleEndian: Bool
        switch encoding.encoding {
        case .utf16LittleEndian, .utf16BigEndian:
            width = 2
            littleEndian = encoding.encoding == .utf16LittleEndian
        case .utf32LittleEndian, .utf32BigEndian:
            width = 4
            littleEndian = encoding.encoding == .utf32LittleEndian
        default:
            width = 1
            littleEndian = true
        }
        try bytes.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            func newline(at i: Int) -> UInt8 {
                let significant = littleEndian ? i : i + width - 1
                let byte = raw[significant]
                guard byte == 10 || byte == 13 else { return 0 }
                for j in i..<i + width where j != significant && raw[j] != 0 { return 0 }
                return byte
            }
            var start = encoding.bomLength
            var cursor = start
            var line = 1
            while cursor <= raw.count - width {
                if cursor & 0xffff == 0 { try Task.checkCancellation() }
                let separator = newline(at: cursor)
                if separator != 0 {
                    guard try visit(line, start..<cursor) else { return }
                    line += 1
                    cursor += width
                    if separator == 13, cursor <= raw.count - width, newline(at: cursor) == 10 { cursor += width }
                    start = cursor
                } else {
                    cursor += width
                }
            }
            if start < raw.count || line == 1 {
                _ = try visit(line, start..<raw.count)
            }
        }
    }

    func decodeLine(_ range: Range<Int>) throws -> String {
        guard range.count <= 1_048_576 else {
            throw AppError.invalidState("This line exceeds 1 MiB. Use python to extract a targeted slice, or read with legacy start/count scalar offsets.")
        }
        return try decode(range)
    }

    func fullText() throws -> String {
        guard bytes.count <= 32 * 1024 * 1024 else {
            throw AppError.invalidState("This file exceeds the 32 MiB in-memory edit budget. Stream the change to a new file using python.")
        }
        return try decode(encoding.bomLength..<bytes.count)
    }

    private func decode(_ range: Range<Int>) throws -> String {
        let data = bytes[range]
        guard let text = String(data: data, encoding: TextEncodingDetector.stringEncoding(encoding.encoding)) else {
            throw RawTextReadError.decodingFailed
        }
        return text
    }

    func encode(_ text: String) throws -> Data {
        guard let data = text.data(using: TextEncodingDetector.stringEncoding(encoding.encoding), allowLossyConversion: false) else {
            throw AppError.invalidState("The replacement cannot be represented in this file's encoding. Write a separate UTF-8 file.")
        }
        return bytes.prefix(encoding.bomLength) + data
    }
}
