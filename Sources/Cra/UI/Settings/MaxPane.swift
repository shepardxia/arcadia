import AppKit
import SwiftUI

struct MaxPane: View {
    let nav: SettingsNavigation
    @Environment(SidebarStore.self) private var store
    @State private var enabledChat = false
    @State private var watcher: DispatchSourceFileSystemObject?
    private var service: TidyTabsService { TidyTabsService.shared }
    private var notifier: PageWatchNotifier { PageWatchNotifier.shared }
    private var search: ChatGPTCommandSearch { .shared }
    /// Max's mark in Arc's tile: Apple's, or sparkles before macOS 15.1.
    static var glyph: String { SettingsTab.ai.symbol }

    var body: some View {
        @Bindable var store = store
        @Bindable var nav = nav
        let available = service.status == .available
        let profile = store.profile(nav.maxProfile)?.id
        let key = DownloadLocation.key(profileID: profile)
        let local = [store.settings.tidyTabs, store.settings.instantLinks, store.settings.fiveSecondPreviews,
                     store.settings.tidyTabTitles, store.settings.tidyDownloads]
        let features = (available ? local : []) + [enabledChat]
        let ready = !search.pending.contains(key)
        ScrollViewReader { reader in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) {
                    MaxBanner()
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Let Arc do more for you with Max, so you can do less. Power up your browsing with AI and spend time on the things that matter — on or off screen.")
                            .font(.system(size: 13))
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 5)
                            .padding(.top, 26)
                        if !available {
                            Text(service.status.explanation)
                                .font(.system(size: 12)).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .maxReasonProbe(service.status.explanation)
                        }
                        SettingsCard {
                            SettingsCardRow {
                                HStack(spacing: 10) {
                                    Group {
                                        if let flower = SettingsArtwork.maxFlower {
                                            Image(nsImage: flower).resizable().frame(width: 16, height: 16)
                                        } else {
                                            Image(systemName: MaxPane.glyph).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                                        }
                                    }
                                    .frame(width: 24, height: 24)
                                    .background(RoundedRectangle(cornerRadius: 5.5).fill(MaxBanner.blue))
                                    Text("Enable Max").font(.system(size: 13))
                                }
                            } trailing: {
                                Button {
                                    let on = MaxMasterSwitch.pressTurnsOn(features)
                                    Task { await store.setMaxFeatures(on, profile: profile) }
                                } label: {
                                    Text(MaxMasterSwitch.title(features)).font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(MaxMasterSwitch.isEmphasised(features) ? Color.white : Color.primary)
                                        .frame(width: 116, height: 27)
                                        .background(MaxMasterSwitch.isEmphasised(features) ? MaxBanner.blue : Color(nsColor: SettingsPalette.button),
                                                    in: RoundedRectangle(cornerRadius: 5.5))
                                }
                                .buttonStyle(.plain)
                                .disabled(!ready)
                            }
                            SettingsCardDivider()
                            SettingsCardRow { Text("Automatically enable future Arc Max features") } trailing: {
                                Toggle("Automatically enable future Arc Max features", isOn: $store.settings.enableFutureMaxFeatures)
                                    .settingsSwitch().labelsHidden()
                            }
                        }
                        .padding(.top, 24)
                        SettingsFeatureCard {
                            SettingsSwitchRow("Tidy Tabs",
                                              detail: Text("Press the \(Image(nsImage: BroomGlyph.image).renderingMode(.template)) icon to let your Sidebar organize itself whenever you have six or more Today Tabs."),
                                              isOn: $store.settings.tidyTabs, enabled: available) { MaxFeaturePreview.tidyTabs }
                            SettingsCardDivider()
                            SettingsSwitchRow(InstantLinks.settingsTitle, detail: InstantLinks.settingsDetail,
                                              isOn: $store.settings.instantLinks, enabled: available) { MaxFeaturePreview.instantLinks }
                            SettingsCardDivider()
                            SettingsSwitchRow("5-Second Previews",
                                              detail: "Instant summaries appear when you hover over links on certain websites (Google results, X and Hacker News). Or hold Shift while hovering to preview any link.",
                                              isOn: $store.settings.fiveSecondPreviews, enabled: available) { MaxFeaturePreview.fiveSecondPreviews }
                            SettingsCardDivider()
                            SettingsSwitchRow("Tidy Tab Titles",
                                              detail: "Have your tabs automatically renamed with tidier, shorter titles when you Pin them.",
                                              isOn: $store.settings.tidyTabTitles, enabled: available) { MaxFeaturePreview.tidyTabTitles }
                            SettingsCardDivider()
                            SettingsSwitchRow("Tidy Downloads",
                                              detail: "Keep your many files more organized with smartly renamed downloads — and make them a little easier to find later.",
                                              isOn: $store.settings.tidyDownloads, enabled: available) { MaxFeaturePreview.tidyDownloads }
                            SettingsCardDivider()
                            SettingsSwitchRow("Tidy Group Names",
                                              detail: "Have the folders your ⌘-clicked links make named after their tabs, instead of Group 1, Group 2.",
                                              isOn: $store.settings.tidyGroupNames, enabled: available) {
                                TidyGroupNamesPicture()
                            }
                            SettingsCardDivider()
                            SettingsSwitchRow("Add emoji to new tab groups",
                                              detail: "When a tab group in Today first holds tabs from two or more sites, it gets an emoji picked from its tab titles. Works with Open folders on cards.",
                                              isOn: $store.settings.groupEmoji, enabled: available) {
                                GroupEmojiPicture()
                            }
                            SettingsCardDivider()
                            SettingsSwitchRow("Add color to new tab groups",
                                              detail: "When a tab group first holds tabs from two or more sites, it gets the group color that best fits its pages’ own colors and titles. Works with Open folders on cards.",
                                              isOn: $store.settings.groupAutoColor, enabled: available) {
                                GroupAutoColorPicture()
                            }
                            SettingsCardDivider()
                            SettingsSwitchRow(ChatGPTCommandSearch.title,
                                              detail: "Add ChatGPT to your Search suggestions, or start typing “ChatGPT”, hit Tab, to ask any question instantly.",
                                              isOn: Binding(get: { enabledChat }, set: { setChat($0, profile: profile) })) {
                                MaxFeaturePreview.chatGPT
                            } below: {
                                if !store.profiles.isEmpty {
                                    SettingsInlinePicker(label: "Profile", selection: $nav.maxProfile) {
                                        Text(store.profileName(nil)).tag(nil as UUID?)
                                        ForEach(store.profiles) { p in Text(p.name).tag(Optional(p.id)) }
                                    }
                                }
                                if let error = search.errors[key] { Text(error).font(.caption).foregroundStyle(.secondary) }
                            }
                            .disabled(!ready)
                            .id("chatgpt")
                        }
                        .padding(.top, 24)
                        MaxFooter(status: service.status, instantLinks: store.settings.instantLinks, chatGPT: enabledChat) { service.openSystemSettings() }
                            .padding(.top, 14)
                    }
                    .padding(.horizontal, SettingsMetrics.paneInset)
                    .padding(.bottom, SettingsMetrics.paneBottom)
                }
            }
            .onAppear { if nav.showChatGPT > 0 { reader.scrollTo("chatgpt", anchor: .center) } }
            .onChange(of: nav.showChatGPT) { _, _ in reader.scrollTo("chatgpt", anchor: .center) }
        }
        .task(id: profile) {
            watcher?.cancel()
            @MainActor func refresh() { enabledChat = search.engine(profile: profile, store: store) != nil }
            refresh()
            watcher = SearchEngines.shared.watchKeywords(profilePath: store.profilePath(profile: profile), onChange: refresh)
            while !Task.isCancelled {
                service.refresh()
                try? await Task.sleep(for: .seconds(3))
            }
        }
        .onDisappear { watcher?.cancel(); watcher = nil }
        .onChange(of: store.settings.chatGPTSearches) { _, _ in
            enabledChat = search.engine(profile: profile, store: store) != nil
        }
    }

    private func setChat(_ on: Bool, profile: UUID?) {
        Task { await search.set(on, profile: profile, store: store) }
    }
}

