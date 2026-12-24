import Foundation

/// Words for the learning loop, in one place. Counts and dates only: no
/// percentage, streak, countdown or guilt (`LoopCopyTests`).
public enum LoopCopy {
    // MARK: Progress

    static let noAnswers = "No first answers on fresh problems yet."

    static func counts(correct: Int, answered: Int, days: Int, last: String) -> String {
        "\(correct) of \(answered) first \(answered == 1 ? "answer" : "answers") right, on \(days) \(days == 1 ? "day" : "days"). Last one \(last)."
    }

    static func checkDueSince(_ date: String) -> String { "Check due since \(date)." }
    static func nextCheck(_ date: String) -> String { "Next check \(date)." }

    // MARK: Study days

    static func studyDays(count: Int, goal: Int) -> String {
        let goalDays = "\(goal) study \(goal == 1 ? "day" : "days")"
        if count == 0 { return "Your goal this week is \(goalDays)." }
        let done = "\(count) study \(count == 1 ? "day" : "days") this week."
        return count >= goal ? "\(done) That's your goal." : "\(done) Your goal is \(goal)."
    }

    /// `isReview`: every one of them has been practiced before.
    static func ready(first: String, count: Int, isReview: Bool = true) -> String {
        guard count == 1 else {
            return "Ready now: \(count) short \(isReview ? "reviews" : "problems"), starting with \(first)."
        }
        return isReview ? "Ready now: a short review of \(first)." : "Ready now: a first problem on \(first)."
    }

    static func firstProblem(_ name: String) -> String { "Ready when you are: a first problem on \(name)." }

    static func readyTomorrow(_ name: String) -> String { "Next up: a short review of \(name), ready tomorrow." }
    static func readyOn(_ name: String, date: String) -> String { "Next up: a short review of \(name), ready \(date)." }
    static let nothingScheduled = "Ready when you are: a fresh problem on any topic."

    static let studyDaysTitle = "Study days"
    /// What counts, in the words of `StudyDayLog.add`.
    static let studyDaysNote = "A day counts when you answer a fresh practice question on your own, right or wrong."
    static let goalTitle = "Goal for each week"
    static func goalOption(_ days: Int) -> String { days == 1 ? "1 day" : "\(days) days" }

    // MARK: Achievements

    static let earnedTitle = "What you've done"
    static let earnedEmpty = "A problem you answer on your own, a review you finish and a skill you still have a week later show up here."
    static func earned(_ detail: String, skill: String?, date: String) -> String {
        "\([skill, date].compactMap { $0 }.joined(separator: ", ")). \(detail)"
    }

    // MARK: Test dates

    static let noTopics = "Save a topic in this subject and its reviews are planned before your test."
    static let noneLeft = "No more reviews are planned before this test."

    /// `most` reviews for the topic with the most, out of `topics`;
    /// `everyTopic` when they all get that many; `without` get none in time.
    static func planned(topics: Int, most: Int, everyTopic: Bool, without: Int) -> String {
        let reviews = "\(most) short \(most == 1 ? "review" : "reviews")"
        let verb = most == 1 ? "is" : "are"
        if topics == 1 { return "\(reviews) \(verb) planned before your test." }
        if everyTopic { return "\(reviews) of each topic \(verb) planned before your test." }
        let line = "Up to \(reviews) of each topic \(verb) planned before your test, at most \(ReviewQueue.dailyCap) a day."
        return without == 0 ? line : "\(line) That leaves \(without) of \(topics) topics with no review before it."
    }

    static func cramming(daysUntilTest days: Int) -> String {
        switch days {
        case 0: return "Your test is today, so there's no time to space reviews before it."
        case 1: return "Your test is tomorrow. This is cramming: it can help for the test, but it fades fast."
        default: return "Your test is very close. This is cramming: it can help for the test, but it fades fast."
        }
    }

    /// What tomorrow's list holds of the subject's topics.
    static func tomorrow(topics: Int, reviewed: Int) -> String {
        if reviewed == topics {
            return topics == 1 ? "One review is set for tomorrow." : "One review of each topic is set for tomorrow."
        }
        return "There's room for \(reviewed) of \(topics) topics tomorrow, at most \(ReviewQueue.dailyCap) reviews a day."
    }

    // MARK: Reminders

    static let reminderTitle = "Merc"
    static let reminderBody = "A short review is ready whenever you'd like it."

    // MARK: In Study

    static let readyTitle = "Ready for review"
    static let readyNote = "One new question each. Answer it on your own and it counts as the review."
    static let testDatesTitle = "Test dates"
    static let testDatesNote = "Set a date and Merc spreads short reviews before your test."
    static let addTestDate = "Add a test date"
    static let changeTestDate = "Change test date"
    static let subjectLabel = "Subject"
    static let dateLabel = "Test date"
    static let saveDate = "Save date"
    static let removeDate = "Remove date"
    static let dateNotSaved = "That didn't save on this device. Try again."
    static func testOn(_ date: String) -> String { "Test \(date)" }

    static let reminderOffer = "Want a reminder on review days?"
    static let reminderToggle = "Remind me on review days"
    static let reminderRules = "At most one a day, and only when a review is ready. Never between 9 PM and 7 AM, or from 8 AM to 3 PM on weekdays. The reminder doesn't name your topics."
    static let reminderTime = "Time"
    static let remindMe = "Remind me"
    static let noReminder = "Not now"
    static let turnOffLater = "You can turn this off in Study whenever you like."
    static func schoolDays(_ time: String) -> String { "On weekdays it comes at \(time), outside school hours." }
    static func weekends(_ time: String) -> String { "On weekends it comes at \(time)." }
    static func everyDay(_ time: String) -> String { "It comes at \(time), outside the quiet hours." }
    static let notificationsOff = "Notifications are off for Mercurius. You can turn them on in the Settings app."
    static let openSettings = "Open Settings"
}
