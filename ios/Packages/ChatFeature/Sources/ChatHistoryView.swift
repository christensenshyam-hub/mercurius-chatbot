import SwiftUI
import DesignSystem
import NetworkingKit
import PersistenceKit

/// Reads-from-store list of every saved conversation, grouped by
/// mode. Tapping a row asks the host to reopen that conversation —
/// which fires `ChatViewModel.openConversation(id:)` and dismisses
/// the chat-history surface so the user lands directly back in the
/// chat with the chosen thread loaded.
///
/// Reads happen through `ChatViewModel.archivedConversations()` so
/// the view doesn't need its own store reference; the existing
/// composition pattern (host owns store, passes adapter closures)
/// is preserved.
public struct ChatHistoryView: View {

    /// Closure the host wires to either `chatModel.openConversation(id:)`
    /// (and dismiss the Settings sheet) or — in unit/preview contexts
    /// — a no-op.
    private let onSelect: @MainActor (UUID) -> Void

    /// Closure the host wires to `chatModel.deleteConversation(id:)`
    /// for swipe-to-delete + the destructive confirm sheet. Returns
    /// nothing; the list re-fetches from the provider after the call.
    private let onDelete: @MainActor (UUID) -> Void

    /// Pull function for the underlying conversation list. It faults every
    /// message of every thread, so it runs once on appear and after a
    /// delete — not on each body pass (every search keystroke is one).
    private let load: @MainActor () -> [ConversationSummary]

    @Environment(\.brandLook) private var look

    /// The last `load()`; nil until the first one.
    @State private var loaded: [ConversationSummary]?

    /// Filter pill state: a label from `label(for:)`. `nil` = "All".
    @State private var filter: String? = nil

    /// Free-text search over each conversation's title + preview snippet.
    @State private var searchText: String = ""

    /// Pending-delete target shown in a destructive confirmation sheet.
    /// Optional so absence drives presentation via `.confirmationDialog`.
    @State private var pendingDelete: ConversationSummary? = nil

    /// Spec R2 coaching is on: an ordinary (`socratic`) thread is called by
    /// its tutoring style, "Answer first" or "Guide me first", as the chat's
    /// title menu calls it; otherwise every one guides first.
    private let coach: Bool

    /// The style an ordinary thread with no recorded style and no messages
    /// opens in (`ChatViewModel.newChatTutoring`).
    private let newChatTutoring: TutoringStyle

    public init(
        load: @escaping @MainActor () -> [ConversationSummary],
        onSelect: @escaping @MainActor (UUID) -> Void,
        onDelete: @escaping @MainActor (UUID) -> Void,
        coach: Bool = false,
        newChatTutoring: TutoringStyle = .answerFirst
    ) {
        self.load = load
        self.onSelect = onSelect
        self.onDelete = onDelete
        self.coach = coach
        self.newChatTutoring = newChatTutoring
    }

    /// A thread's mode name in History: the title menu's name for it, with
    /// the style it reopens in (`ConversationSummary.tutoringStyle`). A mode
    /// this build doesn't know shows its raw name.
    static func label(for conversation: ConversationSummary, coach: Bool,
                      newChatTutoring: TutoringStyle = .answerFirst) -> String {
        guard let mode = ChatMode(rawValue: conversation.mode) else { return conversation.mode.capitalized }
        let style = conversation.tutoringStyle(newChat: newChatTutoring)
        return ModeSelectorView.selected(mode: mode, answersFirst: style == .answerFirst, coach: coach).title
    }

    private func label(_ conversation: ConversationSummary) -> String {
        Self.label(for: conversation, coach: coach, newChatTutoring: newChatTutoring)
    }

    /// When a thread was last active, for its row: "Just now" for the first
    /// minute (and for a time a little ahead of the clock), never "in 0s".
    static func timestamp(for date: Date, relativeTo now: Date) -> String {
        guard now.timeIntervalSince(date) >= 60 else { return "Just now" }
        return timestampFormatter.localizedString(for: date, relativeTo: now)
    }