extension SidebarStore {
    func setMaxFeatures(_ on: Bool, profile: UUID?) async {
        if TidyTabsService.shared.currentModelAvailable {
            settings.setLocalMaxFeatures(on)
        }
        await ChatGPTCommandSearch.shared.set(on, profile: profile, store: self)
    }
}

/// Under the card, where Arc says Max sends data to its AI partners: what runs where, or why it
/// can't and the way to System Settings ▸ Apple Intelligence & Siri.
private struct MaxFooter: View {
    let status: TidyTabsService.Status
    let instantLinks: Bool
    let chatGPT: Bool
    let openSettings: () -> Void

    var body: some View {
        VStack(spacing: 3) {
            if status == .available {
                Text(status.explanation)
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if chatGPT {
                Text("Messages you submit in the Command Bar open on chatgpt.com in this profile.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            if status == .available, instantLinks {
                Text("Instant Links sends what it searches for to your search engine, as a search would.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // Arc says Max sends data to its AI partners; here only what you ask ChatGPT leaves, to its site.
            if chatGPT {
                Text("ChatGPT in the Command Bar sends what you ask to chatgpt.com, as opening the page would.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if status.canOpenSettings {
                Button(action: openSettings) {
                    Text("Turn on Apple Intelligence in System Settings").font(.system(size: 12)).underline()
                }
                .buttonStyle(.link)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// ChatGPT in the Command Bar's picture: the bar scoped to ChatGPT, its pill in Arc's #75A99C and "Send a Message…".
private struct ChatGPTPicture: View {
    private let teal = Color(red: 0x75 / 255, green: 0xA9 / 255, blue: 0x9C / 255)
    var body: some View {
        ZStack {
            teal.opacity(0.85)
            HStack(spacing: 3) {
                Image(systemName: "magnifyingglass").font(.system(size: 4.5, weight: .semibold)).foregroundStyle(Color(white: 0.75))
                Text("ChatGPT").font(.system(size: 4.5, weight: .bold)).foregroundStyle(.white)
                    .padding(.horizontal, 3).padding(.vertical, 1.5)
                    .background(Capsule().fill(teal))
                Text("Send a Message…").font(.system(size: 4.5, weight: .semibold)).foregroundStyle(Color(white: 0.6)).lineLimit(1).fixedSize()
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 5).padding(.vertical, 5)
            .frame(width: 72)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color(red: 0.18, green: 0.17, blue: 0.15)))
        }
    }
}

private enum MaxFeaturePreview: String, CaseIterable, View {
    case tidyTabs = "TidyTabsPreview"
    case instantLinks = "InstantLinksPreview"
    case fiveSecondPreviews = "HoverCardPreview"
    case tidyTabTitles = "RenameTabTitlesPreview"
    case tidyDownloads = "DownloadRenamePreview"
    case chatGPT = "ChatGPTSiteSearchPreview"

    private static let images = Dictionary(uniqueKeysWithValues: allCases.compactMap { feature in
        SettingsArtwork.catalogImage(feature.rawValue).map { (feature, $0) }
    })

    var body: some View {
        if let image = Self.images[self] {
            Image(nsImage: image).resizable().scaledToFill()
        } else {
            switch self {
            case .tidyTabs: TidyTabsPicture()
            case .instantLinks: InstantLinksPicture()
            case .fiveSecondPreviews: FiveSecondPreviewsPicture()
            case .tidyTabTitles: TidyTabTitlesPicture()
            case .tidyDownloads: TidyDownloadsPicture()
            case .chatGPT: ChatGPTPreviewPicture()
            }
        }
    }
}

private struct ChatGPTPreviewPicture: View {
    var body: some View {
        ZStack {
            Color(red: 0.7, green: 0.8, blue: 0.73)
            HStack(spacing: 3) {
                Text("ChatGPT").font(.system(size: 5, weight: .semibold))
                    .padding(.horizontal, 3).padding(.vertical, 1)
                    .background(Capsule().fill(Color(white: 0.9)))
                Text("Ask a question…").font(.system(size: 4.5))
            }
            .foregroundStyle(.black)
            .padding(.horizontal, 4).frame(height: 15)
            .background(RoundedRectangle(cornerRadius: 4).fill(Color.white))
        }
    }
}

/// Arc's Tidy Downloads picture: the "Download renamed to:" card on blue.
private struct TidyDownloadsPicture: View {
    private let grey = Color(white: 0.55)
    var body: some View {
        ZStack {
            Color(red: 0.16, green: 0.20, blue: 0.93)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 3) {
                    Text("Download renamed to:").font(.system(size: 4)).foregroundStyle(grey).lineLimit(1).fixedSize()
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.uturn.backward").font(.system(size: 4.5, weight: .semibold)).foregroundStyle(grey)
                    Image(systemName: "xmark").font(.system(size: 4.5, weight: .semibold)).foregroundStyle(grey)
                }
                Text("Navan Itinerary.pdf").font(.system(size: 6, weight: .medium)).foregroundStyle(.black).lineLimit(1).fixedSize()
                Text("387494875.pdf").font(.system(size: 4.5)).strikethrough().foregroundStyle(grey).lineLimit(1).fixedSize()
            }
            .padding(.horizontal, 5).padding(.vertical, 4)
            .frame(width: 70)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.white))
        }
    }
}

/// Arc's Tidy Tab Titles picture: a renamed tab, "Double-click to rename" under it, sparkles round
/// it, on mauve.
private struct TidyTabTitlesPicture: View {
    private let ink = Color(red: 0.42, green: 0.27, blue: 0.62)
    var body: some View {
        ZStack {
            Color(red: 0.61, green: 0.48, blue: 0.62)
            HStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 1.5).fill(Color(red: 0.32, green: 0.12, blue: 0.36))
                    .frame(width: 8, height: 6)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Interior Design Book").font(.system(size: 6, weight: .medium)).foregroundStyle(ink)
                        .lineLimit(1).fixedSize()
                    Text("Double-click to rename").font(.system(size: 4.5)).foregroundStyle(ink.opacity(0.8))
                        .lineLimit(1).fixedSize()
                }
            }
            .padding(.horizontal, 5).padding(.vertical, 2.5)
            .background(Capsule().fill(Color.white))
            ForEach(0..<9, id: \.self) { i in
                Circle().fill(Color.white.opacity(i % 2 == 0 ? 0.9 : 0.6))
                    .frame(width: i % 3 == 0 ? 1.6 : 1.1, height: i % 3 == 0 ? 1.6 : 1.1)
                    .offset(x: [-33, -20, -6, 9, 22, 34, -26, 15, 30][i], y: [-12, 13, -14, 12, -13, 10, 9, -11, -6][i])
            }
        }
    }
}

