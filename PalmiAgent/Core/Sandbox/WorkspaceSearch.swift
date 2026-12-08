import Darwin
import Foundation

/// Stable traversal makes the next offset usable without buffering the tree or
/// returning every matching line to the language model.
nonisolated struct WorkspaceSearch: Sendable {
    let operation: String
    let pattern: String
    let query: String
    let recursive: Bool
    let offset: Int
    let limit: Int

    @MainActor static func operation(for arguments: ToolArguments) -> String {
        if let operation = arguments.string("operation") { return operation.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        if arguments.string("query") != nil { return "grep" }
        if arguments.string("pattern") != nil { return "glob" }
        return "list"
    }

    @MainActor init(arguments: ToolArguments) throws {
        operation = Self.operation(for: arguments)
        pattern = arguments.string("pattern") ?? "*"
        query = arguments.string("query") ?? ""
        recursive = arguments.bool("recursive") ?? (operation != "list")
        offset = arguments.int("offset") ?? 0
        limit = arguments.int("limit") ?? 40
        guard offset >= 0, (1...150).contains(limit) else {
            throw AppError.invalidState("Use offset >= 0 and limit in 1...150.")
        }
        guard !pattern.isEmpty, operation != "grep" || !query.isEmpty else {
            throw AppError.invalidState("Use pattern for a filename glob and query for literal text in grep.")
        }
    }

    func run(directory: URL, root: URL) throws -> String {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey]
        guard try directory.resourceValues(forKeys: keys).isDirectory == true else {
            throw AppError.invalidState("path must be a directory. Use read for a single file.")
        }
        var result: [String] = []
        var hits = 0
        var more = false
        var skippedLines = 0
        var outputBytes = 0
        func add(_ value: String) {
            defer { hits += 1 }
            guard hits >= offset else { return }
            guard result.count < limit, outputBytes < 9_000 else { more = true; return }
            result.append(value)
            outputBytes += value.utf8.count
        }
        func visitDirectory(_ parent: URL) throws {
            let children = try FileManager.default.contentsOfDirectory(at: parent, includingPropertiesForKeys: Array(keys),
                                                                      options: [.skipsHiddenFiles])
            for url in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                try Task.checkCancellation()
                if more { break }
                let properties = try url.resourceValues(forKeys: keys)
                if properties.isSymbolicLink == true { continue }
                let relative = url.pathComponents.dropFirst(root.pathComponents.count).joined(separator: "/")
                let candidate = pattern.contains("/") ? relative : url.lastPathComponent
                let matches = fnmatch(pattern, candidate, 0) == 0 ||
                    (pattern.hasPrefix("**/") && fnmatch(String(pattern.dropFirst(3)), candidate, 0) == 0)
                if properties.isDirectory == true {
                    if operation == "list" && matches { add(relative + "/") }
                    if recursive && !more { try visitDirectory(url) }
                } else if matches, properties.isRegularFile == true {
                    if operation == "grep" {
                        guard let file = try? WorkspaceTextSnapshot(url: url) else { continue }
                        try file.visitLines { number, bytes in
                            guard let line = try? file.decodeLine(bytes) else { skippedLines += 1; return true }
                            if let hit = line.range(of: query, options: .literal) {
                                let start = line.index(hit.lowerBound, offsetBy: -60, limitedBy: line.startIndex) ?? line.startIndex
                                add("\(relative):\(number): " + String(line[start...].prefix(220)))
                            }
                            return !more
                        }
                    } else {
                        add(relative)
                    }
                }
            }
        }
        try visitDirectory(directory)
        if result.isEmpty { result.append(PalmiL10n.tr("workspace.harness.noMatches")) }
        if more { result.append("next_offset=\(offset + result.count)") }
        if skippedLines > 0 { result.append("skipped_lines=\(skippedLines) (encoding or line-size limit)") }
        return result.joined(separator: "\n")
    }
}
