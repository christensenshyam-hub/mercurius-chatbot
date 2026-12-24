import Foundation
import PersistenceKit

/// Bounded waits for the launch screen.
enum LaunchWork {
    /// Waits for `work`, but no longer than `limit`. Past the limit the work
    /// keeps running and lands whenever it finishes; the limit only bounds
    /// how long the launch screen holds for it.
    @MainActor
    static func waitAtMost(_ limit: Duration, for work: @escaping @MainActor () async -> Void) async {
        let task = Task { @MainActor in await work() }
        let (signal, continuation) = AsyncStream<Void>.makeStream()
        let finished = Task {
            await task.value
            continuation.yield()
        }
        let timer = Task {
            try? await Task.sleep(for: limit)
            continuation.yield()
        }
        for await _ in signal { break }
        continuation.finish()
        timer.cancel()
        _ = finished
    }
}

/// The cold-launch resume: reopening the app shortly after using it goes
/// back to the tab the student was on instead of replaying Home.
enum LaunchResume {
    static let window: TimeInterval = 30 * 60

    /// The tab to reopen, or nil for Home. Nil whenever the consent gate will
    /// show — the launch goes through the gate, never around it.
    static func tab(isRecent: Bool, lastTab: String?, gateShows: Bool) -> AppShellView.Tab? {
        guard isRecent, !gateShows,
              let lastTab, let tab = AppShellView.Tab(rawValue: lastTab), tab.isDestination
        else { return nil }
        return tab
    }

    @MainActor
    static func tab(store: LastActivityStore, gateShows: Bool, now: Date = Date()) -> AppShellView.Tab? {
        tab(isRecent: store.isWithin(window, now: now), lastTab: store.lastTab, gateShows: gateShows)
    }

    /// Where a cold launch opens: the recent tab (`tab`), else — Spec R2
    /// Pass 4 (spec §4: "land on Ask"), while the R2 tab bar shows — Ask,
    /// else nil for Home. Never around the gate: with the gate showing the
    /// launch opens on it, and the entry view routes from there.
    static func coldLaunchTab(resume: AppShellView.Tab?, gateShows: Bool, landsOnAsk: Bool) -> AppShellView.Tab? {
        guard !gateShows else { return nil }
        return resume ?? (landsOnAsk ? .chat : nil)
    }
}
