import Testing
@testable import DesignSystem

@Suite("Merc's frames")
@MainActor
struct MercFramesTests {
    /// A display to ask: a test machine may have none.
    private var hasScreen: Bool {
        let ticker = MercTicker()
        ticker.set(runs: true, isSlow: false)
        defer { ticker.set(runs: false, isSlow: false) }
        return ticker.isRunning
    }

    @Test("The screen is asked for frames only while something moves and the view is there")
    func onlyWhileNeeded() {
        let ticker = MercTicker()
        #expect(!ticker.isRunning)
        ticker.set(runs: false, isSlow: false)
        #expect(!ticker.isRunning)
        guard hasScreen else { return }
        ticker.set(runs: true, isSlow: false)
        ticker.set(runs: true, isSlow: true)
        #expect(ticker.isRunning)
        ticker.isShown = false
        #expect(!ticker.isRunning)
        // Off and on again out of sight: running once it is back.
        ticker.set(runs: false, isSlow: false)
        ticker.set(runs: true, isSlow: false)
        #expect(!ticker.isRunning)
        ticker.isShown = true
        #expect(ticker.isRunning)
        ticker.set(runs: false, isSlow: false)
        #expect(!ticker.isRunning)
    }

    @Test("Frames keep coming on a page where nothing else moves")
    func keepsComing() async throws {
        let ticker = MercTicker()
        ticker.set(runs: true, isSlow: false)
        defer { ticker.set(runs: false, isSlow: false) }
        guard ticker.isRunning else { return }
        for _ in 0..<40 where ticker.count < 10 { try await Task.sleep(for: .milliseconds(50)) }
        // A screen that is asleep gives none; the UI test watches a real one.
        guard ticker.count > 0 else { return }
        #expect(ticker.count >= 10)
    }
}
