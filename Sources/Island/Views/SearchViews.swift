import SwiftUI

/// The search field, inside the island just below the camera.
struct SearchBarSlot: View {
    let model: IslandModel
    @FocusState private var focused: Bool
    @Environment(\.islandSnapshot) private var snapshot

    var body: some View {
        @Bindable var search = model.search
        let list = search.query.isEmpty ? search.suggestions : search.results
        let top = list.indices.contains(search.selection) ? list[search.selection] : nil
        HStack(spacing: Space.m) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Palette.textSecondary)
            if let scope = search.scope {
                // The category you're searching in; click it (or press its ⌘ key again) to leave it.
                Button { search.scope = nil } label: {
                    HStack(spacing: Space.xs) {
                        Image(systemName: scope.symbol).font(.system(size: 12, weight: .semibold))
                        Text(scope.title).font(Typo.label)
                        Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Palette.textSecondary)
                    }
                    .foregroundStyle(Palette.textPrimary)
                    .padding(.horizontal, Space.m)
                    .frame(height: 26)
                    .background(Capsule().fill(Palette.fillRaised))
                }
                .buttonStyle(PressStyle())
                .help("Search everything (\(scope.shortcut))")
                .transition(Materialize(blur: 4, scale: 0.9))
            }
            if snapshot {
                Text(search.query.isEmpty ? Self.placeholder(model) : search.query)
                    .font(Typo.title)
                    .foregroundStyle(search.query.isEmpty ? Palette.textTertiary : Palette.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                TextField(Self.placeholder(model), text: $search.query)
                    .textFieldStyle(.plain)
                    .font(Typo.title)
                    .foregroundStyle(Palette.textPrimary)
                    .focused($focused)
                    .onSubmit { if !model.assistant.isActive { search.activateSelected() } }
                    .onKeyPress(.tab) {
                        if model.assistant.state != .thinking, model.assistant.state != .answering { search.askCurrent() }
                        return .handled
                    }
                    .onKeyPress(.upArrow) { model.assistant.isActive ? .ignored : { search.move(-1); return .handled }() }
                    .onKeyPress(.downArrow) { model.assistant.isActive ? .ignored : { search.move(1); return .handled }() }
                    // Escape steps back from an answer to the results, then closes.
                    // Escape steps back: from an answer to the results, from a category to everything, then closes.
                    .onKeyPress(.escape) {
                        if model.assistant.isActive {
                            model.assistant.dismissAnswer()
                        } else if search.scope != nil {
                            search.scope = nil
                        } else {
                            model.collapse()
                        }
                        return .handled
                    }
                    // ⌘1 to ⌘4 narrow search to Applications, Files, Actions or Clipboard.
                    .onKeyPress(characters: CharacterSet(charactersIn: "1234"), phases: .down) { press in
                        guard press.modifiers.contains(.command), !model.assistant.isActive,
                              let digit = press.characters.first.flatMap({ Int(String($0)) }),
                              SearchService.Scope.allCases.indices.contains(digit - 1) else { return .ignored }
                        search.toggleScope(SearchService.Scope.allCases[digit - 1])
                        return .handled
                    }
                    .onKeyPress(.return, phases: .down) { press in
                        guard press.modifiers.contains(.command), !model.assistant.isActive, let top else { return .ignored }
                        search.reveal(top)
                        return .handled
                    }
            }
            if search.query.isEmpty, !model.assistant.isActive, model.assistant.isAvailable, model.prefs.voiceHotKey {
                // Ask out loud instead of typing, as in Apple's search field.
                Button { model.toggleVoice() } label: {
                    Image(systemName: "mic")
                        .font(.system(size: 17, weight: .regular))
                        .foregroundStyle(Palette.textSecondary)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .help("Talk to Apple Intelligence (⌥ ⇧ Space)")
                .transition(Materialize(blur: 4, scale: 0.8))
            } else if let top, !search.query.isEmpty, !model.assistant.isActive {
                ResultIcon(icon: top.icon, size: 26)
                    .id(top.id)
                    .transition(Materialize(blur: 6, scale: 0.8))
            }
        }
        .animation(Motion.resolved(Motion.content), value: top?.id)
        .animation(Motion.resolved(Motion.content), value: search.scope)
        .animation(Motion.resolved(Motion.content), value: search.query.isEmpty)
        .onChange(of: search.query) { if model.assistant.isActive { model.assistant.dismissAnswer() } }
        .frame(maxHeight: .infinity)
        .onAppear { focused = true }
    }
}

