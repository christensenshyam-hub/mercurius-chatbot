@testable import DesignSystem
import Foundation
import Testing
@testable import LessonPlayer

/// When Mina and Sol come in over a lesson, how, and everything that ends it.
@Suite("Lesson player: Mina and Sol come in")
@MainActor
struct PlayerHandoffTests {
    /// The app's book, in memory.
    final class Book {
        var met: Set<CastMember> = []
        var said: [String] = []
    }

    private func handoff(_ book: Book, _ reader: PlayerHandoff.Reader = .init(isWhite: true)) -> PlayerHandoff {
        let handoff = PlayerHandoff(book: .init(hasMet: { book.met.contains($0) }, markMet: { book.met.insert($0) }), say: { book.said.append($0) })
        handoff.reader = reader
        return handoff
    }

    @Test("The first time whole, short ever after; each of them has their own first time")
    func onceEach() {
        let book = Book(), handoff = handoff(book)
        #expect(handoff.bringMina(isQuiet: false) == .scene(.full))
        #expect(book.met.isEmpty, "not before it is on the screen")
        handoff.hasBegun()
        #expect(book.met == [.mina])
        #expect(handoff.bringMina(isQuiet: false) == .scene(.short))
        #expect(handoff.bringSol(beside: .mina, isQuiet: false) == .scene(.full))
        #expect(handoff.run?.script == .toSol(beside: .mina, .full))
        handoff.hasBegun()
        #expect(handoff.bringSol(beside: .merc, isQuiet: false) == .scene(.short))
    }

    @Test("The page draws neither of them while the scene does, and the gesture isn't made twice")
    func onePlace() {
        let handoff = handoff(Book())
        handoff.bringSol(beside: .mina, isQuiet: false)
        #expect(handoff.isAway(.sol) && !handoff.isAway(.mina), "Mina stays where she is")
        #expect(handoff.cameInFull == .sol)
        handoff.run?.finish(.skipped)
        #expect(handoff.run == nil && !handoff.isAway(.sol) && handoff.cameInFull == .sol)
    }

    @Test("Mina's step is kept from sight only until the page is covered, or the scene is over")
    func hidesStep() {
        let handoff = handoff(Book())
        #expect(!handoff.hidesStep)
        handoff.bringMina(isQuiet: false)
        #expect(handoff.hidesStep)
        handoff.run?.note(HandoffMoment(0.6), covers: true)
        #expect(!handoff.hidesStep && handoff.run != nil)
        handoff.bringMina(isQuiet: false)
        handoff.run?.finish(.skipped)
        #expect(!handoff.hidesStep, "Skip shows it at once")
        handoff.bringSol(beside: .merc, isQuiet: false)
        #expect(!handoff.hidesStep, "his hint is on the page from the start")
    }

    @Test("A short one spreads over the old step, which stays to be seen until the colour is over it")
    func keepsOldStep() {
        let book = Book(), handoff = handoff(book)
        handoff.bringMina(isQuiet: false)
        #expect(!handoff.keepsOldStep, "a full one has a white page of its own")
        book.met = [.mina, .sol]
        handoff.bringMina(isQuiet: false)
        #expect(handoff.keepsOldStep && !handoff.hidesStep)
        handoff.run?.note(HandoffMoment(0.1, ready: nil))
        #expect(handoff.keepsOldStep)
        handoff.run?.note(HandoffMoment(0.3, ready: nil), covers: true)
        #expect(!handoff.keepsOldStep && handoff.run != nil)
        handoff.bringMina(isQuiet: false)
        handoff.end()
        #expect(!handoff.keepsOldStep, "whatever ends it, her step comes")
        handoff.bringSol(beside: .mina, isQuiet: false)
        #expect(!handoff.keepsOldStep)
    }

    @Test("Her place is known before her page is there: on the column's left, under its first margin", arguments: [
        (CGRect(x: 0, y: 130, width: 390, height: 600), 16.0), (CGRect(x: 0, y: 130, width: 820, height: 900), 90.0),
    ])
    func firstSeat(_ page: CGRect, left: Double) {
        let seat = HelperRow.firstSeat(on: page)
        #expect(seat.minX == left && seat.minY == 162 && seat.height == 60 && seat.width == CastView.width(visible: 60, .mina))
    }

    @Test("After a crisis there is no scene, first time or not, and nobody is marked as met")
    func quiet() {
        let book = Book(), handoff = handoff(book)
        #expect(handoff.bringMina(isQuiet: true) == .none && handoff.bringSol(beside: .merc, isQuiet: true) == .none)
        #expect(handoff.run == nil && book.met.isEmpty)
        handoff.reader.voiceOver = true
        handoff.bringSol(beside: .merc, isQuiet: true)
        #expect(book.said.isEmpty)
    }

    @Test("VoiceOver hears one sentence instead, with the line the first time")
    func voiceOver() {
        let book = Book(), handoff = handoff(book, .init(voiceOver: true, isWhite: true))
        #expect(handoff.bringMina(isQuiet: false) == .none)
        #expect(handoff.bringMina(isQuiet: false) == .none)
        #expect(handoff.run == nil)
        #expect(book.said == [HandoffScript.toMina(.full).announcement(isFirst: true), HandoffScript.toMina(.full).announcement(isFirst: false)])
        #expect(book.said[0] != book.said[1])
    }