/// Add emoji to new tab groups' picture: a group's header on its card, with the emoji it got, on amber.
private struct GroupEmojiPicture: View {
    var body: some View {
        ZStack {
            Color(red: 0.96, green: 0.76, blue: 0.42)
            HStack(spacing: 3) {
                Text("✈️").font(.system(size: 7))
                Text("Weekend in Rome").font(.system(size: 6, weight: .semibold)).foregroundStyle(Color.black.opacity(0.8))
                    .lineLimit(1).fixedSize()
                Image(systemName: "chevron.down").font(.system(size: 4, weight: .black)).foregroundStyle(Color.black.opacity(0.35))
            }
            .padding(.horizontal, 5).padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 3.5, style: .continuous).fill(Color.white))
        }
    }
}

/// Add color to new tab groups' picture: three pages' colors, two blue and one amber, and the group's header in Dia's blue
/// on its card, on light blue.
private struct GroupAutoColorPicture: View {
    private let blue = Color(.displayP3, red: 0x32 / 255, green: 0x77 / 255, blue: 0xAC / 255)
    var body: some View {
        ZStack {
            Color(red: 0.72, green: 0.84, blue: 0.95)
            HStack(spacing: 4) {
                HStack(spacing: 1.5) {
                    ForEach(Array([blue, Color(red: 0.89, green: 0.67, blue: 0.22), blue].enumerated()), id: \.offset) { _, c in
                        Circle().fill(c).frame(width: 4, height: 4)
                    }
                }
                Text("Lisbon Trip").font(.system(size: 6, weight: .semibold)).foregroundStyle(blue).lineLimit(1).fixedSize()
                Image(systemName: "chevron.down").font(.system(size: 4, weight: .black)).foregroundStyle(blue)
            }
            .padding(.horizontal, 5).padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 3.5, style: .continuous).fill(Color.white))
        }
    }
}

