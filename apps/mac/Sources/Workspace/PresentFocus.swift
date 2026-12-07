import Foundation
import Observation

/// RLC: the slide the operator last clicked in Show mode, so the toolbar's
/// Edit button can open the editor right on that slide (like ProPresenter).
@MainActor
@Observable
final class PresentFocus {
    static let shared = PresentFocus()

    private(set) var presentationID: String?
    private(set) var slideID: String?

    private init() {}

    func note(presentationID: String, slideID: String) {
        self.presentationID = presentationID
        self.slideID = slideID
    }
}