    private static let timestampFormatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        return f
    }()

    public var body: some View {
        let conversations = filteredConversations
        Group {
            if loaded == nil {
                Color.clear
            } else if conversations.isEmpty {
                emptyState
            } else {
                list(conversations: conversations)
            }
        }
        .onAppear { if loaded == nil { loaded = load() } }
        .navigationTitle("Chat History")
#if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
#endif
        .searchable(text: $searchText, prompt: "Search chats")
        .toolbar {
            ToolbarItem(placement: .principal) {
                filterMenu
            }
        }
        .background(BrandColor.background)
        .scrollContentBackground(.hidden)
        .brandPrompts {
            $0.confirmationDialog(
                "Delete this chat?",
                isPresented: Binding(
                    get: { pendingDelete != nil },
                    set: { if !$0 { pendingDelete = nil } }
                ),
                presenting: pendingDelete
            ) { convo in
                Button("Delete", role: .destructive) {
                    onDelete(convo.id)
                    loaded = load()
                    pendingDelete = nil
                }
                Button("Cancel", role: .cancel) { pendingDelete = nil }
            } message: { convo in
                Text("\"\(convo.title)\" will be permanently removed from this device. This can't be undone.")
            }
        }
    }

    // MARK: - Filter menu

    /// Compact mode filter at the navigation title's slot. Populated
    /// only with modes that currently have at least one saved
    /// conversation so the filter doesn't surface useless rows.
    private var filterMenu: some View {
        let present = Set((loaded ?? []).map(label))
        let available = ModeSelectorView.choices(coach: coach).map(\.title).filter(present.contains)

        return Menu {
            Button("All modes", action: { filter = nil })
            if !available.isEmpty {
                Divider()
                ForEach(available, id: \.self) { name in
                    Button(name, action: { filter = name })
                }
            }
        } label: {
            HStack(spacing: BrandSpacing.xs) {
                Text(filter ?? "All modes")
                    .font(BrandFont.subheading)
                    .foregroundStyle(BrandColor.text)
                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(BrandColor.textSecondary)
            }
            .tapTarget()
        }
        .accessibilityLabel("Filter by mode")
        .accessibilityValue(filter ?? "All modes")
    }

    private var filteredConversations: [ConversationSummary] {
        var result = loaded ?? []
        if let filter {
            result = result.filter { label($0) == filter }
        }
        return result.filter { ChatHistorySearch.matches($0, query: searchText) }
    }

    private var isSearching: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // MARK: - List

    private func list(conversations: [ConversationSummary]) -> some View {
        List {
            ForEach(conversations) { convo in
                Button {
                    onSelect(convo.id)
                } label: {
                    ChatHistoryRow(conversation: convo, modeLabel: label(convo))
                }
                .pressStyle(on: look)
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button(role: .destructive) {
                        pendingDelete = convo
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                    // White words stand on it: the darker red on white.
                    .tint(look == .white ? BrandColor.errorText : BrandColor.error)
                }
                .listRowBackground(BrandColor.background)
                .modifier(ChatHistoryRowLine(isFirst: convo.id == conversations.first?.id))
            }
        }
        .listStyle(.plain)
    }

    // MARK: - Empty state

    private var emptyState: some View {
        VStack(spacing: BrandSpacing.md) {
            Image(systemName: isSearching ? "magnifyingglass" : "tray")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(BrandColor.textSecondary)
                .accessibilityHidden(true)
            Text(emptyTitle)
                .font(look == .white ? Font.title3.weight(.semibold) : BrandFont.subheading)
                .foregroundStyle(BrandColor.text)
                .multilineTextAlignment(.center)
            Text(emptySubtitle)
                .font(BrandFont.body)
                .foregroundStyle(BrandColor.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, BrandSpacing.xl)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.vertical, BrandSpacing.xxl)
        .accessibilityElement(children: .combine)
    }

    private var emptyTitle: String {
        if isSearching { return "No chats match your search" }
        return filter.map { "No \($0) chats yet" } ?? "No chats yet"
    }

    private var emptySubtitle: String {
        if isSearching { return "Try a different word or clear the search." }
        return "Start a conversation and it'll show up here."
    }
}

