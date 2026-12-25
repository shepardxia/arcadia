import AppKit
import SwiftUI
import UniformTypeIdentifiers

// First-run setup and the import-specific steps it can open.

/// Two lines of Dia's serif title; the import steps use StepHeader (one line).
struct TwoLineHeader: View {
    let title: String
    let subtitle: String
    let c: ImportColors
    var body: some View {
        Text(title)
            .font(.system(size: 29, weight: .regular, design: .serif))
            .tracking(-0.6)
            .foregroundStyle(c.title)
            .lineLimit(2)
            .lineSpacing(1)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: ImportMetrics.columnWidth, alignment: .topLeading)
            .offset(y: ImportMetrics.titleTop - 14)
        Text(subtitle)
            .font(.system(size: 15))
            .lineSpacing(2.5)
            .foregroundStyle(c.body)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: 431, alignment: .topLeading)
            .offset(y: ImportMetrics.subtitleTop + 10)
    }
}

struct OnboardingMaxStep: View {
    let model: ImportFlowModel
    let c: ImportColors

    var body: some View {
        ZStack(alignment: .topLeading) {
            StepHeader(title: "Move faster with AI in Arc?",
                       subtitle: "Turn on Arc Max to power up your browser and save time online.", c: c)
            VStack(alignment: .leading, spacing: 12) {
                Text(TidyTabsService.shared.status.explanation)
                Text("ChatGPT opens searches you submit in the Command Bar on chatgpt.com.")
                if let message = model.maxError { Text(message).foregroundStyle(.red) }
            }
            .font(.system(size: 14)).foregroundStyle(c.body)
            .frame(width: ImportMetrics.columnWidth, alignment: .leading)
            .offset(y: ImportMetrics.listTop)
            HStack(spacing: 6) {
                SecondaryButton(title: model.maxError == nil ? "Not now" : "Continue", c: c) { model.continueFromMax(enabling: false) }
                PrimaryButton(title: model.applyingMax ? "Turning on…" : "Turn on Max", c: c,
                              enabled: !model.applyingMax, width: 290) { model.continueFromMax(enabling: true) }
            }
            .disabled(model.applyingMax)
            .frame(width: ImportMetrics.columnWidth)
            .offset(y: ImportMetrics.buttonTop)
        }
    }
}

// MARK: - Unlock passwords and cookies (Dia's ImportProfilePickerView)

struct UnlockStep: View {
    let model: ImportFlowModel
    let c: ImportColors
    var body: some View {
        let many = model.credentialProfiles.count > 1
        ZStack(alignment: .topLeading) {
            BackLink(c: c) { model.go(.source) }
            StepHeader(title: "Unlock your data for import",
                       subtitle: model.unlockReadsSidebar
                           ? "Dia encrypts your spaces, tabs and passwords, so macOS will ask for your computer password."
                           : many ? "Some data is encrypted, so macOS will ask for your computer password once for each selected profile."
                                  : "Some data is encrypted, so macOS will ask for your computer password to bring it securely into Cra.", c: c)
            if many {
                ImportList {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(model.credentialProfiles) { p in
                            SelectableRow(c: c, checked: model.selectedProfiles.contains(p.id), toggle: { model.toggleProfile(p.id) }) {
                                RowSymbol(name: "person.crop.circle", c: c)
                                RowTitle(title: p.name, caption: "Passwords and sign-ins", c: c)
                            }
                        }
                    }
                }
            } else {
                HStack(spacing: 12) {
                    RowSymbol(name: "key.fill", c: c)
                    RowTitle(title: "Passwords and sign-ins",
                             caption: "So you don't have to enter all your passwords again", c: c)
                    Spacer()
                }
                .padding(.horizontal, 16).frame(width: ImportMetrics.columnWidth, height: 52)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(c.rowFill))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(c.rowBorder, lineWidth: 0.5))
                .offset(y: ImportMetrics.listTop)
            }
            if let err = model.unlockError {
                Text(err).font(.system(size: 12)).foregroundStyle(.red.opacity(0.85))
                    .frame(width: ImportMetrics.columnWidth, alignment: .leading)
                    .offset(y: ImportMetrics.buttonTop - 44)
            }
            HStack(spacing: 6) {
                SecondaryButton(title: "Skip", c: c) { model.skipCredentials() }.frame(width: 146)
                PrimaryButton(title: model.unlocking ? "Waiting for password" : model.unlockError == nil ? "Continue" : "Try Again",
                              c: c, enabled: !model.unlocking, width: 290) { model.unlock() }
            }
            .frame(width: ImportMetrics.columnWidth + 2)
            .offset(x: -1, y: ImportMetrics.buttonTop)
        }
    }
}

// MARK: - Exported file (Dia's SafariExportedDataView; also Firefox and Zen passwords)

