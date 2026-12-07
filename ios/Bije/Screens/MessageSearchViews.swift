import BijeKit
import SwiftUI

// Message search (#31, spec docs/superpowers/specs/2026-11-05-message-search-design.md): the pieces the conversation
// list (its « Messages » section) and a conversation (its search mode) share.

/// The line of a result: « Léa : 📎 » and the excerpt, the words found in bold; without text to show, the conversation
/// list's preview (« 📷 Photo »).
enum MessageSearchLine {
    static func text(_ message: MessageDTO, query: String, author: String?, font: Font) -> AttributedString {
        let line = MessageSearch.line(of: message, query: query, author: author) { Queries.previewText(of: message) }
        let excerpt = line.excerpt
        var result = AttributedString(line.prefix)
        var cursor = excerpt.text.startIndex
        for range in excerpt.highlights {
            result += AttributedString(String(excerpt.text[cursor..<range.lowerBound]))
            var found = AttributedString(String(excerpt.text[range]))
            found.font = font.bold()
            result += found
            cursor = range.upperBound
        }
        result += AttributedString(String(excerpt.text[cursor...]))
        return result
    }
}

/// A result of the conversation list's « Messages »: the conversation's photo, its title and the message's date; under
/// them, « Nom : extrait » in a group, the excerpt alone in a direct conversation (« Toi : » before mine).
struct MessageSearchRow: View {
    let message: MessageDTO
    let query: String
    /// nil when the store does not know the conversation yet.
    let conversation: ConversationListItem?
    /// `MessageSearch.lineAuthor`.
    let author: String?

    var body: some View {
        HStack(spacing: Theme.Spacing.m) {
            AvatarView(kind: conversation?.isGroup == false ? .person(name: conversation?.title ?? "") : .group,
                       mediaId: conversation?.avatarMediaId, emoji: conversation?.avatarEmoji, size: Theme.Size.listAvatar)
            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                HStack(spacing: Theme.Spacing.xs) {
                    Text(conversation?.title ?? "Conversation")
                        .font(Theme.Typography.listTitle)
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                    Spacer(minLength: Theme.Spacing.s)
                    Text(DateLabels.listTimestamp(message.createdAt))
                        .font(Theme.Typography.listTime)
                        .foregroundStyle(Theme.Palette.secondaryText)
                }
                Text(MessageSearchLine.text(message, query: query, author: author, font: Theme.Typography.listPreview))
                    .font(Theme.Typography.listPreview)
                    .foregroundStyle(Theme.Palette.secondaryText)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// A result in a conversation: its author (« Toi » for mine, the name the conversation shows) and its date, then the
/// excerpt.
struct ConversationSearchResultRow: View {
    let message: MessageDTO
    let query: String
    let author: String

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
            HStack(spacing: Theme.Spacing.xs) {
                Text(author)
                    .font(Theme.Typography.listTitle)
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                Spacer(minLength: Theme.Spacing.s)
                Text(DateLabels.listTimestamp(message.createdAt))
                    .font(Theme.Typography.listTime)
                    .foregroundStyle(Theme.Palette.secondaryText)
            }
            Text(MessageSearchLine.text(message, query: query, author: nil, font: Theme.Typography.listPreview))
                .font(Theme.Typography.listPreview)
                .foregroundStyle(Theme.Palette.secondaryText)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Under the results (or in their place): « Recherche dans les messages… », nothing found, the next page loading, or
/// why a page did not come, with « Réessayer ».
struct MessageSearchStatus: View {
    let search: MessageSearchModel
    /// « Aucun message » in the list, « Aucun message trouvé » in a conversation.
    let emptyText: String
    /// A conversation says its server has no search; the list hides its section instead.
    var showsUnavailable = false
    /// Results came but none is shown (the list leaves out those of conversations this device does not hold): the
    /// next page is on its way, or « Aucun message » once none is left.
    var nothingShown = false

    var body: some View {
        switch search.phase {
        case .idle:
            EmptyView()
        case .searching:
            HStack(spacing: Theme.Spacing.s) {
                ProgressView().controlSize(.small)
                line(MessageSearch.searching)
            }
        case .empty:
            line(emptyText)
                .accessibilityIdentifier("search.messages.empty")
        case .failed(.unavailable):
            if showsUnavailable { line(MessageSearch.unavailable) }
        case .failed(let failure):
            retryable(failure.text)
        case .results:
            if let failure = search.results.failure {
                retryable(failure.text)
            } else if search.results.isLoading || (nothingShown && search.results.hasMore) {
                ProgressView().frame(maxWidth: .infinity)
            } else if nothingShown {
                line(emptyText)
                    .accessibilityIdentifier("search.messages.empty")
            }
        }
    }

    private func line(_ text: String) -> some View {
        Text(text)
            .font(Theme.Typography.listPreview)
            .foregroundStyle(Theme.Palette.secondaryText)
    }

    private func retryable(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            line(text)
            Button(MessageSearch.retry) { search.retry() }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("search.messages.retry")
        }
    }
}

/// A conversation's search mode, in place of its header: the field (it has the focus) and « Fermer » (Escape on the
/// Mac). A plain field, not a system search field: the Mac's ⌘F and Escape handling are for the list's.
struct ConversationSearchField: View {
    @Binding var text: String
    var focused: FocusState<Bool>.Binding
    /// Escape closes, unless the Mac's details panel takes it.
    let closesOnEscape: Bool
    let onSubmit: () -> Void
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: Theme.Spacing.s) {
            HStack(spacing: Theme.Spacing.xs) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(Theme.Palette.secondaryText)
                    .accessibilityHidden(true)
                TextField(MessageSearch.fieldPrompt, text: $text)
                    .textFieldStyle(.plain)
                    .focused(focused)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onSubmit(onSubmit)
                    .accessibilityIdentifier("conversation.search.field")
                if !text.isEmpty {
                    Button { text = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.Palette.secondaryText)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Effacer")
                }
            }
            .padding(.horizontal, Theme.Spacing.m)
            .padding(.vertical, Theme.Spacing.s)
            .background(Theme.Palette.bubbleIncoming, in: RoundedRectangle(cornerRadius: Theme.Radius.field,
                                                                             style: .continuous))
            Button(MessageSearch.close, action: onClose)
                .keyboardShortcut(closesOnEscape ? KeyboardShortcut.cancelAction : nil)
                .accessibilityIdentifier("conversation.search.close")
        }
        .padding(.horizontal, Theme.Spacing.m)
        .padding(.vertical, Theme.Spacing.s)
        .composerBarBackground()
    }
}

