import XCTest
@testable import PalmiAgent

final class PalmiCompanionTests: XCTestCase {
    func testManualCollapseSuppressesOnlyTheCurrentWait() {
        var state = PalmiCompanionPresentation()
        let first = UUID(), second = UUID()
        state.appearForWait(first)
        XCTAssertEqual(state.form, .window)
        state.select(.preview, run: first)
        state.appearForWait(first)
        XCTAssertEqual(state.form, .preview)
        state.appearForWait(second)
        XCTAssertEqual(state.form, .window)
        XCTAssertEqual(state.automaticRun, second)
    }

    func testOutputRetractsAutomaticPresentationAfterContactEnds() {
        var state = PalmiCompanionPresentation()
        let run = UUID()
        state.appearForWait(run)
        XCTAssertFalse(state.shouldRetract(processing: run))
        state.touching = true
        XCTAssertFalse(state.shouldRetract(processing: nil))
        state.touching = false
        XCTAssertTrue(state.shouldRetract(processing: nil))
        state.select(.large, run: run)
        XCTAssertFalse(state.shouldRetract(processing: nil))
    }

    func testQuestionHostFollowsSourceAcrossWindowsAndFallsBackWhenCovered() {
        var hosts = UserQuestionHosts()
        let source = WorkspaceSelection(projectID: UUID(), threadID: UUID())
        let other = WorkspaceSelection(projectID: source.projectID, threadID: UUID())
        let a = UUID(), b = UUID()
        hosts.update(a, selection: source)
        hosts.update(b, selection: other)
        XCTAssertEqual(hosts.host(for: source), a)
        XCTAssertNil(hosts.host(for: nil))
        hosts.update(b, selection: source)
        XCTAssertEqual(hosts.host(for: source), b)
        XCTAssertFalse(hosts.update(a, selection: source))
        hosts.update(b, selection: nil)
        XCTAssertEqual(hosts.host(for: source), a)
        hosts.update(a, selection: other)
        XCTAssertNil(hosts.host(for: source))
    }
}
