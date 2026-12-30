import SwiftUI
import DesignSystem
import NetworkingKit

// "Report response" in Daily Debate (App Store Guideline 1.2): the same menu,
// reasons and endpoint (`POST /api/report`) as a chat or lesson reply, on
// everything Mars writes here: his opener, each rebuttal, each round's reason
// and the two coaching lines.

/// One thing Mars wrote, and the argument it answered (nil for the opener and
/// the coaching lines).
struct DailyDebateReportable: Equatable, Sendable {
    let content: String
    let argument: String?

    init(_ content: String, answering argument: String? = nil) {
        self.content = content
        self.argument = argument
    }
}

/// What became of a report. `sent` only once the server has answered.
public enum DailyDebateReportOutcome: Equatable, Sendable {
    case sent
    case failed(String)
}

extension DailyDebateGameModel {
    /// Report a line of Mars's. The surface is `chat`, since the server takes
    /// only `chat` and `lesson`; the mode says it was Daily Debate.
    func report(_ line: DailyDebateReportable, reason: ReportReason) async -> DailyDebateReportOutcome {
        guard let reporting = center.reporting, !isStopped else {
            return .failed(DailyDebateCopy.reportUnavailable)
        }
        do {
            try await reporting.reportResponse(
                content: line.content,
                reason: reason,
                userMessage: line.argument,
                context: ReportContext(surface: "chat", mode: "daily_debate",
                                       appVersion: Self.appVersion),
                sessionId: try center.sessionId()
            )
            return .sent
        } catch let error as APIError {
            return .failed(error.userFacingMessage)
        } catch {
            return .failed(DailyDebateCopy.reportFailed)
        }
    }

    /// Nil under `swift test`, which has no app bundle version.
    private static var appVersion: String? {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }
}

// MARK: - Views

extension View {
    /// The long-press (right-click on the Mac) menu, on the line's bubble.
    func reportMenu(_ onReport: @escaping (ReportReason) -> Void) -> some View {
        contextMenu {
            Menu(DailyDebateCopy.report, systemImage: "flag") {
                ForEach(ReportReason.allCases, id: \.self) { reason in
                    Button(reason.title) { onReport(reason) }
                        .accessibilityIdentifier("report.\(reason.rawValue)")
                }
            }
        }
    }

    /// The same reasons as VoiceOver actions, on the line's one element.
    func reportActions(_ onReport: @escaping (ReportReason) -> Void) -> some View {
        accessibilityActions {
            ForEach(ReportReason.allCases, id: \.self) { reason in
                Button(DailyDebateCopy.reportAction(reason)) { onReport(reason) }
            }
        }
    }

    /// Says what happened to a report, once the server has answered.
    func reportOutcomeAlert(_ outcome: DailyDebateReportOutcome?, isPresented: Binding<Bool>) -> some View {
        self.brandPrompts {
            $0.alert(outcome == .sent ? DailyDebateCopy.reported : DailyDebateCopy.reportNotSent, isPresented: isPresented) {
                Button(DailyDebateCopy.ok, role: .cancel) {}
            } message: {
                switch outcome {
                case .failed(let why): Text(why)
                case .sent, nil: Text(DailyDebateCopy.reportThanks)
                }
            }
        }
    }
}
