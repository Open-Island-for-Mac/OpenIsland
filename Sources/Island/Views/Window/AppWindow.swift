import FoundationModels
import SwiftUI

/// The pages of Island's window, laid out like System Settings: flat colour tiles in unlabeled
/// groups, every page a grouped form.
enum AppPage: String, CaseIterable, Identifiable {
    case home, chats, island, trackpad, activities, alerts, search, intelligence, privacy, general
    var id: String { rawValue }

    static let groups: [[AppPage]] = [[.home, .chats], [.island, .trackpad, .activities, .alerts], [.search, .intelligence], [.privacy, .general]]

    var title: String {
        switch self {
        case .home: "Home"
        case .chats: "Chats"
        case .island: "Island"
        case .trackpad: "Trackpad Edges"
        case .activities: "Live Activities"
        case .alerts: "System Alerts"
        case .search: "Search"
        case .intelligence: "Apple Intelligence"
        case .privacy: "Privacy"
        case .general: "General"
        }
    }

    var symbol: String {
        switch self {
        case .home: "house.fill"
        case .chats: "bubble.left.and.text.bubble.right.fill"
        case .island: "capsule.fill"
        case .trackpad: "hand.draw.fill"
        case .activities: "timer"
        case .alerts: "bell.badge.fill"
        case .search: "magnifyingglass"
        case .intelligence: "apple.intelligence"
        case .privacy: "hand.raised.fill"
        case .general: "gearshape.fill"
        }
    }

    var tint: Color {
        switch self {
        case .home: .blue
        case .chats: .teal
        case .island: Color(white: 0.16)
        case .trackpad: .purple
        case .activities: .orange
        case .alerts: .red
        case .search: .gray
        case .intelligence: .indigo
        case .privacy: .blue
        case .general: .gray
        }
    }
}

/// Which page the window shows. It outlives the window, so reopening lands where you left off.
@MainActor
@Observable
final class WindowRouter {
    var page: AppPage {
        didSet { UserDefaults.standard.set(page.rawValue, forKey: "windowPage") }
    }
    /// Chats scrolls to and selects this chat when it appears.
    var revealChat: ChatHistory.Chat.ID?

    init() {
        page = UserDefaults.standard.string(forKey: "windowPage").flatMap(AppPage.init(rawValue:)) ?? .home
    }
}

struct AppWindowView: View {
    let model: IslandModel
    @Bindable var router: WindowRouter

    var body: some View {
        NavigationSplitView {
            List(selection: Binding<AppPage?>(get: { router.page }, set: { if let page = $0 { router.page = page } })) {
                ForEach(Array(AppPage.groups.enumerated()), id: \.offset) { _, group in
                    Section {
                        ForEach(group) { page in
                            Label { Text(page.title) } icon: { IconTile(symbol: page.symbol, tint: page.tint) }
                                .badge(model.attention.filter { $0.page == page && $0.badges }.count)
                                // `.tag` must be the outermost modifier: after it, `.badge` hides the
                                // tag from the List, so no row can be selected and the page never changes.
                                .tag(page)
                        }
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 200, ideal: 215, max: 250)
        } detail: {
            NavigationStack {
                page(router.page)
                    .navigationTitle(router.page.title)
            }
        }
        .navigationSplitViewStyle(.balanced)
        .toolbar(removing: .sidebarToggle)
        .frame(minWidth: 720, idealWidth: 760, minHeight: 520, idealHeight: 600)
    }

    @ViewBuilder
    private func page(_ page: AppPage) -> some View {
        switch page {
        case .home: HomeView(model: model, router: router)
        case .chats: ChatsView(model: model, router: router)
        case .island: IslandPane(model: model, prefs: model.prefs)
        case .trackpad: TrackpadPane(model: model, prefs: model.prefs)
        case .activities: ActivitiesPane(model: model, prefs: model.prefs)
        case .alerts: AlertsPane(prefs: model.prefs)
        case .search: SearchPane(model: model, prefs: model.prefs)
        case .intelligence: IntelligencePane(model: model, prefs: model.prefs)
        case .privacy: PrivacyPane(model: model, prefs: model.prefs)
        case .general: GeneralPane(model: model, prefs: model.prefs)
        }
    }
}

// MARK: - Shared rows

/// A System Settings icon: a white symbol on a flat colour tile.
struct IconTile: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 20

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.52, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.26, style: .continuous).fill(tint))
            .overlay {
                // The dark Island tile would vanish on a dark sidebar without an edge.
                if tint == Color(white: 0.16) {
                    RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
                }
            }
    }
}

/// A switch with System Settings' title and secondary subtitle.
struct SettingSwitch: View {
    let title: String
    let subtitle: String
    var symbol: String?
    var tint: Color = .gray
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            if let symbol {
                Label { Text(title); Text(subtitle) } icon: { IconTile(symbol: symbol, tint: tint) }
            } else {
                Text(title)
                Text(subtitle)
            }
        }
    }
}

/// A problem, right under the row it explains, with the fix.
struct WarningRow: View {
    let message: String
    let buttonTitle: String
    let action: () -> Void

    var body: some View {
        LabeledContent {
            Button(buttonTitle, action: action)
        } label: {
            Label {
                Text(message)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").symbolRenderingMode(.multicolor)
            }
        }
    }
}

/// Apple Intelligence's readiness, live.
struct IntelligenceStatus: View {
    var body: some View {
        switch SystemLanguageModel.default.availability {
        case .available:
            Label { Text("Ready") } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
        case .unavailable(.modelNotReady):
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Getting ready")
            }
        case .unavailable(.appleIntelligenceNotEnabled):
            HStack(spacing: 8) {
                Text("Off").foregroundStyle(.secondary)
                Button("Open Settings…") { SystemSettings.open("com.apple.Siri-Settings.extension") }
            }
        case .unavailable(.deviceNotEligible):
            Text("Not available on this Mac").foregroundStyle(.secondary)
        case .unavailable:
            Text("Not available right now").foregroundStyle(.secondary)
        }
    }
}

enum SystemSettings {
    static func open(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:" + pane) { NSWorkspace.shared.open(url) }
    }

    /// A Privacy & Security page, such as "Privacy_Microphone".
    static func privacy(_ anchor: String) {
        open("com.apple.preference.security?" + anchor)
    }
}
