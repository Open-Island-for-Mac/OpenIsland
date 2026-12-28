import SwiftUI

/// Past questions and Apple Intelligence's answers, newest first, grouped by day.
struct ChatsView: View {
    let model: IslandModel
    let router: WindowRouter
    @State private var query = ""
    @State private var selection: Set<ChatHistory.Chat.ID> = []
    @State private var confirmClear = false

    private var history: ChatHistory { model.history }

    var body: some View {
        let chats = query.isEmpty ? history.chats : history.chats.filter {
            $0.question.localizedCaseInsensitiveContains(query) || $0.answer.localizedCaseInsensitiveContains(query)
        }
        Group {
            if history.chats.isEmpty, !model.prefs.saveChats {
                ContentUnavailableView {
                    Label("Chats aren't being saved", systemImage: "bubble.left.and.text.bubble.right")
                } description: {
                    Text("Turn on Save chats to keep your questions and answers here.")
                } actions: {
                    Button("Turn On") { model.prefs.saveChats = true }
                }
            } else if history.chats.isEmpty {
                ContentUnavailableView {
                    Label("No Chats", systemImage: "bubble.left.and.text.bubble.right")
                } description: {
                    Text("Ask with ⌥ Space and press Tab, or talk with ⌥ ⇧ Space. Your questions and answers stay on this Mac.")
                }
            } else if chats.isEmpty {
                ContentUnavailableView.search(text: query)
            } else {
                ScrollViewReader { proxy in
                    List(selection: $selection) {
                        ForEach(days(of: chats), id: \.day) { group in
                            Section(dayTitle(group.day)) {
                                ForEach(group.chats) { chat in
                                    ChatRow(chat: chat, askAgain: { model.ask(chat.question) }) {
                                        withAnimation(Motion.list) { history.delete(chat) }
                                    }
                                    .id(chat.id)
                                    .tag(chat.id)
                                }
                            }
                        }
                    }
                    .onDeleteCommand {
                        for chat in history.chats where selection.contains(chat.id) { history.delete(chat) }
                        selection = []
                    }
                    .onAppear { reveal(proxy) }
                    .onChange(of: router.revealChat) { reveal(proxy) }
                }
            }
        }
        .searchable(text: $query, placement: .toolbar, prompt: "Search chats")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Clear All…", systemImage: "trash") { confirmClear = true }
                    .disabled(history.chats.isEmpty)
                    .help("Delete all chats")
            }
        }
        .confirmationDialog("Delete all chats?", isPresented: $confirmClear) {
            Button("Delete All Chats", role: .destructive) { withAnimation(Motion.list) { history.clear() } }
        } message: {
            Text("This removes \(history.chats.count) chats from this Mac. You can't undo this.")
        }
    }

    /// Opened from Home: scroll to that chat and select it.
    private func reveal(_ proxy: ScrollViewProxy) {
        guard let id = router.revealChat else { return }
        proxy.scrollTo(id, anchor: .center)
        selection = [id]
        router.revealChat = nil
    }

    private func dayTitle(_ day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide).month(.wide).day())
    }

    private func days(of chats: [ChatHistory.Chat]) -> [(day: Date, chats: [ChatHistory.Chat])] {
        let calendar = Calendar.current
        var order: [Date] = []
        var byDay: [Date: [ChatHistory.Chat]] = [:]
        for chat in chats {
            let day = calendar.startOfDay(for: chat.date)
            if byDay[day] == nil { order.append(day) }
            byDay[day, default: []].append(chat)
        }
        return order.map { ($0, byDay[$0] ?? []) }
    }
}

private struct ChatRow: View {
    let chat: ChatHistory.Chat
    let askAgain: () -> Void
    let delete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: chat.source == .voice ? "waveform" : "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .help(chat.source == .voice ? "Asked by voice" : "Asked in search")
                Text(chat.question)
                    .font(.headline)
                Spacer(minLength: 8)
                Text(chat.date.formatted(date: .omitted, time: .shortened))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(chat.answer)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
        .padding(.vertical, 4)
        .contextMenu {
            Button("Copy Answer") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(chat.answer, forType: .string)
            }
            Button("Copy Question and Answer") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString("\(chat.question)\n\n\(chat.answer)", forType: .string)
            }
            Button("Ask Again", action: askAgain)
            Divider()
            Button("Delete", role: .destructive, action: delete)
        }
    }
}