struct ExportedFileStep: View {
    let model: ImportFlowModel
    let c: ImportColors
    @State private var dropTargeted = false

    private var isSafari: Bool { model.source?.kind == .safari }
    /// A bookmarks .html file from any browser (#928).
    private var isBookmarksFile: Bool { model.source?.kind == .bookmarksFile }
    private var browser: String { model.source?.name ?? "Firefox" }
    private var fileKind: DropWell.FileKind { isSafari ? .zip : isBookmarksFile ? .html : .csv }

    var body: some View {
        ZStack(alignment: .topLeading) {
            BackLink(c: c) { model.go(.source) }
            StepHeader(title: isSafari ? "Import from Safari" : isBookmarksFile ? "Import a bookmarks file" : "Import \(browser) passwords",
                       subtitle: isSafari ? "Open Safari and follow these steps to import your passwords, history, and bookmarks."
                           : isBookmarksFile ? "Export your bookmarks as an HTML file from any browser, then drop the file here. Only bookmarks come over."
                           : "In \(browser), open Settings ▸ Passwords ▸ ⋯ ▸ Export Passwords, then drop the file here.", c: c)
            VStack(alignment: .leading, spacing: 10) {
                if isSafari {
                    InstructionRow(n: 1, text: "Open the Safari app.", c: c)
                    InstructionRow(n: 2, text: "Open File ▸ Export Browsing Data to File.", c: c)
                    InstructionRow(n: 3, text: "Save the file, then drop it below.", c: c)
                }
                DropWell(fileName: model.exportFileName, targeted: dropTargeted, reading: model.readingExport, kind: fileKind, c: c) {
                    chooseFile()
                } clear: {
                    model.clearExport()
                }
                .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
                    _ = providers.first?.loadObject(ofClass: URL.self) { url, _ in
                        if let url { Task { @MainActor in model.readExport(url) } }
                    }
                    return true
                }
                if let err = model.exportError {
                    Text(err).font(.system(size: 12)).foregroundStyle(.red.opacity(0.85))
                }
            }
            .frame(width: ImportMetrics.columnWidth, alignment: .topLeading)
            .offset(y: ImportMetrics.listTop - (isSafari ? 24 : 0))
            HStack(spacing: 6) {
                SecondaryButton(title: "Skip", c: c) { model.skipExport() }.frame(width: 146)
                PrimaryButton(title: "Continue", c: c, enabled: model.exportFileName != nil, width: 290) { model.continueFromExport() }
            }
            .frame(width: ImportMetrics.columnWidth + 2)
            .offset(x: -1, y: ImportMetrics.buttonTop)
        }
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = isSafari
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = isSafari ? [.zip, .folder] : isBookmarksFile ? [.html] : [.commaSeparatedText]
        panel.prompt = "Choose .\(fileKind.rawValue) file"
        if panel.runModal() == .OK, let url = panel.url { model.readExport(url) }
    }
}

private struct InstructionRow: View {
    let n: Int
    let text: String
    let c: ImportColors
    var body: some View {
        HStack(spacing: 12) {
            Text("\(n)").font(.system(size: 12, weight: .semibold)).foregroundStyle(c.title)
                .frame(width: 24, height: 24)
                .background(Circle().fill(c.secondaryFill))
            Text(text).font(.system(size: 14)).foregroundStyle(c.body)
            Spacer()
        }
    }
}

private struct DropWell: View {
    let fileName: String?
    let targeted: Bool
    let reading: Bool
    enum FileKind: String { case zip, html, csv }
    let kind: FileKind
    let c: ImportColors
    let choose: () -> Void
    let clear: () -> Void
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        Button(action: { if fileName == nil { choose() } }) {
            HStack(spacing: 12) {
                if reading {
                    ProgressView().controlSize(.small)
                    Text("Reading…").font(.system(size: 14)).foregroundStyle(c.body)
                } else if let fileName {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 18)).foregroundStyle(c.ink.opacity(0.9))
                    Text(fileName).font(.system(size: 14, weight: .medium)).foregroundStyle(c.title).lineLimit(1)
                    Spacer()
                    Button(action: clear) { Image(systemName: "xmark.circle.fill").font(.system(size: 16)).foregroundStyle(c.caption) }
                        .buttonStyle(.plain)
                } else {
                    Image(systemName: "arrow.down.doc").font(.system(size: 16)).foregroundStyle(c.body)
                    Text("Choose .\(kind.rawValue) file or drag it here")
                        .font(.system(size: 14)).foregroundStyle(c.body)
                    Spacer()
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 64)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(targeted ? c.rowFillHover : c.rowFill))
            .overlay(shape.strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: fileName == nil ? [5, 4] : []))
                .foregroundStyle(targeted ? c.ink.opacity(0.5) : c.rowBorder))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Passwords result (Dia's ImportPasswordsAndCookiesResultView)

struct CredentialsResultStep: View {
    let model: ImportFlowModel
    let c: ImportColors
    var body: some View {
        let ok = model.credentialsSucceeded
        ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 16) {
                Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 44)).foregroundStyle(ok ? c.ink.opacity(0.9) : .orange)
                Text(ok ? "You're all set" : "Something went wrong")
                    .font(.system(size: 29, weight: .regular, design: .serif)).tracking(-0.6).foregroundStyle(c.title)
                Text(ok ? "Your passwords and cookies are now available in Cra. Start browsing and you'll be signed in to your sites."
                        : "Cra was unable to import your passwords and cookies. You can try again now or skip this step.")
                    .font(.system(size: 15)).lineSpacing(2.5).foregroundStyle(c.body)
                    .frame(width: 420, alignment: .leading)
            }
            .offset(y: 150)
            if ok {
                PrimaryButton(title: "Continue", c: c, enabled: true) { model.afterImport() }
                    .offset(x: -1, y: ImportMetrics.buttonTop)
            } else {
                HStack(spacing: 6) {
                    SecondaryButton(title: "Skip", c: c) { model.afterImport() }.frame(width: 146)
                    PrimaryButton(title: "Try Again", c: c, enabled: true, width: 290) { model.retryCredentials() }
                }
                .frame(width: ImportMetrics.columnWidth + 2)
                .offset(x: -1, y: ImportMetrics.buttonTop)
            }
        }
    }
}

