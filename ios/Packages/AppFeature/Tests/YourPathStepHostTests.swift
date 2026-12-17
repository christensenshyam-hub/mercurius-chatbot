#if os(macOS)
import AppKit
import Foundation
import SwiftUI
import Testing
@testable import AppFeature
import EngagementFeature
import PersistenceKit

/// "Your path" answers Home's weekly card only when the student flips its
/// reminder switch, never just by showing (retention audit finding 3). The
/// step is put in a real window so its `onAppear` and `onChange` run.
@Suite("Your path and Home's weekly card")
@MainActor
struct YourPathStepHostTests {
    private func host(_ name: String) -> (NSWindow, ReminderStore, ReminderCardStore) {
        let defaults = freshDefaults(name)
        let reminders = ReminderStore(defaults: defaults)
        let card = ReminderCardStore(defaults: defaults)
        let step = YourPathStep(
            reminderStore: reminders, scheduler: NotificationScheduler(),
            streakStore: StreakStore(defaults: defaults), reminderCardStore: card,
            onStart: { _ in }, onJustChat: {}
        )
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 820),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: step)
        window.orderFront(nil)
        window.contentView?.layoutSubtreeIfNeeded()
        return (window, reminders, card)
    }

    /// Lets SwiftUI run the view's lifecycle callbacks.
    private func settle() async throws {
        try await Task.sleep(for: .milliseconds(250))
    }

    @Test("Showing the step leaves the card for Home to offer after the first lesson")
    func showingDoesNotAnswer() async throws {
        let (window, reminders, card) = host("yourPath.shown")
        defer { window.close() }
        try await settle()
        #expect(!card.isHandled)
        // The step is live (so `onAppear` had its chance): a flip still lands.
        reminders.weeklyEnabled = true
        #expect(await eventually { card.isHandled })
    }

    @Test("Flipping 'Remind me to practice' answers it, on and back off alike")
    func flippingAnswers() async throws {
        let (window, reminders, card) = host("yourPath.flipped")
        defer { window.close() }
        try await settle()
        reminders.weeklyEnabled = true
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(await eventually { card.isHandled })
        reminders.weeklyEnabled = false
        try await settle()
        #expect(card.isHandled)
    }
}
#endif
