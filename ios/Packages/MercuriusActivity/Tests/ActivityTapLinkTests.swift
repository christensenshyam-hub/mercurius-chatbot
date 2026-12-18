import Foundation
import Testing
import EngagementFeature
@testable import MercuriusActivity

/// A tap on the Live Activity reopens the lesson the student left mid-way,
/// through the same `mercurius://lesson/<id>` link a reminder carries.
@Suite("Live Activity tap target")
struct ActivityTapLinkTests {

    @Test("A live or stale card with its lesson opens that lesson")
    func resumesTheLesson() {
        let url = ActivityTapLink.url(lessonId: "u1_l2", resumesLesson: true)
        #expect(url.absoluteString == "mercurius://lesson/u1_l2")
    }

    @Test("The link is the reminders' link, and the app reads the lesson back out of it")
    func matchesLessonDeepLink() {
        for id in ["u1_l1", "u3_l4", "b2_l1"] {
            let url = ActivityTapLink.url(lessonId: id, resumesLesson: true)
            #expect(url.absoluteString == LessonDeepLink.urlString(forLesson: id))
            #expect(LessonDeepLink.lessonId(from: url) == id)
        }
    }

    @Test("No lesson, a finished card, or a malformed id: the path, as before")
    func fallsBackToThePath() {
        #expect(ActivityTapLink.url(lessonId: nil, resumesLesson: true) == ActivityTapLink.session)
        #expect(ActivityTapLink.url(lessonId: "u1_l2", resumesLesson: false) == ActivityTapLink.session)
        #expect(ActivityTapLink.url(lessonId: "", resumesLesson: true) == ActivityTapLink.session)
        #expect(ActivityTapLink.url(lessonId: "u1/../x", resumesLesson: true) == ActivityTapLink.session)
        #expect(ActivityTapLink.url(lessonId: "u1 l2", resumesLesson: true) == ActivityTapLink.session)
        #expect(ActivityTapLink.session.absoluteString == "mercurius://session")
        #expect(LessonDeepLink.lessonId(from: ActivityTapLink.session) == nil)
    }
}