extension SearchBarSlot {
    /// What the empty field says: "Search or Ask" when Apple Intelligence can answer, as Apple's does.
    static func placeholder(_ model: IslandModel) -> String {
        model.prefs.assistant && model.assistant.isAvailable ? "Search or Ask" : "Search"
    }
}

/// Results float below the island on Liquid Glass, like the Mac Dynamic Island's Spotlight.
/// The panel is a popover over arbitrary content, so it is glass; its rows are solid.
struct SearchResultsSlot: View {
    let model: IslandModel
    @Namespace private var selectionSpace
    @Environment(\.islandSnapshot) private var snapshot

    var body: some View {
        let search = model.search
        let list = search.query.isEmpty ? search.suggestions : search.results
        let height = search.panelHeight
        let radius = Radius.xl
        Group {
            if model.assistant.isActive {
                AnswerPanel(assistant: model.assistant)
                    .frame(height: model.searchPanelHeight)
                    .islandGlass(.regular, fallback: Color(white: 0.22).opacity(0.92),
                                 in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                    .spectralRim(RoundedRectangle(cornerRadius: radius, style: .continuous),
                                 opacity: model.assistant.state == .done ? 0.35 : 0.75)
                    .transition(Motion.crossfade)
            } else if list.isEmpty {
                Color.clear.frame(height: 0)
            } else {
                let rows = VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { index, result in
                        VStack(alignment: .leading, spacing: 0) {
                            if result.section != .categories, index == 0 || list[index - 1].section != result.section {
                                Text(search.query.isEmpty && result.section == .actions ? "SUGGESTIONS" : result.section.rawValue.uppercased())
                                    .font(Typo.font(10, .tap))
                                    .tracking(0.8)
                                    .foregroundStyle(Palette.textSecondary)
                                    .padding(.horizontal, Space.s)
                                    .padding(.top, index == 0 ? 0 : Space.s)
                                    .frame(height: 24, alignment: .bottom)
                            }
                            ResultRow(result: result, selected: index == search.selection,
                                      radius: Radius.inner(radius, padding: Space.s), selectionSpace: selectionSpace) {
                                search.selection = index
                            } activate: {
                                search.activate(result)
                            }
                        }
                        .id(result.id)
                        // New results rise out of a blur; stale ones dissolve.
                        .transition(Motion.listInsert)
                    }
                }
                .padding(Space.s)
                .animation(Motion.resolved(Motion.list), value: list.map(\.id))
                // The highlight glides between rows (keyboard and pointer).
                .animation(Motion.resolved(Motion.hover), value: search.selection)
                Group {
                    if snapshot {
                        rows
                    } else {
                        ScrollViewReader { proxy in
                            ScrollView { rows }
                                .scrollIndicators(.never)
                                .onChange(of: search.selection) { _, index in
                                    guard list.indices.contains(index) else { return }
                                    withAnimation(Motion.resolved(Motion.hover)) { proxy.scrollTo(list[index].id) }
                                }
                                .onChange(of: search.query) { if let first = list.first { proxy.scrollTo(first.id, anchor: .top) } }
                        }
                    }
                }
                .frame(height: height)
                .islandGlass(.regular, fallback: Color(white: 0.22).opacity(0.92), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                .transition(Motion.crossfade)
            }
        }
        // The answer panel grows as the answer streams; results <-> answer cross-dissolve.
        .animation(Motion.resolved(Motion.resize), value: model.searchPanelHeight)
        .animation(Motion.resolved(Motion.content), value: model.assistant.isActive)
    }
}

/// Apple Intelligence's answer, streaming in, with ways to copy it or ask something else.
private struct AnswerPanel: View {
    let assistant: AssistantService
    @Environment(\.islandSnapshot) private var snapshot

