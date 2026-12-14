import Foundation

struct MenuInteraction {
    private var sawPopup = false
    private var sawActivity = false
    private var quietSince: Duration?

    mutating func isFinished(after elapsed: Duration, selected: Bool, popupVisible: Bool) -> Bool {
        // A toggle can stay selected after its popup closes. Prefer actual
        // window disappearance as soon as we have seen a popup.
        if popupVisible { sawPopup = true }
        if popupVisible || (!sawPopup && selected && elapsed < .seconds(30)) {
            sawActivity = true
            quietSince = nil
            return false
        }
        // Allow a slow initial open and a short gap when switching submenus.
        if !sawActivity { return elapsed >= .seconds(1) }
        guard let quietSince else {
            quietSince = elapsed
            return false
        }
        return elapsed - quietSince >= .milliseconds(180)
    }
}
