@testable import DesignSystem
import Foundation
import SwiftUI
import Testing
@testable import LessonPlayer

/// What the white player decides before it draws anything. How it looks is in
/// `WhitePlayerPageTests`, on the iPhone.
@Suite("The lesson player on white")
@MainActor
struct WhitePlayerTests {
    private static let states: [RowState] = [.idle, .selected, .correctAnswer, .yourCorrectAnswer, .yourWrongAnswer, .partOfAnswer]

    // MARK: The answer rows

    @Test("One answer to pick has letters until it is graded; several have boxes and never a letter")
    func marks() {
        #expect(OptionRow.mark(.idle, multiple: false) == .letter && OptionRow.mark(.selected, multiple: false) == .letter)
        #expect(OptionRow.mark(.idle, multiple: true) == .icon("square"))
        #expect(OptionRow.mark(.selected, multiple: true) == .icon("checkmark.square.fill"))
        for state in Self.states where state != .idle && state != .selected {
            for multiple in [true, false] {
                let expected = state == .yourWrongAnswer ? "xmark.circle.fill" : "checkmark.circle.fill"
                #expect(OptionRow.mark(state, multiple: multiple) == .icon(expected))
                #expect(state.value != nil, "never the mark alone")
            }
        }
    }

    // MARK: The result