    var body: some View {
        VStack(alignment: .leading, spacing: Space.s) {
            HStack(spacing: Space.s) {
                IntelligenceGlyph(size: 16, active: assistant.state == .thinking || assistant.state == .answering)
                Text("Apple Intelligence · on this Mac")
                    .font(Typo.caption)
                    .foregroundStyle(Palette.textSecondary)
                Spacer(minLength: 0)
            }
            Text(assistant.question)
                .font(Typo.label)
                .foregroundStyle(Palette.textPrimary)
                .lineLimit(2)
            let body = Group {
                switch assistant.state {
                case .failed(let reason):
                    Text(reason).foregroundStyle(Palette.dangerText)
                case .thinking where assistant.answer.isEmpty:
                    Text("Thinking…").foregroundStyle(Palette.textSecondary)
                default:
                    Text(assistant.answer).foregroundStyle(Palette.textPrimary)
                }
            }
            .font(Typo.body)
            .lineSpacing(3)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            if snapshot { body.frame(maxHeight: .infinity, alignment: .top) } else { ScrollView { body }.scrollIndicators(.never) }
            GlassEffectContainer(spacing: Space.s) {
            HStack(spacing: Space.s) {
                GlassPill {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(assistant.answer, forType: .string)
                } label: { Label("Copy", systemImage: "doc.on.doc") }
                .disabled(assistant.answer.isEmpty)
                GlassPill { assistant.dismissAnswer() } label: { Label("Back to results", systemImage: "chevron.left") }
                Spacer(minLength: 0)
            }
            }
        }
        .padding(Space.l)
    }
}

private struct ResultRow: View {
    let result: SearchService.Result
    let selected: Bool
    let radius: CGFloat
    let selectionSpace: Namespace.ID
    let hover: () -> Void
    let activate: () -> Void

    var body: some View {
        HStack(spacing: Space.m) {
            ResultIcon(icon: result.icon, size: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(result.title)
                    .font(Typo.label)
                    .foregroundStyle(Palette.textPrimary)
                if !result.subtitle.isEmpty {
                    Text(result.subtitle)
                        .font(Typo.caption)
                        .foregroundStyle(Palette.textSecondary)
                }
            }
            .lineLimit(1)
            Spacer(minLength: Space.s)
            if let hint = result.hint {
                Text(hint)
                    .font(Typo.font(15, .read))
                    .foregroundStyle(Palette.textTertiary)
            } else if selected {
                Image(systemName: "return")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Palette.textSecondary)
                    .transition(Materialize(blur: 2, scale: 0.8))
            }
        }
        .padding(.horizontal, Space.s)
        .frame(height: 44)
        .background {
            if selected {
                // One highlight that glides from row to row instead of jumping.
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Palette.fillRaised)
                    .matchedGeometryEffect(id: "search.selection", in: selectionSpace)
            }
        }
        .contentShape(Rectangle())
        .onHover { if $0 { hover() } }
        .onTapGesture { activate() }
    }
}

struct ResultIcon: View {
    let icon: SearchService.Result.Icon
    let size: CGFloat

    var body: some View {
        switch icon {
        case .file(let url):
            Image(nsImage: FileIcons.icon(for: url))
                .resizable()
                .frame(width: size, height: size)
        case .glyph(let name):
            Image(systemName: name)
                .font(.system(size: size * 0.68, weight: .regular))
                .foregroundStyle(Palette.textPrimary)
                .frame(width: size, height: size)
        case .symbol("apple.intelligence", _):
            IntelligenceGlyph(size: size * 0.62)
                .frame(width: size, height: size)
        case .symbol(let name, let tint):
            SymbolTile(symbol: name, tint: tint.color, size: size)
        }
    }
}

@MainActor
enum FileIcons {
    private static var cache: [URL: NSImage] = [:]

    static func icon(for url: URL) -> NSImage {
        if let cached = cache[url] { return cached }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        if cache.count > 300 { cache.removeAll() }
        cache[url] = icon
        return icon
    }
}
