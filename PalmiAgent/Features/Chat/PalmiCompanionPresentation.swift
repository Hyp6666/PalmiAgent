import Foundation

enum PalmiCompanionPlacement: Equatable {
    case topOrb
    case topStage
    case bottomWait
}

struct PalmiCompanionPresentation {
    private(set) var placement: PalmiCompanionPlacement = .topOrb
    private(set) var automaticRun: UUID?
    private(set) var suppressedRun: UUID?
    var touching = false
    private(set) var showsTopCapsules = false

    mutating func openTopStage() {
        placement = .topStage
        automaticRun = nil
        showsTopCapsules = false
    }

    mutating func collapseToOrb(suppressing run: UUID? = nil) {
        placement = .topOrb
        automaticRun = nil
        showsTopCapsules = false
        touching = false
        if let run {
            suppressedRun = run
        }
    }

    mutating func appearAtBottomWait(for run: UUID) {
        guard placement == .topOrb, suppressedRun != run else { return }
        automaticRun = run
        placement = .bottomWait
        showsTopCapsules = false
    }

    mutating func yieldBottomWaitForQuestion() {
        guard placement == .bottomWait else { return }
        placement = .topOrb
        automaticRun = nil
        touching = false
    }

    func shouldRetractBottomWait(processing: UUID?) -> Bool {
        placement == .bottomWait && automaticRun != nil && automaticRun != processing && !touching
    }

    mutating func toggleTopCapsules(hasRecommendation: Bool) {
        guard placement == .topStage else { return }
        showsTopCapsules = hasRecommendation ? !showsTopCapsules : false
    }

    mutating func clearTopCapsules() {
        showsTopCapsules = false
    }
}
