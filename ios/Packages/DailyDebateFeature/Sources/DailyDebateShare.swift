import Foundation
import NetworkingKit
import DesignSystem

/// The only shareable text Daily Debate makes:
///
///     Mercurius Daily Debate #14
///     🟩🟨🟩⬜🟩  73/100
///     🔥 6 day streak
///     https://trymercurius.com/get
///
/// Built from the number, the tiles, the score and the streak ONLY, so it can
/// never carry the side the student took, the topic or anything they wrote
/// (DailyDebateShareTests pins that). The link has no query string and
/// nothing that says who shared it.
public enum DailyDebateShare {
    /// The same short link as the lesson share card (302s to the App Store).
    public static let getURL = URL(string: "https://trymercurius.com/get")!

    public static func text(number: Int, tiles: [DailyDebateTile], score: Int, streak: Int) -> String {
        var lines = [
            "Mercurius Daily Debate #\(number)",
            "\(squares(tiles))  \(score)/100",
        ]
        if streak > 0 { lines.append("🔥 \(DailyDebateCopy.streak(streak))") }
        lines.append(getURL.absoluteString)
        return lines.joined(separator: "\n")
    }

    static func squares(_ tiles: [DailyDebateTile]) -> String {
        tiles.map { DebateTilePalette.emoji($0.kind) }.joined()
    }
}