/// The results of a conversation's search, over its messages; the next page as the list reaches its end. A result
/// from the discussion of a Bijou born here (spec 2026-11-20-conversation-bijoux-design.md) reads « 💎 <discussion> ·
/// <author> »; one from a discussion the app does not know is left out.
struct ConversationSearchResults: View {
    let search: MessageSearchModel
    /// « Demander à l'IA » first (spec 2026-11-06-ask-ai-search-design.md); nil: not offered.
    let ask: AskAIModel?
    /// The author line of a result; nil leaves the result out.
    let authorName: (MessageDTO) -> String?
    let onSelect: (Int) -> Void
    /// A source of the AI's answer touched.
    let onSource: (MessageDTO) -> Void

    var body: some View {
        let shown = ShownResult.of(search.results.messages, authorName: authorName)
        List {
            if let ask, ask.isShown {
                AskAICard(ask: ask, onSource: onSource, keepsSource: { _ in true }) { message in
                    ConversationSearchResultRow(message: message, query: "",
                                                author: authorName(message) ?? MessageSearch.someone)
                }
            }
            ForEach(shown) { result in
                Button { onSelect(result.index) } label: {
                    ConversationSearchResultRow(message: result.message, query: search.query, author: result.author)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("conversation.search.result.\(result.message.id)")
                .onAppear {
                    if result.message.id == shown.last?.message.id { search.loadMore() }
                }
            }
            MessageSearchStatus(search: search, emptyText: MessageSearch.noMessageInConversation, showsUnavailable: true,
                                nothingShown: shown.isEmpty)
                .listRowSeparator(.hidden)
                // No row shown (every result so far from a discussion the app does not know): no last row to reach,
                // so the next page at once, as in the list's search.
                .task(id: "\(search.query)|\(search.results.messages.count)") {
                    if shown.isEmpty { search.loadMore() }
                }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Theme.Palette.screen)
    }
}

/// A result a conversation's search shows: where it is in the results (what ↑ ↓ and a tap select) and its author
/// line.
private struct ShownResult: Identifiable {
    let index: Int
    let message: MessageDTO
    let author: String

    var id: String { message.id }

    /// The results in their order, without those `authorName` leaves out (nil).
    static func of(_ messages: [MessageDTO], authorName: (MessageDTO) -> String?) -> [ShownResult] {
        var shown: [ShownResult] = []
        for (index, message) in messages.enumerated() {
            if let author = authorName(message) { shown.append(ShownResult(index: index, message: message, author: author)) }
        }
        return shown
    }
}

/// « Demander à l'IA » (spec 2026-11-06-ask-ai-search-design.md), the first row of a search's results: « ✨ Demander à
/// l'IA » with the question in quotes; once touched, the card in its place: the wait, then the answer, its sources (rows
/// like the results of that place, nothing in bold), the searches made and the warning; or why it did not come.
struct AskAICard<SourceRow: View>: View {
    let ask: AskAIModel
    let onSource: (MessageDTO) -> Void
    /// The sources shown: the conversation list leaves out a conversation the device does not hold.
    let keepsSource: (MessageDTO) -> Bool
    let sourceRow: (MessageDTO) -> SourceRow

    var body: some View {
        card
            // The answer (or what went wrong) comes after a wait: VoiceOver reads it without moving the focus.
            .onChange(of: ask.card) { _, card in
                switch card {
                case .answer(let answer): AccessibilityNotification.Announcement(answer.answer).post()
                case .failed(let failure): AccessibilityNotification.Announcement(failure.text).post()
                case .row, .loading: break
                }
            }
    }

