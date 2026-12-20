import Foundation
import Observation

/// The result screen's reminder ask, as a small state machine the view
/// draws (`DailyDebateReminderCard`). Separate from the view so every path
/// is unit-tested with fake hooks.
@MainActor
@Observable
final class DailyDebateReminderAsk {
    private(set) var phase: DailyDebateReminderCard.Phase = .checking
    /// The picker's time.
    var time: DailyDebateReminderTime

    @ObservationIgnored private let center: DailyDebateCenter

    init(center: DailyDebateCenter) {
        self.center = center
        time = center.reminderHooks?.initialTime() ?? DailyDebateReminderTime(hour: 17, minute: 0)
    }

    /// Decide whether to ask, once the result is a finished debate. Leaves an
    /// answer on screen alone.
    func decide(complete: Bool) async {
        guard phase == .checking else { return }
        guard let hooks = center.reminderHooks,
              DailyDebateReminderOffer.shows(hooked: true, complete: complete,
                                             answered: center.reminderOfferAnswered,
                                             reminderOn: hooks.isOn())
        else {
            // Not finished yet: decide again when it is.
            if !complete { return }
            phase = .closed
            return
        }
        // Checked last: it is async, and a "no" given in Settings can be
        // lifted there later, so it isn't recorded as an answer.
        if await hooks.isDenied() {
            phase = .closed
            return
        }
        guard phase == .checking else { return }
        time = hooks.initialTime()
        phase = .offered
    }

    /// "Remind me": permission, then the reminder at the picked time.
    func accept() async {
        guard phase == .offered, let hooks = center.reminderHooks else { return }
        phase = .asking
        let picked = time
        let granted = await hooks.enable(picked)
        center.reminderOfferAnswered = true
        if granted {
            center.noteReminderOptIn()
            phase = .set(picked)
        } else {
            phase = .refused
        }
    }

    /// "Not now": not asked again.
    func decline() {
        guard phase == .offered else { return }
        center.reminderOfferAnswered = true
        phase = .closed
    }
}