extension ConversationSummary {
    /// How an ordinary thread teaches when it is opened, by the same rule as
    /// `ChatViewModel.currentTutoring`: its recorded style; with none, a
    /// thread saved before styles existed (it has messages) guides first,
    /// and an empty one takes the new-chat default.
    func tutoringStyle(newChat: TutoringStyle) -> TutoringStyle {
        .ofThread(tutoring: tutoring, messageCount: messageCount, newChat: newChat)
    }
}

extension TutoringStyle {
    /// That rule, for a thread's recorded style and number of messages.
    static func ofThread(tutoring: String?, messageCount: Int, newChat: TutoringStyle) -> TutoringStyle {
        tutoring.flatMap(TutoringStyle.init(rawValue:)) ?? (messageCount == 0 ? newChat : .guideFirst)
    }
}

// MARK: - Search

/// Pure search predicate for chat history — matches a conversation's title or
/// preview snippet, case- and diacritic-insensitive. An empty/whitespace query
/// matches everything. Extracted from the view so it's unit-testable.
enum ChatHistorySearch {
    static func matches(_ conversation: ConversationSummary, query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return true }
        // `localizedStandardContains` is the system's search comparison:
        // case- and diacritic-insensitive, locale-aware.
        // Rows show "H₂O"; a student types "H2O".
        return [q, NotationText.display(q)].contains { query in
            conversation.title.localizedStandardContains(query)
                || conversation.preview.localizedStandardContains(query)
        }
    }
}

// MARK: - Row

struct ChatHistoryRow: View {
    let conversation: ConversationSummary
    let modeLabel: String
    @Environment(\.brandLook) private var look
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        Group {
            if look == .white { whiteRow } else { classicRow }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibleSummary)
    }

    // MARK: White

    /// Whose chat it was; nil for a mode this build doesn't know.
    var host: CastMember? { ChatMode(rawValue: conversation.mode)?.host }

    private var whiteRow: some View {
        HStack(alignment: .top, spacing: BrandSpacing.md) {
            // Beside the largest text the face would take the words' room.
            if let host, !textSize.isAccessibilitySize {
                CastBadge(host)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: BrandSpacing.xs) {
                // As at night: under each other when they don't fit.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: BrandSpacing.sm) {
                        whiteMode
                        Spacer(minLength: 0)
                        whiteTime
                    }
                    VStack(alignment: .leading, spacing: BrandSpacing.xxs) {
                        whiteMode
                        whiteTime
                    }
                }
                Text(conversation.title)
                    .brandType(.button)
                    .foregroundStyle(BrandColor.text)
                    .lineLimit(2)
                if !conversation.preview.isEmpty {
                    Text(conversation.preview)
                        .font(.subheadline)
                        .foregroundStyle(BrandColor.textSecondary)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // The line under the row starts where the words do.
            .alignmentGuide(.listRowSeparatorLeading) { $0[.leading] }
        }
        .multilineTextAlignment(.leading)
        .padding(.vertical, 14)
    }

    @ViewBuilder private var whiteMode: some View {
        let name = Text(modeLabel)
            .font(BrandFont.caption.weight(.semibold))
            .foregroundStyle(BrandColor.accentText)
        // The host's own colour, whichever chat is behind the sheet.
        if let host { name.brandTheme(BrandTheme(host)) } else { name }
    }

    private var whiteTime: some View {
        Text(ChatHistoryView.timestamp(for: conversation.updatedAt, relativeTo: Date()))
            .brandType(.label)
            .foregroundStyle(BrandColor.label)
    }

    // MARK: Night and the Mac

    private var classicRow: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.xs) {
            // Side by side while both fit on one line; at the largest text
            // sizes the time goes under the mode.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: BrandSpacing.sm) {
                    modeChip
                    Spacer(minLength: 0)
                    timestamp
                }
                VStack(alignment: .leading, spacing: BrandSpacing.xs) {
                    modeChip
                    timestamp
                }
            }

            Text(conversation.title)
                .font(BrandFont.subheading)
                .foregroundStyle(BrandColor.text)
                .lineLimit(2)

            if !conversation.preview.isEmpty {
                Text(conversation.preview)
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.textSecondary)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, BrandSpacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var timestamp: some View {
        Text(ChatHistoryView.timestamp(for: conversation.updatedAt, relativeTo: Date()))
            .font(BrandFont.caption)
            .foregroundStyle(BrandColor.textSecondary)
            .accessibilityLabel("Last updated \(conversation.updatedAt.formatted())")
    }

    /// The mode on a tinted shape behind it, never clipped to it: a name on
    /// two lines keeps every letter.
    private var modeChip: some View {
        Text(modeLabel)
            .font(BrandFont.caption)
            .fontWeight(.semibold)
            .foregroundStyle(BrandColor.accentText)
            .padding(.vertical, 2)
            .padding(.horizontal, BrandSpacing.sm)
            .background(BrandColor.accentWash(0.12), in: RoundedRectangle(cornerRadius: BrandRadius.sm))
    }

    private var accessibleSummary: String {
        // VoiceOver-friendly: mode, title, message count, recency.
        "\(modeLabel) chat. \(NotationText.spoken(conversation.title)). \(conversation.messageCount) messages. Updated \(conversation.updatedAt.formatted())"
    }
}