// MARK: - First Space theme

struct PersonalizationStep: View {
    @Bindable var model: ImportFlowModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let appearance = model.websiteAppearance.forcesDark.map { $0 ? ColorScheme.dark : .light } ?? scheme
        let accent = model.chosenTheme.map { Color(appearance == .dark ? $0.tintedLight : $0.shaded) }
        SetupPanel(theme: model.chosenTheme, backdrop: .theme, previewBackground: true, instructions: SetupInstructions(
            title: "Add some flair\nwith a theme.",
            subtitle: "Pick a color, any color—add your favorite shade to your new home on the internet.",
            accent: accent ?? Color(hex: "#3937EC"), buttonText: accent == nil ? .white : nil,
            back: { model.go(model.previousImportStep) },
            next: { model.continueFromPersonalization() },
            skip: { model.continueFromPersonalization(skipping: true) }
        )) {
            SpaceStyleEditor(theme: model.setupTheme, appearance: $model.websiteAppearance,
                             isSetup: true, onChange: model.chooseTheme)
                .scaleEffect(0.605)
                .frame(width: 215, height: 305)
                .shadow(color: .black.opacity(0.25), radius: 13, y: 6)
        }
        .environment(\.colorScheme, appearance)
    }
}

/// Drawn after Dia's TabLayout/SidebarSelected and friends (230×180 pt): a 3 pt ring, a 2 pt gap,
/// the window inset 5 pt (radius 10), 5 pt traffic lights, 54×14 pt sidebar rows on a 19 pt pitch
/// and the page pane from x 70. Cra's version marks where the address bar sits: the first sidebar
/// row, or a strip across the top of the page. Settings ▸ General draws its own, in colour (SettingsArt.addressBar…).
struct LayoutArt: View {
    let toolbar: Bool
    let selected: Bool
    let dark: Bool
    var body: some View {
        let window: Color = dark ? Color(white: 0.2) : Color.black.opacity(0.05)
        let row: Color = dark ? Color(white: 0.36) : Color.black.opacity(0.19)
        let pane: Color = dark ? Color(white: 0.12) : .white
        let accent: Color = dark ? Color(white: 0.62) : Color.black.opacity(0.42)
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(dark ? Color(white: 0.8) : Color.black.opacity(0.8), lineWidth: 3)
                .opacity(selected ? 1 : 0)
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(window)
                .frame(width: 220, height: 170)
                .offset(x: 5, y: 5)
            ForEach(Array(["#FF5F57", "#FEBC2E", "#28C840"].enumerated()), id: \.offset) { i, hex in
                Circle().fill(Color(hex: hex)).frame(width: 5, height: 5)
                    .offset(x: 13 + CGFloat(i) * 8.5, y: 14)
            }
            ForEach(0..<3) { i in
                RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                    .fill(i == 0 && !toolbar ? accent : row)
                    .frame(width: 54, height: 14)
                    .offset(x: 10, y: 27 + CGFloat(i) * 19)
            }
            RoundedRectangle(cornerRadius: 6, style: .continuous).fill(pane)
                .frame(width: 150, height: 160)
                .overlay(alignment: .top) {
                    if toolbar {
                        VStack(spacing: 0) {
                            RoundedRectangle(cornerRadius: 3, style: .continuous).fill(accent)
                                .frame(width: 70, height: 7)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 8)
                                .frame(height: 18)
                            Rectangle().fill(dark ? Color.white.opacity(0.08) : Color.black.opacity(0.08)).frame(height: 1)
                        }
                    }
                }
                .offset(x: 70, y: 10)
        }
        .frame(width: 230, height: 180, alignment: .topLeading)
    }
}

