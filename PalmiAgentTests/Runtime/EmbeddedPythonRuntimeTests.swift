import Foundation
import XCTest
@testable import PalmiAgent

final class EmbeddedPythonRuntimeTests: XCTestCase {
    @MainActor
    func testExecutionRunsOffMainThreadWithoutBlockingUI() async throws {
        let workspaceRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("palmi-py-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workspaceRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workspaceRoot) }

        let scriptURL = workspaceRoot.appendingPathComponent("sleep_test.py")
        try """
        import time
        import workspace
        time.sleep(0.18)
        print("pwd=" + workspace.pwd())
        """.write(to: scriptURL, atomically: true, encoding: .utf8)

        let executionTask = Task {
            try await EmbeddedPythonRuntime.shared.execute(scriptAt: scriptURL, workspaceRoot: workspaceRoot)
        }

        // MainActor must remain responsive while CPython is executing.
        var ticksOnMainThread = 0
        for _ in 0..<5 {
            try await Task.sleep(for: .milliseconds(25))
            XCTAssertTrue(Thread.isMainThread)
            ticksOnMainThread += 1
        }

        let result = try await executionTask.value
        XCTAssertEqual(ticksOnMainThread, 5)
        XCTAssertTrue(result.transcript.contains("pwd="))
    }

    @MainActor
    func testSysPathDoesNotLeakAcrossRunsAndOutputIsBounded() async throws {
        let workspaceA = FileManager.default.temporaryDirectory
            .appendingPathComponent("palmi-py-a-\(UUID().uuidString)", isDirectory: true)
        let workspaceB = FileManager.default.temporaryDirectory
            .appendingPathComponent("palmi-py-b-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workspaceA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: workspaceB, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: workspaceA)
            try? FileManager.default.removeItem(at: workspaceB)
        }

        let scriptA = workspaceA.appendingPathComponent("a.py")
        try "print('A')".write(to: scriptA, atomically: true, encoding: .utf8)
        let resultA = try await EmbeddedPythonRuntime.shared.execute(scriptAt: scriptA, workspaceRoot: workspaceA)
        XCTAssertEqual(resultA.transcript, "A")

        let scriptB = workspaceB.appendingPathComponent("b.py")
        try """
        import sys
        print("has_a=" + str(\(workspaceA.path.debugDescription) in sys.path))
        """.write(to: scriptB, atomically: true, encoding: .utf8)
        let resultB = try await EmbeddedPythonRuntime.shared.execute(scriptAt: scriptB, workspaceRoot: workspaceB)
        XCTAssertEqual(resultB.transcript, "has_a=False")

        let noisyScript = workspaceB.appendingPathComponent("noisy.py")
        try """
        for _ in range(6000):
            print("x" * 100)
        """.write(to: noisyScript, atomically: true, encoding: .utf8)
        let noisyResult = try await EmbeddedPythonRuntime.shared.execute(scriptAt: noisyScript, workspaceRoot: workspaceB)
        XCTAssertTrue(noisyResult.transcript.contains("输出过长，已截断"))
        XCTAssertLessThan(noisyResult.transcript.count, 300_000)
    }
}