/// Notify Me's picture: a notification banner with a bell, on amber.
private struct NotifyMePicture: View {
    private let ink = Color(red: 0.55, green: 0.36, blue: 0.10)
    var body: some View {
        ZStack {
            Color(red: 0.99, green: 0.80, blue: 0.45)
            HStack(spacing: 4) {
                Image(systemName: "bell.badge.fill").font(.system(size: 8)).foregroundStyle(ink)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Price dropped").font(.system(size: 5.5, weight: .semibold)).foregroundStyle(.black).lineLimit(1).fixedSize()
                    RoundedRectangle(cornerRadius: 1).fill(Color(white: 0.8)).frame(width: 30, height: 2)
                }
            }
            .padding(.horizontal, 5).padding(.vertical, 4)
            .frame(width: 70)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.white))
        }
    }
}

/// Tidy Group Names' picture: a folder row, "Group 1" struck through and its new name, with sparkles, on green.
private struct TidyGroupNamesPicture: View {
    private let ink = Color(red: 0.20, green: 0.42, blue: 0.33)
    var body: some View {
        ZStack {
            Color(red: 0.70, green: 0.86, blue: 0.78)
            HStack(spacing: 4) {
                Image(systemName: "folder.fill").font(.system(size: 6.5)).foregroundStyle(ink)
                Text("Group 1").font(.system(size: 5.5)).strikethrough().foregroundStyle(ink.opacity(0.55)).fixedSize()
                Text("Lisbon Trip").font(.system(size: 6, weight: .medium)).foregroundStyle(ink).fixedSize()
            }
            .padding(.horizontal, 5).padding(.vertical, 3)
            .background(Capsule().fill(Color.white))
            ForEach(0..<7, id: \.self) { i in
                Circle().fill(Color.white.opacity(i % 2 == 0 ? 0.9 : 0.6))
                    .frame(width: i % 3 == 0 ? 1.6 : 1.1, height: i % 3 == 0 ? 1.6 : 1.1)
                    .offset(x: [-32, -18, -4, 11, 25, 34, -26][i], y: [-12, 13, -14, 12, -13, 9, 9][i])
            }
        }
    }
}

