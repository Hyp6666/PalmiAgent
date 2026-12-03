import XCTest
@testable import PalmiAgent

final class PalmiCompanionTests: XCTestCase {
    func testBottomWaitAppearsRetractsOnOutputAndRespectsTouch() {
        var state = PalmiCompanionPresentation()
        let run = UUID()

        state.appearAtBottomWait(for: run)
        XCTAssertEqual(state.placement, .bottomWait)
        XCTAssertEqual(state.automaticRun, run)
        XCTAssertFalse(state.shouldRetractBottomWait(processing: run))

        state.touching = true
        XCTAssertFalse(state.shouldRetractBottomWait(processing: nil))

        state.touching = false
        XCTAssertTrue(state.shouldRetractBottomWait(processing: nil))

        state.collapseToOrb()
        XCTAssertEqual(state.placement, .topOrb)
        XCTAssertNil(state.automaticRun)
    }

    func testManualCollapseSuppressesOnlyTheCurrentWait() {
        var state = PalmiCompanionPresentation()
        let first = UUID(), second = UUID()

        state.appearAtBottomWait(for: first)
        XCTAssertEqual(state.placement, .bottomWait)

        state.collapseToOrb(suppressing: first)
        XCTAssertEqual(state.placement, .topOrb)

        state.appearAtBottomWait(for: first)
        XCTAssertEqual(state.placement, .topOrb)

        state.appearAtBottomWait(for: second)
        XCTAssertEqual(state.placement, .bottomWait)
        XCTAssertEqual(state.automaticRun, second)
    }

    func testYieldForQuestionDoesNotSuppressReturningToBottomWait() {
        var state = PalmiCompanionPresentation()
        let run = UUID()

        state.appearAtBottomWait(for: run)
        XCTAssertEqual(state.placement, .bottomWait)

        state.yieldBottomWaitForQuestion()
        XCTAssertEqual(state.placement, .topOrb)
        XCTAssertNil(state.suppressedRun)

        state.appearAtBottomWait(for: run)
        XCTAssertEqual(state.placement, .bottomWait)
    }

    func testTopStageAndCapsulesToggleOnlyWhenRecommendationReady() {
        var state = PalmiCompanionPresentation()

        state.toggleTopCapsules(hasRecommendation: true)
        XCTAssertFalse(state.showsTopCapsules)

        state.openTopStage()
        XCTAssertEqual(state.placement, .topStage)
        XCTAssertFalse(state.showsTopCapsules)

        state.toggleTopCapsules(hasRecommendation: false)
        XCTAssertFalse(state.showsTopCapsules)

        state.toggleTopCapsules(hasRecommendation: true)
        XCTAssertTrue(state.showsTopCapsules)

        state.toggleTopCapsules(hasRecommendation: true)
        XCTAssertFalse(state.showsTopCapsules)

        state.toggleTopCapsules(hasRecommendation: true)
        XCTAssertTrue(state.showsTopCapsules)
        state.collapseToOrb()
        XCTAssertEqual(state.placement, .topOrb)
        XCTAssertFalse(state.showsTopCapsules)
    }

    func testQuestionPresentationContextsTrackActiveBottomClearanceAndFallback() {
        var contexts = UserQuestionPresentationContexts()
        let firstSelection = WorkspaceSelection(projectID: UUID(), threadID: UUID())
        let secondSelection = WorkspaceSelection(projectID: firstSelection.projectID, threadID: UUID())
        let chatA = UUID(), chatB = UUID()

        XCTAssertNil(contexts.activeSelection)
        XCTAssertEqual(contexts.activeBottomClearance, UserQuestionPresentationContexts.defaultBottomClearance)

        XCTAssertTrue(contexts.update(chatA, selection: firstSelection, bottomClearance: 128))
        XCTAssertEqual(contexts.activeSelection, firstSelection)
        XCTAssertEqual(contexts.activeBottomClearance, 128)
        XCTAssertFalse(contexts.update(chatA, selection: firstSelection, bottomClearance: 128))

        XCTAssertTrue(contexts.update(chatB, selection: secondSelection, bottomClearance: 146))
        XCTAssertEqual(contexts.activeSelection, secondSelection)
        XCTAssertEqual(contexts.activeBottomClearance, 146)

        XCTAssertTrue(contexts.remove(chatB))
        XCTAssertEqual(contexts.activeSelection, firstSelection)
        XCTAssertEqual(contexts.activeBottomClearance, 128)

        XCTAssertTrue(contexts.remove(chatA))
        XCTAssertNil(contexts.activeSelection)
        XCTAssertEqual(contexts.activeBottomClearance, UserQuestionPresentationContexts.defaultBottomClearance)
    }
}
