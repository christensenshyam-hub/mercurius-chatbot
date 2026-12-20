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

    /// The last `load()`; nil until the first one.
    @State private var loaded: [ConversationSummary]?

    /// Filter pill state. `nil` = "All".
    @State private var filter: ChatMode? = nil

    /// Free-text search over each conversation's title + preview snippet.
    @State private var searchText: String = ""

    /// Pending-delete target shown in a destructive confirmation sheet.
    /// Optional so absence drives presentation via `.confirmationDialog`.
    @State private var pendingDelete: ConversationSummary? = nil

    /// What an ordinary (`socratic`) thread is called. Spec R2 with
    /// coaching on: "Ask" (it may answer first or guide first); otherwise
    /// "Socratic", as before.
    private let ordinaryChatLabel: String

    public init(
        load: @escaping @MainActor () -> [ConversationSummary],
        onSelect: @escaping @MainActor (UUID) -> Void,
        onDelete: @escaping @MainActor (UUID) -> Void,
        ordinaryChatLabel: String = ChatMode.socratic.displayName
    ) {
        self.load = load
        self.onSelect = onSelect
        self.onDelete = onDelete
        self.ordinaryChatLabel = ordinaryChatLabel
    }

    /// A mode's name in History.
    static func label(for mode: ChatMode, ordinaryChatLabel: String) -> String {
        mode == .socratic ? ordinaryChatLabel : mode.displayName
    }

    private func label(_ mode: ChatMode) -> String {
        Self.label(for: mode, ordinaryChatLabel: ordinaryChatLabel)
    }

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
        .confirmationDialog(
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

    // MARK: - Filter menu

    /// Compact mode filter at the navigation title's slot. Populated
    /// only with modes that currently have at least one saved
    /// conversation so the filter doesn't surface useless rows.
    private var filterMenu: some View {
        let availableModes = Set((loaded ?? []).compactMap { ChatMode(rawValue: $0.mode) })

        return Menu {
            Button("All modes", action: { filter = nil })
            if !availableModes.isEmpty {
                Divider()
                ForEach(ChatMode.allCases.filter(availableModes.contains)) { mode in
                    Button(label(mode), action: { filter = mode })
                }
            }
        } label: {
            HStack(spacing: BrandSpacing.xs) {
                Text(filter.map(label) ?? "All modes")
                    .font(BrandFont.subheading)
                    .foregroundStyle(BrandColor.text)
                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(BrandColor.textSecondary)
            }
        }
        .accessibilityLabel("Filter by mode")
        .accessibilityValue(filter.map(label) ?? "All modes")
    }

    private var filteredConversations: [ConversationSummary] {
        var result = loaded ?? []
        if let filter {
            result = result.filter { $0.mode == filter.rawValue }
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
                    ChatHistoryRow(conversation: convo, ordinaryChatLabel: ordinaryChatLabel)
                }
                .buttonStyle(.plain)
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button(role: .destructive) {
                        pendingDelete = convo
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                }
                .listRowBackground(BrandColor.background)
                .listRowSeparator(.hidden)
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
                .font(BrandFont.subheading)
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
        return filter == nil ? "No previous chats yet" : "No \(filter!.displayName) chats yet"
    }

    private var emptySubtitle: String {
        if isSearching { return "Try a different word or clear the search." }
        return "Start a conversation and it'll show up here."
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
        return conversation.title.localizedStandardContains(q)
            || conversation.preview.localizedStandardContains(q)
    }
}

// MARK: - Row

private struct ChatHistoryRow: View {
    let conversation: ConversationSummary
    let ordinaryChatLabel: String

    private static let timestampFormatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .abbreviated
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: BrandSpacing.xs) {
            HStack(spacing: BrandSpacing.sm) {
                modeChip
                Spacer()
                Text(Self.timestampFormatter.localizedString(for: conversation.updatedAt, relativeTo: Date()))
                    .font(BrandFont.caption)
                    .foregroundStyle(BrandColor.textSecondary)
                    .accessibilityLabel("Last updated \(conversation.updatedAt.formatted())")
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
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibleSummary)
    }

    private var modeChip: some View {
        Text(displayMode)
            .font(BrandFont.caption)
            .fontWeight(.semibold)
            .foregroundStyle(BrandColor.accentText)
            .padding(.vertical, 2)
            .padding(.horizontal, BrandSpacing.sm)
            .background(BrandColor.accent.opacity(0.12))
            .clipShape(Capsule())
    }

    private var displayMode: String {
        ChatMode(rawValue: conversation.mode).map {
            ChatHistoryView.label(for: $0, ordinaryChatLabel: ordinaryChatLabel)
        } ?? conversation.mode.capitalized
    }

    private var accessibleSummary: String {
        // VoiceOver-friendly: mode, title, message count, recency.
        "\(displayMode) Mode chat. \(conversation.title). \(conversation.messageCount) messages. Updated \(conversation.updatedAt.formatted())"
    }
}

// MARK: - Previews

#Preview("Populated") {
    let now = Date()
    let samples: [ConversationSummary] = [
        ConversationSummary(
            id: UUID(), mode: ChatMode.socratic.rawValue,
            title: "How does an LLM actually work?",
            preview: "It depends what you mean by 'work' — the simplest answer is next-token prediction…",
            messageCount: 6,
            createdAt: now.addingTimeInterval(-3600),
            updatedAt: now.addingTimeInterval(-60)
        ),
        ConversationSummary(
            id: UUID(), mode: ChatMode.debate.rawValue,
            title: "Argue against the claim that AI will replace teachers",
            preview: "Even granting that AI tutors can scale, classroom teachers do work that's not just instruction…",
            messageCount: 4,
            createdAt: now.addingTimeInterval(-7200),
            updatedAt: now.addingTimeInterval(-3600)
        ),
    ]
    return NavigationStack {
        ChatHistoryView(
            load: { samples },
            onSelect: { _ in },
            onDelete: { _ in }
        )
    }
}

#Preview("Empty") {
    NavigationStack {
        ChatHistoryView(
            load: { [] },
            onSelect: { _ in },
            onDelete: { _ in }
        )
    }
}