/// Arc's Tidy Tabs picture: the squiggle, the broom and a ✕ on lavender.
private struct TidyTabsPicture: View {
    private let ink = Color(red: 0.55, green: 0.52, blue: 0.72)
    var body: some View {
        ZStack {
            Color(red: 0.84, green: 0.82, blue: 0.96)
            HStack(spacing: 5) {
                Squiggle()
                    .stroke(Color(red: 0.70, green: 0.67, blue: 0.90), style: StrokeStyle(lineWidth: 1.1, lineCap: .round))
                    .frame(width: 40, height: 5)
                Image(nsImage: BroomGlyph.image).renderingMode(.template).foregroundStyle(ink)
                Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)).foregroundStyle(ink)
            }
            .offset(x: -2)
        }
    }
}

/// Instant Links' picture: the command bar with a search and the ⇧ and ↩ keycaps, on pink.
private struct InstantLinksPicture: View {
    var body: some View {
        ZStack {
            Color(red: 0.96, green: 0.62, blue: 0.62)
            HStack(spacing: 3) {
                Image(systemName: "magnifyingglass").font(.system(size: 5, weight: .medium)).foregroundStyle(Color(white: 0.55))
                RoundedRectangle(cornerRadius: 1).fill(Color(white: 0.8)).frame(width: 20, height: 2)
                Spacer(minLength: 0)
                ForEach(["⇧", "↩"], id: \.self) { key in
                    Text(key).font(.system(size: 5.5, weight: .semibold)).foregroundStyle(Color(white: 0.35))
                        .frame(width: 8, height: 8)
                        .background(RoundedRectangle(cornerRadius: 2, style: .continuous).fill(Color(white: 0.92)))
                }
            }
            .padding(.horizontal, 5)
            .frame(width: 70, height: 16)
            .background(Capsule().fill(Color.white))
        }
    }
}

/// Arc's 5-Second Previews picture: a summary card with bullet points on teal.
private struct FiveSecondPreviewsPicture: View {
    private let grey = Color(white: 0.55)
    var body: some View {
        ZStack {
            Color(red: 0.10, green: 0.52, blue: 0.50)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 2) {
                    Image(systemName: "link").font(.system(size: 4)).foregroundStyle(grey)
                    Text("news.ycombinator.com").font(.system(size: 4.5, weight: .medium)).foregroundStyle(.black).lineLimit(1).fixedSize()
                    Spacer(minLength: 0)
                    Image(systemName: "sparkles").font(.system(size: 4)).foregroundStyle(Color(red: 0.55, green: 0.45, blue: 0.90))
                }
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 2) {
                        Circle().fill(grey).frame(width: 1.5, height: 1.5)
                        RoundedRectangle(cornerRadius: 1).fill(grey.opacity(0.7)).frame(width: 44, height: 2)
                    }
                    HStack(spacing: 2) {
                        Circle().fill(grey).frame(width: 1.5, height: 1.5)
                        RoundedRectangle(cornerRadius: 1).fill(grey.opacity(0.7)).frame(width: 50, height: 2)
                    }
                    HStack(spacing: 2) {
                        Circle().fill(grey).frame(width: 1.5, height: 1.5)
                        RoundedRectangle(cornerRadius: 1).fill(grey.opacity(0.7)).frame(width: 34, height: 2)
                    }
                }
                .padding(.top, 1)
            }
            .padding(.horizontal, 5).padding(.vertical, 4)
            .frame(width: 70)
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Color.white))
        }
    }
}