struct OutroStep: View {
    let model: ImportFlowModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let name = NSFullUserName().split(whereSeparator: \.isWhitespace).first
        let theme = model.setupTheme
        SetupPanel(theme: theme, instructions: SetupInstructions(
            title: name.map { "Welcome to Arc, \($0)" } ?? "Welcome to Arc",
            subtitle: "Here’s your Arc Card. Show it off to the world or keep it to yourself.",
            detail: "And with that, you’re now ready to experience your upgraded internet.",
            accent: Color(scheme == .dark ? theme.tintedLight : theme.shaded),
            buttonTitle: "Get Started", next: model.finish
        )) {
            MemberCardColumn(variation: model.memberCardVariation, randomize: model.randomizeMemberCard)
                .scaleEffect(0.725)
                .frame(width: 174, height: 300)
        }
    }
}

struct PrivacyStep: View {
    @Bindable var model: ImportFlowModel
    let c: ImportColors
    var body: some View {
        ZStack(alignment: .topLeading) {
            TwoLineHeader(title: L10n.tr("Privacy in Cra,\nyou're in control"),
                          subtitle: L10n.tr("Cra works fully signed out. Your spaces, tabs and archive are plain files on your Mac."), c: c)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Self.rows) { view(of: $0) }
                Link(destination: URL(string: SiteLinks.tagged("https://crabrowser.app/privacy", from: .privacy))!) {
                    Text(L10n.tr("\(L10nSlots.at(0)) about what Cra shares and what it never does."), slots: [Text(L10n.tr("Learn more")).underline()])
                        .font(.system(size: 12))
                        .foregroundStyle(c.body)
                }
                .padding(.top, 4)
                .padding(.leading, 2)
            }
            .frame(width: ImportMetrics.columnWidth, alignment: .leading)
            .offset(y: ImportMetrics.listTop)
            PrimaryButton(title: L10n.tr("Continue"), c: c, enabled: true) { model.continueFromPrivacy() }
                .offset(x: -1, y: ImportMetrics.buttonTop)
        }
    }
}

extension PrivacyStep {
    struct Row: Identifiable {
        let id: String
        let symbol: String
        let title: String
        let caption: String
        let isOn: ReferenceWritableKeyPath<ImportFlowModel, Bool>
    }

    static var rows: [Row] {
        [Row(id: "standard", symbol: "hand.raised.fill", title: L10n.tr("Standard ad blocking"),
             caption: L10n.tr("Well-known ads and trackers. Rarely breaks a page."), isOn: \.blocksAdsStandard),
         Row(id: "strict", symbol: "hand.raised.fingers.spread.fill", title: L10n.tr("Strict ad blocking"),
             caption: L10n.tr("Catches more. A page may break now and then."), isOn: \.blocksAdsStrict),
         Row(id: "sharing", symbol: "chart.bar.fill", title: L10n.tr("Help improve Cra by sharing usage stats"),
             caption: L10n.tr("And crash reports. Never the sites you visit."), isOn: \.sharesToImproveCra)]
    }

    private func view(of row: Row) -> some View {
        SelectableRow(c: c, checked: model[keyPath: row.isOn], toggle: { toggle(row) }) {
            RowSymbol(name: row.symbol, c: c)
            RowTitle(title: row.title, caption: row.caption, c: c, captionLines: 2)
        }
    }

    private func toggle(_ row: Row) { model[keyPath: row.isOn].toggle() }

    /// For scenarios: a click on the row named `id` (any other name clicks none), then the rows with a tick (#2694).
    func debugTick(_ id: String) -> String {
        if let row = Self.rows.first(where: { $0.id == id }) { toggle(row) }
        let ticked = Self.rows.filter { model[keyPath: $0.isOn] }.map(\.id)
        return "ticked=\(ticked.isEmpty ? "none" : ticked.joined(separator: ","))"
    }

    /// For scenarios: the width each row wants with its texts on one line, and the rows wider than the column, whose
    /// caption takes a second line.
    var debugRows: String {
        let wants = Self.rows.map { (id: $0.id, width: NSHostingView(rootView: view(of: $0).fixedSize()).fittingSize.width.rounded(.up)) }
        let wraps = wants.filter { $0.width > ImportMetrics.columnWidth }.map(\.id)
        return "column=\(Int(ImportMetrics.columnWidth)) wants=\(wants.map { String(Int($0.width)) }.joined(separator: ","))"
            + " wraps=\(wraps.isEmpty ? "none" : wraps.joined(separator: ","))"
    }
}
