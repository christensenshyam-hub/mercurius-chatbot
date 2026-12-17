import Testing
import UserNotifications
@testable import EngagementFeature

/// Retention audit 2026-12-16, finding 17: iOS never re-asks after a
/// "Don't Allow", so the reminder switches point to Settings; and a reminder
/// arriving mid-lesson doesn't interrupt it with a banner.
@Suite("Notification permission and lesson-time banners")
struct NotificationPermissionTests {
    @Test("A refused switch shows the Settings help")
    func refusedSwitch() {
        #expect(RemindersSection.showsSettingsHelp(enableRefused: true, systemDenied: true, reminderWanted: false))
        #expect(RemindersSection.showsSettingsHelp(enableRefused: true, systemDenied: false, reminderWanted: false))
    }

    @Test("A wanted reminder with notifications off in Settings shows the help without a tap")
    func wantedButDenied() {
        #expect(RemindersSection.showsSettingsHelp(enableRefused: false, systemDenied: true, reminderWanted: true))
    }

    @Test("No help when nothing is wanted, or when iOS hasn't said no")
    func noHelp() {
        #expect(!RemindersSection.showsSettingsHelp(enableRefused: false, systemDenied: true, reminderWanted: false))
        #expect(!RemindersSection.showsSettingsHelp(enableRefused: false, systemDenied: false, reminderWanted: true))
        #expect(!RemindersSection.showsSettingsHelp(enableRefused: false, systemDenied: false, reminderWanted: false))
    }

    @Test("The Settings button has words and somewhere to go")
    @MainActor
    func settingsButton() {
        #expect(RemindersSection.openSettingsTitle.hasPrefix("Open"))
        #expect(RemindersSection.openSettingsTitle.hasSuffix("Settings"))
        #expect(RemindersSection.notificationSettingsURL != nil)
    }

    @Test("The Settings button's hint says where it really goes")
    func settingsHint() {
        #if os(macOS)
        // The Mac link opens the Notifications pane, not Mercurius's entry.
        #expect(RemindersSection.openSettingsHint == "Opens Notifications in System Settings.")
        #else
        #expect(RemindersSection.openSettingsHint == "Opens notification settings for Mercurius.")
        #endif
    }

    @Test("No center in the test host: never reported as denied")
    @MainActor
    func noCenterNotDenied() async {
        #expect(await NotificationScheduler().notificationsDenied() == false)
    }

    @Test("Outside a lesson a reminder shows as a banner with sound")
    func bannerOutsideLesson() {
        let options = NotificationRouter.presentationOptions(inLesson: false)
        #expect(options.contains(.banner))
        #expect(options.contains(.sound))
        #expect(options.contains(.list))
    }

    @Test("Inside a lesson a reminder goes quietly to the list: no banner, no sound")
    func quietInLesson() {
        let options = NotificationRouter.presentationOptions(inLesson: true)
        #expect(!options.contains(.banner))
        #expect(!options.contains(.sound))
        #expect(options.contains(.list))
    }

    @Test("The shell's lesson flag reaches the router")
    @MainActor
    func lessonFlag() {
        let router = NotificationRouter.shared
        router.isInLesson = true
        #expect(router.isInLesson)
        router.isInLesson = false
        #expect(!router.isInLesson)
    }
}