    @ViewBuilder private var card: some View {
        switch ask.card {
        case .row:
            Button { ask.ask() } label: { row }
                .buttonStyle(.plain)
                .accessibilityIdentifier("search.ask")
        case .loading:
            HStack(spacing: Theme.Spacing.s) {
                ProgressView().controlSize(.small)
                Text(AskAI.thinking)
                    .font(Theme.Typography.listPreview)
                    .foregroundStyle(Theme.Palette.secondaryText)
            }
            .padding(.vertical, Theme.Spacing.xs)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("search.ask.loading")
        case .answer(let answer):
            answerCard(answer)
        case .failed(let failure):
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Label(failure.text, systemImage: AskAI.systemImage)
                    .font(Theme.Typography.listPreview)
                    .foregroundStyle(Theme.Palette.secondaryText)
                if failure.canRetry {
                    Button(AskAI.retry) { ask.ask() }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("search.ask.retry")
                }
            }
            .padding(.vertical, Theme.Spacing.xs)
        }
    }

    private var row: some View {
        HStack(spacing: Theme.Spacing.m) {
            Image(systemName: AskAI.systemImage)
                .font(.title3)
                .foregroundStyle(Theme.Palette.accent)
                .frame(width: Theme.Size.listAvatar)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                Text(AskAI.rowTitle)
                    .font(Theme.Typography.listTitle)
                    .foregroundStyle(Color.primary)
                Text(AskAI.quoted(ask.question ?? ""))
                    .font(Theme.Typography.listPreview)
                    .foregroundStyle(Theme.Palette.secondaryText)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func answerCard(_ answer: AskAnswerDTO) -> some View {
        let sources = answer.sources.filter(keepsSource)
        return VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.s) {
                Image(systemName: AskAI.systemImage)
                    .foregroundStyle(Theme.Palette.accent)
                    .accessibilityHidden(true)
                Text(answer.answer)
                    .font(Theme.Typography.messageBody)
                    .foregroundStyle(Color.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("search.ask.answer")
            }
            if !sources.isEmpty {
                Text(AskAI.sourcesTitle)
                    .font(Theme.Typography.listPreview.weight(.semibold))
                    .foregroundStyle(Theme.Palette.secondaryText)
                ForEach(sources, id: \.id) { message in
                    Button { onSource(message) } label: { sourceRow(message) }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("search.ask.source.\(message.id)")
                }
            }
            VStack(alignment: .leading, spacing: Theme.Spacing.xxs) {
                if let searched = AskAI.searchedLine(answer.queries) {
                    Text(searched)
                }
                Text(AskAI.disclaimer)
            }
            .font(Theme.Typography.listTime)
            .foregroundStyle(Theme.Palette.secondaryText)
        }
        .padding(.vertical, Theme.Spacing.xs)
    }
}

/// In place of the composer once a result is shown: « 3 sur 12 », ↑ the next result (older), ↓ the previous one,
/// « Résultats » back to the list.
struct MessageSearchNavigationBar: View {
    let position: String
    let canGoOlder: Bool
    let canGoNewer: Bool
    let onOlder: () -> Void
    let onNewer: () -> Void
    let onResults: () -> Void

    var body: some View {
        HStack(spacing: Theme.Spacing.s) {
            Text(position)
                .font(Theme.Typography.listPreview.monospacedDigit())
                .foregroundStyle(Theme.Palette.secondaryText)
                .accessibilityIdentifier("conversation.search.position")
            Spacer(minLength: Theme.Spacing.s)
            arrow("chevron.up", label: MessageSearch.older, enabled: canGoOlder, action: onOlder)
                .accessibilityIdentifier("conversation.search.older")
            arrow("chevron.down", label: MessageSearch.newer, enabled: canGoNewer, action: onNewer)
                .accessibilityIdentifier("conversation.search.newer")
            Button(MessageSearch.resultsButton, action: onResults)
                .buttonStyle(.borderless)
                .accessibilityIdentifier("conversation.search.results")
        }
        .padding(.horizontal, Theme.Spacing.l)
        .padding(.vertical, Theme.Spacing.xs)
    }

    private func arrow(_ systemImage: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.body.weight(.semibold))
                .frame(minWidth: Theme.Size.minTapTarget, minHeight: Theme.Size.minTapTarget)
        }
        .buttonStyle(.borderless)
        .disabled(!enabled)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// Over the messages while the history is loaded up to a message (#31).
struct LoadingMessageBanner: View {
    var body: some View {
        HStack(spacing: Theme.Spacing.s) {
            ProgressView().controlSize(.small)
            Text(MessageSearch.loadingMessage)
        }
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, Theme.Spacing.l)
        .padding(.vertical, Theme.Spacing.s)
        .background(.regularMaterial, in: Capsule())
        .padding(.top, Theme.Spacing.s)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("conversation.loadingMessage")
    }
}
