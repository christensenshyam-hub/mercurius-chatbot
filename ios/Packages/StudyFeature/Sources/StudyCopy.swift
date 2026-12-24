import Foundation
import PersistenceKit

/// Study and Progress copy, in one place and pinned by `StudyCopyTests`.
/// Real values only, singular/plural aware; never an invented exam, streak,
/// completion time or weak topic (spec §8).
public enum StudyCopy {
    // MARK: Study

    public static let studyTitle = "Study"
    public static let quickReviewLabel = "Practice this week's questions"
    public static let chooseTopicTitle = "Choose a topic"
    public static let chooseTopicPrompt = "AP Chemistry, limiting reactants"
    /// Under a Start button that is waiting for a topic.
    public static let startNeedsTopic = "Type a topic above to start."
    public static let startNeedsSubject = "Pick a saved subject or type a topic to start."
    public static let savedSubjectTitle = "Saved subject"
    public static let questionsLabel = "Questions"
    public static func startLabel(count: Int) -> String { "Start \(count) questions" }
    public static let topicLabel = "Course and topic"
    public static let typedTopicLabel = "Or type a course and topic"
    public static let chooseTopicHint = "Type a course and topic. Merc writes fresh questions on it."
    public static let topicPrivacyNote = "The topic you type is sent to Merc to write the questions."
    public static let buildTestLabel = "Build a test"
    public static let savedSubjectsTitle = "Saved subjects"
    public static let recentSkillsTitle = "Recent skills"
    public static let unfinishedTitle = "Unfinished practice"
    public static let startersTitle = "Starter topics"
    public static let startersNote = "Written by Mercurius to get you started. Not official exam content and not a full course."
    public static let manageLabel = "Manage saved topics"
    public static let emptyStudy = "Nothing saved yet. Choose a topic below, or ask Merc a question and save its topic for practice."
    public static let unavailable = "Practice isn't available right now. Your saved topics and results are still here."
    public static let notSavingNote = "Topics aren't being saved, so practice results last only until you close the app."
    public static let turnOnSaving = "Save topics"
    public static let topicPracticeLabel = "Topic practice"

    public static func weeklyRecap(count: Int, subject: String?, reviewSize: Int) -> String {
        let noun = count == 1 ? "topic" : "topics"
        let what = subject.map { "\(count) \(inSentence($0)) \(noun)" } ?? "\(count) \(noun)"
        return "You practiced \(what) this week. Try a \(reviewSize)-question review."
    }

    /// A subject inside a sentence: a common word is lowercased ("3
    /// chemistry topics"); a name with capitals after its first letter keeps
    /// them ("AI literacy"), and so does "English".
    static func inSentence(_ subject: String) -> String {
        guard subject.dropFirst().allSatisfy({ !$0.isUppercase }), subject != StudySubject.english.rawValue
        else { return subject }
        return subject.lowercased()
    }

    public static func savedReviewLine(count: Int, reviewSize: Int) -> String {
        "You have \(count) saved \(count == 1 ? "topic" : "topics"). Try a \(reviewSize)-question review."
    }

    public static func skillCount(_ count: Int) -> String {
        "\(count) \(count == 1 ? "skill" : "skills")"
    }

    public static func resumeLine(position: Int, total: Int) -> String {
        "Question \(min(position + 1, max(total, 1))) of \(max(total, 1))"
    }

    // MARK: Sessions

    public static let practiceModeLabel = "Practice with feedback"
    public static let practiceModeDetail = "See how you did after each question, with a hint when you miss."
    public static let testModeLabel = "Test"
    public static let testModeDetail = "No hints or answers until you submit. Then review what you missed."
    public static let submitTest = "Submit test"
    public static let nextQuestion = "Next question"
    public static let previousQuestion = "Previous"
    public static let seeResults = "See results"
    public static let retryMissed = "Retry missed skills"
    public static let harder = "Try a harder one"
    public static let finish = "Finish"
    public static let backToResults = "Back to results"
    public static let leaveTitle = "Leave this practice?"
    public static let leaveSaved = "Your answers so far are kept. Pick it up again from Study."
    public static let leaveTransient = "Topics aren't being saved, so this practice will be lost."
    /// Checked answers this device refused to save.
    public static let leaveUnsaved = "Your checked answers didn't save on this device. They'll be lost if the app closes before they can."
    public static let discardTitle = "Discard this practice?"
    public static let discardMessage = "Its questions and any answers not yet checked go. Results already counted stay."
    /// The student is done with the last question here; the next isn't ready.
    public static let loadingMore = "Writing the next question…"
    /// Beside it: stop the rest and use the questions already here.
    public static let stopWriting = "Finish with these questions"
    public static let tryAgain = "Try again"
    /// Under "Unfinished practice", a set closed before its first question.
    public static let notStarted = "Not started yet"

