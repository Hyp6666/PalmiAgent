import Foundation

struct PythonNotebookExecutionResult: Sendable {
    let transcript: String
    let artifactURL: URL
    let sourcePath: String
    let runtimeDescription: String
}

@MainActor
final class PythonNotebookSandboxService {
    private let workspaceManager: WorkspaceManager
    private let runtime: EmbeddedPythonRuntime

    init(
        workspaceManager: WorkspaceManager,
        runtime: EmbeddedPythonRuntime? = nil
    ) {
        self.workspaceManager = workspaceManager
        self.runtime = runtime ?? .shared
    }

    func runScriptFile(at relativePath: String) async throws -> PythonNotebookExecutionResult {
        guard relativePath.hasSuffix(".py") else {
            throw AppError.invalidState("script_path 必须指向 .py 文件。")
        }
        let scriptURL = try workspaceManager.url(for: relativePath)
        guard FileManager.default.fileExists(atPath: scriptURL.path) else {
            throw AppError.operationFailed("找不到 Python 脚本文件：\(relativePath)")
        }
        return try await execute(sourcePath: relativePath)
    }

    func runInlineScript(
        _ script: String,
        saveTo relativePath: String? = nil
    ) async throws -> PythonNotebookExecutionResult {
        let sourcePath = relativePath ?? defaultInlineScriptPath()
        guard sourcePath.hasSuffix(".py") else {
            throw AppError.invalidState("save_to 必须是 .py 路径。")
        }
        _ = try workspaceManager.writeText(script, to: sourcePath)
        return try await execute(sourcePath: sourcePath)
    }

    private func execute(sourcePath: String) async throws -> PythonNotebookExecutionResult {
        let workspaceRoot = try workspaceManager.ensureWorkspace()
        let scriptURL = try workspaceManager.url(for: sourcePath)
        let artifactURL = try workspaceManager.url(for: logPath(for: sourcePath))

        do {
            let execution = try await runtime.execute(scriptAt: scriptURL, workspaceRoot: workspaceRoot)
            try await Self.writeLogInBackground(execution.transcript, to: artifactURL)

            return PythonNotebookExecutionResult(
                transcript: execution.transcript,
                artifactURL: artifactURL,
                sourcePath: sourcePath,
                runtimeDescription: execution.runtimeDescription
            )
        } catch let error as AppError {
            throw error
        } catch {
            throw AppError.operationFailed(error.localizedDescription)
        }
    }

    private nonisolated static func writeLogInBackground(_ text: String, to url: URL) async throws {
        try await Task.detached(priority: .utility) {
            let directory = url.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }.value
    }

    private func defaultInlineScriptPath() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return "scripts/python-inline-\(formatter.string(from: .now)).py"
    }

    private func logPath(for sourcePath: String) -> String {
        let sanitized = sourcePath
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: " ", with: "_")
            .replacingOccurrences(of: ".py", with: "")
        return "logs/python-\(sanitized).log"
    }
}