    @Test("Reduce Motion: a still page once, then the step's own fade. Very large text: a still page once")
    func still() {
        for reader in [PlayerHandoff.Reader(reduceMotion: true, isWhite: true), .init(hasHugeText: true, isWhite: true)] {
            let handoff = handoff(Book(), reader)
            #expect(handoff.bringSol(beside: .merc, isQuiet: false) == .scene(.still))
            handoff.hasBegun()
            #expect(handoff.bringSol(beside: .merc, isQuiet: false) == (reader.reduceMotion ? .crossfade : .scene(.short)))
        }
    }

    @Test("The night look and the Mac have no scene and say nothing new")
    func night() {
        let book = Book(), handoff = handoff(book, .init(voiceOver: true, isWhite: false))
        #expect(handoff.bringMina(isQuiet: false) == .none && handoff.bringSol(beside: .merc, isQuiet: false) == .none)
        handoff.reader = .init(isWhite: false)
        #expect(handoff.bringMina(isQuiet: false) == .none)
        #expect(book.said.isEmpty && book.met.isEmpty && handoff.run == nil && handoff.cameInFull == nil)
    }

    @Test("Turning on VoiceOver or Reduce Motion ends it; larger text doesn't")
    func readerChanges() {
        let handoff = handoff(Book())
        for change in [\PlayerHandoff.Reader.voiceOver, \.reduceMotion] {
            handoff.reader = .init(isWhite: true)
            handoff.bringMina(isQuiet: false)
            let run = handoff.run
            handoff.reader[keyPath: change] = true
            #expect(run?.end == .interrupted && handoff.run == nil)
        }
        handoff.reader = .init(isWhite: true)
        handoff.bringMina(isQuiet: false)
        handoff.reader.hasHugeText = true
        #expect(handoff.run != nil)
    }

    @Test("A second one ends the first, and the first one's end leaves the second alone")
    func oneAtATime() {
        let handoff = handoff(Book())
        handoff.bringMina(isQuiet: false)
        let first = handoff.run
        handoff.bringSol(beside: .mina, isQuiet: false)
        #expect(first?.end == .interrupted && handoff.run?.script.to == .sol)
        first?.finish(.played)
        #expect(handoff.run?.script.to == .sol)
        handoff.end()
        #expect(handoff.run == nil)
        handoff.end()
    }

    @Test("A place from an earlier step is forgotten, and the other's is kept")
    func seats() {
        let handoff = handoff(Book()), place = CGRect(x: 1, y: 2, width: 3, height: 4)
        handoff.seats = [.mina: place, .sol: place]
        handoff.bringSol(beside: .mina, isQuiet: false)
        #expect(handoff.seats == [.mina: place])
    }

    @Test("Only a short one for Mina comes in over the old step and waits for hers")
    func waits() {
        let book = Book(), handoff = handoff(book)
        handoff.bringMina(isQuiet: false)
        #expect(handoff.run?.moment.ready != nil)
        book.met = [.mina, .sol]
        handoff.bringMina(isQuiet: false)
        #expect(handoff.run?.moment.ready == nil)
        handoff.run?.pageIsReady()
        #expect(handoff.run?.moment.ready != nil)
        handoff.bringSol(beside: .mina, isQuiet: false)
        #expect(handoff.run?.moment.ready != nil)
    }

    @Test("Mina walks in with a step that is hers and that the student comes to from one that isn't")
    func entrance() throws {
        #expect(PlayerCast.entrances == ["u1_l3": "testable-claim"])
        let lesson = LessonCatalog.u1_l3_v1, steps = lesson.steps
        let index = try #require(steps.firstIndex { $0.id == PlayerCast.entrances["u1_l3"] })
        #expect(index > 0 && steps[index - 1].id == "principle")
        #expect(PlayerCast.owner(lessonId: "u1_l3", step: steps[index]) == .mina)
        #expect(PlayerCast.owner(lessonId: "u1_l3", step: steps[index - 1]) != .mina)
    }

    @Test("An answer that brought up support keeps the rest of the attempt quiet")
    func support() async {
        var machine = LessonMachine(content: LessonCatalog.u1_l3_v1, attempt: LessonAttempt(lesson: LessonCatalog.u1_l3_v1, now: Fixture.t0))!
        for _ in 0..<5 { machine.passCurrent() }
        let model = LessonPlayerModel(machine: machine, host: LessonPlayerHost(saveAttempt: { _ in }, evaluate: { _ in .failed(.support) }, lessonCompleted: { _, _ in }, exit: { _ in }), resumed: false)
        #expect(!model.broughtUpSupport)
        model.send(.editText("I'd hold off."))
        model.send(.submit)
        for _ in 0..<200 where !model.showsCrisisSupport { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(model.showsCrisisSupport && model.broughtUpSupport)
        model.showsCrisisSupport = false
        #expect(model.broughtUpSupport)
    }
}