/// On white a line divides the rows, which are the page's own colour. At
/// night there is none, as before.
private struct ChatHistoryRowLine: ViewModifier {
    let isFirst: Bool
    @Environment(\.brandLook) private var look

    func body(content: Content) -> some View {
        if look == .white {
            content
                .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20))
                .listRowSeparator(isFirst ? .hidden : .visible, edges: .top)
                .listRowSeparator(.visible, edges: .bottom)
                .listRowSeparatorTint(BrandColor.border)
        } else {
            content.listRowSeparator(.hidden)
        }
    }
}

// MARK: - Previews

#if DEBUG
/// Made-up chats, for the previews and for the app's picture tests, which
/// don't link PersistenceKit.
enum ChatHistorySamples {
    static func chat(_ mode: String, _ title: String, preview: String = "", minutesAgo: Double = 1) -> ConversationSummary {
        let date = Date().addingTimeInterval(-minutesAgo * 60)
        return ConversationSummary(id: UUID(), mode: mode, title: title, preview: preview, messageCount: 6,
                                   createdAt: date, updatedAt: date, tutoring: TutoringStyle.answerFirst.rawValue)
    }

    static func row(_ mode: String, label: String) -> some View {
        ChatHistoryRow(conversation: chat(mode, "How does an LLM actually work?"), modeLabel: label)
    }

    /// One chat of each host, and one of a mode this build doesn't know.
    @MainActor static func page(isEmpty: Bool = false) -> some View {
        let chats = isEmpty ? [] : [
            chat(ChatMode.socratic.rawValue, "How does an LLM actually work?",
                 preview: "It depends what you mean by 'work' — the simplest answer is next-token prediction…", minutesAgo: 0),
            chat(ChatMode.debate.rawValue, "Argue against the claim that AI will replace teachers",
                 preview: "Even granting that AI tutors can scale, classroom teachers do work that's not just instruction…",
                 minutesAgo: 60),
            chat(ChatMode.discussion.rawValue, "Is it fair to use AI in art class?", preview: "Fair to whom?", minutesAgo: 300),
            chat("oracle", "A chat from a later version", minutesAgo: 3000),
        ]
        return NavigationStack {
            ChatHistoryView(load: { chats }, onSelect: { _ in }, onDelete: { _ in }, coach: true)
        }
    }
}

#Preview("Populated") { ChatHistorySamples.page() }
#Preview("Empty") { ChatHistorySamples.page(isEmpty: true) }
#endif