private struct Squiggle: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let period: CGFloat = 9
        p.move(to: CGPoint(x: r.minX, y: r.midY))
        var x: CGFloat = 0
        while x <= r.width {
            p.addLine(to: CGPoint(x: r.minX + x, y: r.midY + r.height / 2 * sin(2 * .pi * x / period)))
            x += 0.5
        }
        return p
    }
}

/// Arc's Max wordmark on its blue, scalloped banner.
private struct MaxBanner: View {
    static let blue = Color(.displayP3, red: 51.0 / 255, green: 60.0 / 255, blue: 1)
    private static let flowers: [(x: CGFloat, y: CGFloat, size: CGFloat, degrees: Double)] = [
        (3, 6, 43, -24), (102, 77, 40, 30), (205, 19, 16, 18),
        (288, 64, 21, 23), (444, 13, 25, -16), (479, 57, 25, 18), (683, 87, 36, -20),
    ]

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Self.blue
                if let grain = SettingsArtwork.grain {
                    Image(nsImage: grain).resizable(resizingMode: .tile)
                        .opacity(0.12).blendMode(.softLight)
                }
                Image(nsImage: SettingsArtwork.max)
                    .resizable().scaledToFit().frame(width: 108, height: 48)
                    .position(x: geometry.size.width / 2, y: 64)
                ForEach(Self.flowers.indices, id: \.self) { index in
                    let flower = Self.flowers[index]
                    Group {
                        if let image = SettingsArtwork.maxFlower {
                            Image(nsImage: image).resizable()
                        } else {
                            Flower().fill(Color(.sRGB, red: 1, green: 0.6, blue: 0.6))
                        }
                    }
                    .frame(width: flower.size, height: flower.size)
                    .rotationEffect(.degrees(flower.degrees))
                    .position(x: geometry.size.width * flower.x / 684, y: flower.y)
                }
            }
        }
        .frame(height: 126)
        .clipShape(SettingsScallopedBand())
        .accessibilityHidden(true)
    }
}

/// A flower of four lobes.
private struct Flower: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let r = min(rect.width, rect.height) * 0.28
        for (dx, dy) in [(0.0, -0.5), (0.5, 0.0), (0.0, 0.5), (-0.5, 0.0)] {
            p.addEllipse(in: CGRect(x: rect.midX + dx * rect.width * 0.55 - r, y: rect.midY + dy * rect.height * 0.55 - r, width: r * 2, height: r * 2))
        }
        return p
    }
}

/// Where the open Max page shows why its switches can't turn on, for `cra://debug?maxReason` (#1964): the reason sat under
/// the card's eleven features, below the window's bottom edge, so the greyed switches looked broken.
@MainActor
enum MaxReasonProbe {
    private(set) static var shown: (text: String, frame: CGRect)?
    static func set(_ text: String, _ frame: CGRect) { shown = (text, frame) }
    static func clear(_ text: String) { if shown?.text == text { shown = nil } }

    /// "max reason <label>: in view|out of view|none, <text>", the reason's place in a page `height` points tall.
    static func readout(_ label: String, height: CGFloat) -> String {
        guard let shown else { return "max reason \(label): none" }
        let place = shown.frame.minY >= 0 && shown.frame.maxY <= height ? "in view" : "out of view"
        return "max reason \(label): \(place) at \(Int(shown.frame.minY))-\(Int(shown.frame.maxY)) of \(Int(height)), \(shown.text)"
    }
}

private struct MaxReasonProbeModifier: ViewModifier {
    let text: String
    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { MaxReasonProbe.set(text, $0) }
            .onDisappear { MaxReasonProbe.clear(text) }
    }
}

extension View {
    /// Records where this reason sits on the page for `MaxReasonProbe`.
    func maxReasonProbe(_ text: String) -> some View { modifier(MaxReasonProbeModifier(text: text)) }
}