    /// Spoken when a question the student was waiting for comes.
    public static func questionReady(_ index: Int) -> String {
        "Question \(index + 1) is ready."
    }
    public static let notAnswered = "Not answered"
    public static let notGraded = "Not graded"
    public static let unansweredWarning = "Questions you skip aren't counted either way."
    public static let testNote = "Test: answers are checked when you submit."

    public static func loading(count: Int) -> String {
        "Writing \(count) fresh \(count == 1 ? "question" : "questions")…"
    }

    public static func shortSession(got: Int, asked: Int) -> String {
        if got == 0 { return "Merc couldn't write questions it could check on this. Try again or pick another topic." }
        return "Merc could write \(got) of \(asked) questions it could check, so this session is shorter."
    }

    public static func position(_ index: Int, of total: Int) -> String {
        "Question \(index + 1) of \(total)"
    }

    public static func score(correct: Int, of graded: Int) -> String {
        "You got \(correct) of \(graded) right."
    }

    public static func keyMistake(question: Int, slip: String?, skill: String) -> String {
        if let slip { return "Question \(question) (\(skill)): \(slip)" }
        return "Question \(question) (\(skill)) is worth another look."
    }

    public static let allCorrect = "Every question right. Try a harder one, or finish here."
    public static let nothingGraded = "Nothing was checked this time, so nothing was counted."

    // MARK: Progress

    public static let progressTitle = "Progress"
    public static let noAttempts = "No independent attempts yet"
    public static let limitedEvidence = "Limited evidence"
    public static let worthRevisitingTitle = "Worth revisiting"
    public static let bySubjectTitle = "Your results"
    public static let progressExplainer = "Only your first answer on a fresh practice or test question counts here. Homework questions and replies to Merc's questions don't."
    public static let progressEmpty = "Your first answer to a fresh practice question shows up here."
    public static let aiLiteracyLink = "AI literacy progress"
    public static let aiLiteracyDetail = "Streak, lessons, certificates and badges"
    public static let transientTitle = "This session only (not saved)"
    /// The same list once saving is on, true of all of it: answered before
    /// saving was on, or a topic that is never saved.
    public static let keptForNowTitle = "Until you close the app"
    public static let keptForNowNote = "You answered these before saving was on, or the topic names a person or a school, which is never saved."
    public static let savedForReviewReason = "You saved this for review."
    public static let practiceAction = "Practice"
    public static let reviewAction = "Start a 5-question review"

    public static func missedReason(missed: Int, of attempted: Int) -> String {
        "You missed \(missed) of your last \(attempted) \(attempted == 1 ? "question" : "questions")."
    }

    public static func countsLabel(correct: Int, attempted: Int, since: String) -> String {
        "\(correct) of your last \(attempted) right · since \(since)"
    }

    public static func practiceSkill(_ name: String) -> String { "Practice \(name)" }

    static func shortDate(_ date: Date, calendar: Calendar, locale: Locale) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.locale = locale
        formatter.timeZone = calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate("MMMd")
        return formatter.string(from: date)
    }

    // MARK: Saved topics

    public static let savedTopicsTitle = "Saved topics"
    public static let savingToggle = "Save topics for practice"
    public static let savingExplainer = "Saves a short subject, topic and skill when you answer Merc's question or a practice question, or when you tap Save. Your practice results and unfinished practice are saved on this device too. Not your chats or photos. Practice questions are written by Claude, through our server, from the topic, some of your earlier practice questions and, when you practice from a chat, your question (for a photo, Merc's answer to it as well). Our server keeps each set it writes, encrypted, for up to 24 hours."
    public static let savingOffNote = "Turning this off stops new saving. What's already saved stays until you clear it."
    public static let clearLabel = "Clear saved topics"
    public static let clearTitle = "Clear saved topics?"
    /// `studyDays`: they and the achievements go too (`StudyLoopStore`).
    public static func clearMessage(studyDays: Bool) -> String {
        "This deletes every saved topic, practice result\(studyDays ? ", study day" : "") and unfinished practice on this device\(studyDays ? ", and what you earned" : ""). Your chats aren't touched. You can undo this right after, but not once you practice, save a topic, answer or correct Merc, delete a chat or leave the app."
    }
    public static let clearedNotice = "Saved topics cleared."
    public static let removeLabel = "Remove"
    public static let editLabel = "Edit labels"
    public static let subjectLabel = "Subject"
    public static let topicFieldLabel = "Topic"
    public static let skillFieldLabel = "Skill"
    public static let unassignedNote = "These don't fit another subject on the list. Edit the labels to move one."
    /// A change the device refused; nothing changed.
    public static let changeNotSaved = "That didn't save on this device, so nothing changed. Try again."
    /// Changes waiting to be saved, with `retrySavingLabel`.
    public static let unsavedChanges = "Some study changes aren't saved on this device yet."
    public static let retrySavingLabel = "Try again"
}
