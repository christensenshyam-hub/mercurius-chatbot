import XCTest
import DesignSystem
import SwiftUI
import UIKit
@testable import ChatFeature

/// Merc's reply text must grow with Dynamic Type exactly as much as the
/// student's own text does. MarkdownUI applies Dynamic Type to its theme's
/// font size itself, so the bubble once handed it an already-scaled size and
/// the reply was scaled twice: about 1.65x too big at AX1 and 3x at AX5,
/// with words broken mid-word ("Her / e's"). A snapshot at the default size
/// can't catch that (the scale factor there is 1), so this measures how much
/// a one-line reply grows between Large and AX3 against a one-line student
/// bubble. In the free chat only the student's words have a bubble round them,
/// and its padding doesn't grow, so there the bubble is measured without it.
/// The two are rendered by the real `MessageBubbleView` on iOS,
/// where Dynamic Type applies (the SPM tests run on macOS).
@MainActor
final class ReplyTextScaleTests: XCTestCase {

    private static let width: CGFloat = 393

    private func height(of message: ChatMessage, lessonStyle: Bool = false,
                        size: DynamicTypeSize) -> CGFloat {
        let view = MessageBubbleView(message: message, lessonStyle: lessonStyle)
            .environment(\.dynamicTypeSize, size)
            .frame(width: Self.width)
        let host = UIHostingController(rootView: view)
        host.view.frame = CGRect(x: 0, y: 0, width: Self.width, height: 2000)
        host.view.layoutIfNeeded()
        return host.sizeThatFits(in: CGSize(width: Self.width, height: .greatestFiniteMagnitude)).height
    }

    /// How many times taller a message is at `size` than at Large, without
    /// `padding`: the part of its height that stays the same.
    private func growth(_ message: ChatMessage, lessonStyle: Bool = false, padding: CGFloat = 0,
                        to size: DynamicTypeSize) -> CGFloat {
        (height(of: message, lessonStyle: lessonStyle, size: size) - padding)
            / (height(of: message, lessonStyle: lessonStyle, size: .large) - padding)
    }

    /// Over and under the student's words in their bubble (`userBubble`).
    private static let bubblePadding = 2 * BrandSpacing.md

    private let student = ChatMessage(role: .user, content: "Hi")
    private let merc = ChatMessage(role: .assistant, content: "Hi")

    func testSanityTheStudentBubbleGrowsWithDynamicType() {
        // If this fails, the host isn't applying Dynamic Type and the
        // comparisons below prove nothing.
        XCTAssertGreaterThan(growth(student, to: .accessibility3), 1.3)
    }

    func testFreeChatReplyGrowsLikeTheStudentBubble() {
        for size in [DynamicTypeSize.xxxLarge, .accessibility1, .accessibility3] {
            let reply = growth(merc, to: size)
            let own = growth(student, padding: Self.bubblePadding, to: size)
            // Text against text, with some slack for line spacing. Scaled
            // twice, the reply grows about as much again as the student's.
            XCTAssertLessThan(reply, own * 1.2,
                              "At \(size) Merc's reply grew \(reply)x but the student's bubble \(own)x")
            XCTAssertGreaterThan(reply, own * 0.8,
                                 "At \(size) Merc's reply grew only \(reply)x against \(own)x")
        }
    }

    func testLessonReplyGrowsLikeTheStudentBubble() {
        let reply = growth(merc, lessonStyle: true, to: .accessibility3)
        let own = growth(student, to: .accessibility3)
        XCTAssertLessThan(reply, own * 1.25,
                          "At AX3 the lesson reply grew \(reply)x but the student's bubble \(own)x")
    }
}
