import Foundation

/// DRAFT wording for what Settings and Privacy choices say about a student's
/// data, in one place for the adult and lawyer review (COPY_REVIEW.md lists
/// the code or the page behind each claim).
enum PrivacyDraftCopy {
    // MARK: Delete my data

    /// What a reset erases besides the chats. `showsStreak` is false with
    /// study days (`LocalDataEraser` empties `StudyLoopStore`).
    static func erased(studyAlso: Bool, showsStreak: Bool) -> String {
        let days = showsStreak ? ", streak" : studyAlso ? ", study days" : ""
        return "lessons\(days)\(studyAlso ? ", progress and saved study topics" : " and progress")"
    }

    static func deleteAlert(studyAlso: Bool, showsStreak: Bool = true, device: String = "device") -> String {
        "This erases your chats, \(erased(studyAlso: studyAlso, showsStreak: showsStreak)) "
            + "on this \(device) and on our server, and gives you a new anonymous ID. This can't be undone."
    }

    static func deleteFooter(showsStreak: Bool = true, device: String = "device") -> String {
        "Deleting your data erases your chats, \(erased(studyAlso: false, showsStreak: showsStreak)) on this \(device) and on our server, "
            + "and gives you a new anonymous ID. What Anthropic already has follows its own schedule: see Privacy choices. "
            + "Copy your session ID before you contact us about your data: it's how we find it."
    }

    // MARK: Privacy choices

    static let whereMessagesGo =
        "Your messages, and any photos you attach, are sent through our server to Anthropic's Claude, "
        + "which writes Merc's replies."
    static let howLongTitle = "How long they're kept"
    static let howLong =
        "Our server keeps your chats and Daily Debate messages under your anonymous ID for 30 days, then deletes them. "
        + "It keeps your side, tiles and score in each debate for 400 days. "
        + "A debate also sends this device's time zone, which isn't stored. "
        + "A photo is deleted once Merc's reply to it is done, or after an hour if there is no reply. "
        + "If you report something Merc wrote, that text and your message before it are kept for 180 days. "
        + "Deleting the app doesn't delete any of this."
    static let anthropicTitle = "What Anthropic keeps"
    static let anthropic =
        "Anthropic says it deletes what we send it, and its replies, within 30 days. It can keep them longer, "
        + "up to 2 years, if its systems flag a message for breaking its rules, or if the law requires it. "
        + "Deleting your data here doesn't delete Anthropic's copy sooner."
    static let noAccounts =
        "There's no sign-up, and Mercurius works without your name or email. If you type your name on a certificate, "
        + "it stays on this device. This device holds a random ID, and your chats are kept under it. If you typed your age during setup, this device keeps only the age range it falls in, "
        + "never the number, and neither is sent to us."

    static func deleteEverything(studyAlso: Bool) -> String {
        "Deleting your data from Settings, or withdrawing consent below, erases your chats and "
            + "progress\(studyAlso ? " (saved study topics included)" : "") on this device and on our server. "
            + "Deleting gives you a new ID; withdrawing removes it, and a new one is made only if you agree again. "
            + "A daily count for your network, without your ID, is kept for 2 days."
    }

    // MARK: Saved study topics

    /// The labels stay; what practice needs is sent. Shared by Settings and
    /// Privacy choices.
    static let studyFooter =
        "Saves a short subject, topic and skill when you answer Merc's question or a practice question, or tap Save, "
        + "plus your practice results and unfinished practice, on this device. Not your chats or photos. "
        + "When you practice, the topic is sent to write the questions, with some of your earlier practice questions so "
        + "they don't repeat. From a chat, your question is sent too (for a photo, Merc's answer to it as well). "
        + "Turning it off stops new saving; clearing deletes what's saved."
    static let studyDisclosure =
        "If you turn on Save topics, a short subject, topic and skill and your practice results are kept on this device. "
        + "To write practice questions, the skill, some of your earlier practice questions and, when you practice from a "
        + "chat, your question (for a photo, Merc's answer to it as well) are sent through our server to Claude like a "
        + "chat message. Your answers go to our server to be checked, and some to Claude for "
        + "feedback. Our server keeps each set, encrypted, for up to 24 hours, and remembers which questions you "
        + "answered for up to 30 days. "
        + "Clearing saved topics removes them from this device; deleting your data removes them there and on our server."
    /// `StudyLoopStore`: kept whatever the switch says, dates and no topics.
    static let studyDaysDisclosure =
        "The days you studied, your weekly goal and what you earned are kept on this device, even with Save topics off, and aren't sent to us. "
        + "Clearing saved topics removes the days and what you earned; deleting your data removes all of it."

    // MARK: Test dates and reminders

    static let reviewTitle = "Test dates and reminders"
    static let reviewToggle = "Remind me on review days"
    static let review =
        "A test date you set, and the time you pick for reminders, are kept on this device and never sent to us. "
        + "The device itself shows the reminder. It says a review is ready, without naming a topic. "
        + "Deleting your data removes the dates and any reminder still to come."

    // MARK: Usage counts

    static let usageTitle = "Usage counts"
    static let usageToggle = "Share usage counts"
    static let usage =
        "Counts of what gets used, such as a question sent or a review done, so we can tell whether the app helps. "
        + "They carry no ID, message text, photo, subject or topic. Our server adds them to a daily total, "
        + "kept for 90 days (400 for Daily Debate), and can't tell whose they were. That also means a count already sent can't be taken back out."
}