    @Test("Under the page, unless the words need it: very large text, a low window, the crisis sheet, another look")
    func place() {
        func place(_ height: CGFloat, isWhite: Bool = true, huge: Bool = false, _ status: GradingStatus = .graded(.correct)) -> FeedbackPlace {
            .of(isWhite: isWhite, hasHugeText: huge, screenHeight: height, status: status)
        }
        for height: CGFloat in [500, 667, 844, 1180] { #expect(place(height) == .dock) }
        #expect(place(499) == .page && place(844, huge: true) == .page && place(844, isWhite: false) == .page)
        for status in [GradingStatus.graded(.incorrect), .graded(.partial), .notGraded, .ungraded(.offline)] {
            #expect(place(844, status) == .dock)
        }
        #expect(place(844, .ungraded(.support)) == .page)
    }

    /// The fixture's first step, answered.
    private func answered(_ option: String) -> LessonMachine {
        var machine = Fixture.machine()
        _ = machine.send(.choose(option))
        _ = machine.send(.submit)
        return machine
    }

    private func dock(_ machine: LessonMachine, step: LessonStep? = nil, place: FeedbackPlace = .dock, isShown: Bool = true) -> FeedbackDock? {
        let step = step ?? machine.currentStep
        return FeedbackDock(step: step, current: machine.currentStep.id, record: machine.attempt.record(step.id),
                            place: place, isShown: isShown, isAnimated: true)
    }

    @Test("The foot has the result of the model's own step, from the panel's beat until Try again")
    func dockValue() throws {
        var machine = answered("a")
        let shown = try #require(dock(machine))
        #expect(shown.submission.status == .graded(.incorrect) && !shown.revealed)
        #expect(dock(machine, isShown: false) == nil, "the row answers first")
        #expect(dock(machine, place: .page) == nil)
        _ = machine.send(.tryAgain)
        #expect(dock(machine) == nil)
        #expect(dock(Fixture.machine()) == nil, "nothing answered yet")
    }

    @Test("A step that is fading out has given up the foot: the button there is the next one's")
    func dockOfAnotherStep() {
        var machine = answered("b")
        let old = machine.currentStep
        #expect(dock(machine, step: old) != nil)
        _ = machine.send(.advance(from: old.id))
        #expect(machine.currentStep.id != old.id && dock(machine, step: old) == nil)
    }

    @Test("While an answer is being checked there is nothing to show, and support is never in the foot")
    func dockOfWriting() throws {
        var machine = Fixture.machine()
        for _ in 0..<5 { machine.passCurrent() }
        _ = machine.send(.editText("I'd look for the study."))
        let token = try #require(machine.send(.submit).effects.lazy.compactMap { effect -> Int? in
            if case .requestEvaluation(_, let token, _) = effect { return token }
            return nil
        }.first)
        #expect(dock(machine) == nil)
        _ = machine.send(.evaluationFailed(token: token, .support))
        let place = FeedbackPlace.of(isWhite: true, hasHugeText: false, screenHeight: 844, status: machine.currentRecord.lastSubmission?.status)
        #expect(dock(machine, place: place) == nil)
    }

    @Test("Each result keeps its icon and its words, and a miss has no red on white")
    func looks() {
        let statuses: [GradingStatus] = [.graded(.correct), .graded(.partial), .graded(.incorrect), .notGraded, .pending, .ungraded(.offline)]
        let looks = statuses.map(FeedbackLook.init(status:))
        #expect(looks.map(\.title) == statuses.map(FeedbackLook.title(for:)))
        #expect(Set(looks.map(\.icon)).count == looks.count)
        #expect(looks[0].softFill == BrandColor.successSoft && looks[0].ink == BrandColor.successText)
        #expect(looks[2].softFill == BrandColor.surfaceElevated && looks[2].ink == BrandColor.textSecondary && looks[2].titleInk == BrandColor.text)
        #expect(looks[2].tint == BrandColor.errorText, "the other look's, as it was")
        #expect(looks[1].softFill == BrandColor.accentSoft && looks[5].softFill == BrandColor.surfaceElevated)
    }

    // MARK: The page

    @Test("The page's end comes into view for a panel or an opened card, the answers' for a result under the page")
    func scrollTargets() {
        #expect(FeedbackPlace.page.scrollTarget == "bottom" && FeedbackPlace.dock.scrollTarget == "answers")
        #expect(HintList.scrollID == "hints")
    }

    @Test("Mina's place on a white page: the kit's margins and her 84 points", arguments: [
        (CGRect(x: 0, y: 130, width: 390, height: 600), 24.0), (CGRect(x: 0, y: 130, width: 820, height: 900), 90.0),
    ])
    func firstSeat(_ page: CGRect, left: Double) {
        let seat = HelperRow.firstSeat(on: page, in: .white)
        #expect(seat.minX == left && seat.minY == 152 && seat.height == 84 && seat.width == CastView.width(visible: 84, .mina))
        #expect(LessonColumn.of(.white) == .white && LessonColumn.of(.night) == .classic)
    }

    // MARK: The finish

    @Test("The unit's share comes from the app, and not after an answer that brought up support")
    func unitShare() async throws {
        let share = try #require(UnitShare(before: 2, done: 3, total: 4))
        func model(_ outcome: EvaluationOutcome, _ share: UnitShare?) -> LessonPlayerModel {
            var machine = Fixture.machine()
            for _ in 0..<5 { machine.passCurrent() }
            return LessonPlayerModel(machine: machine, host: LessonPlayerHost(
                saveAttempt: { _ in }, evaluate: { _ in outcome }, lessonCompleted: { _, _ in }, unitShare: { share }, exit: { _ in }), resumed: false)
        }
        #expect(model(.failed(.offline), share).unitShare == share && model(.failed(.offline), nil).unitShare == nil)
        let quiet = model(.failed(.support), share)
        quiet.send(.editText("I'd hold off."))
        quiet.send(.submit)
        for _ in 0..<200 where !quiet.showsCrisisSupport { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(quiet.showsCrisisSupport && quiet.unitShare == nil)
        quiet.showsCrisisSupport = false
        #expect(quiet.unitShare == nil)
    }

    @Test("The unit as the other lesson screens name it; Basics has none")
    func unitLabel() {
        #expect(FinishStepView.unitLabel(lessonId: "u1_l3") == "UNIT 01")
        #expect(FinishStepView.unitLabel(lessonId: "u10_l2") == "UNIT 10")
        #expect(FinishStepView.unitLabel(lessonId: "b1_l1") == nil && FinishStepView.unitLabel(lessonId: "u") == nil)
    }

    @Test("The confetti starts where Merc stands, whatever the window's place on the screen")
    func partyOrigin() {
        let party = FinishParty(start: .now, middle: CGPoint(x: 300, y: 250))
        let origin = party.origin(in: CGRect(x: 100, y: 50, width: 400, height: 800))
        #expect(origin == UnitPoint(x: 0.5, y: 0.25))
        #expect(party.origin(in: .zero) == .center)
    }
}
