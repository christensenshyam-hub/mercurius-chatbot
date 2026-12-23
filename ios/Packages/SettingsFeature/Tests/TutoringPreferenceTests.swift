import Testing
import Foundation
@testable import SettingsFeature
import NetworkingKit

/// Spec R2: "Start new chats with" is the only explicit tutoring preference.
@Suite("Tutoring preference")
@MainActor
struct TutoringPreferenceTests {
    @Test("Unset means no explicit preference: new chats answer first")
    func unset() {
        let preferences = InMemoryPreferenceStore()
        let store = TutoringPreferenceStore(preferences: preferences)
        #expect(store.explicitDefault == nil)
        #expect(store.effectiveDefault == .answerFirst)
        #expect(TutoringPreferenceStore.storedDefault(in: preferences) == .answerFirst)
    }

    @Test("A choice is stored under chat.tutoringDefault and read back")
    func explicitChoice() {
        let preferences = InMemoryPreferenceStore()
        let store = TutoringPreferenceStore(preferences: preferences)
        store.explicitDefault = .guideFirst
        #expect(preferences.string(for: "chat.tutoringDefault") == "guide_first")
        #expect(TutoringPreferenceStore.storedDefault(in: preferences) == .guideFirst)
        #expect(TutoringPreferenceStore(preferences: preferences).explicitDefault == .guideFirst)
        store.explicitDefault = nil
        #expect(preferences.string(for: "chat.tutoringDefault") == nil)
    }

    @Test("An unknown stored value reads as unset")
    func unknownValue() {
        let preferences = InMemoryPreferenceStore()
        preferences.set("socratic_forever", for: TutoringPreferenceStore.key)
        #expect(TutoringPreferenceStore.storedExplicit(in: preferences) == nil)
    }

    @Test("Labels and the How Mercurius teaches copy for both ways")
    func copy() {
        #expect(TutoringPreferenceStore.title(for: .answerFirst) == "Answer first")
        #expect(TutoringPreferenceStore.title(for: .guideFirst) == "Guide me first")
        #expect(HowMercuriusTeachesView.firstPrinciple(answersFirst: false).body.contains("asks questions back before it answers"))
        let answerFirst = HowMercuriusTeachesView.firstPrinciple(answersFirst: true)
        #expect(answerFirst.body.contains("gives you the answer"))
        #expect(answerFirst.body.contains("Guide me first"))
        #expect(!answerFirst.body.contains("by default"))
        #expect(SettingsView.tutoringFooter.contains("Guide me first"))
    }

    @Test("The footer points at the chat's title menu, not the removed pills")
    func footerNamesTheCurrentControl() {
        let footer = SettingsView.tutoringFooter
        #expect(footer.contains("tap its mode at the top of that chat"))
        for style in TutoringStyle.allCases { #expect(footer.contains(style.displayName)) }
        #expect(!footer.localizedCaseInsensitiveContains("pill"))
    }
}
