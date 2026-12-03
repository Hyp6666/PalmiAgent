import Foundation

enum PalmiCompanionForm {
    case preview, window, large
}

struct PalmiCompanionPresentation {
    private(set) var form: PalmiCompanionForm = .preview
    private(set) var automaticRun: UUID?
    private(set) var suppressedRun: UUID?
    var touching = false

    mutating func select(_ next: PalmiCompanionForm, run: UUID?) {
        form = next
        automaticRun = nil
        if next == .preview {
            suppressedRun = run
            touching = false
        }
    }

    mutating func appearForWait(_ run: UUID) {
        guard form == .preview, suppressedRun != run else { return }
        automaticRun = run
        form = .window
    }

    func shouldRetract(processing: UUID?) -> Bool {
        automaticRun != nil && automaticRun != processing && !touching
    }
}
