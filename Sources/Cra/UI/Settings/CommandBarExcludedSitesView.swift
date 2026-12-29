import SwiftUI

/// The one list of sites excluded from suggestions (Discussion #1550).
struct CommandBarExcludedSitesView: View {
    @Binding var sites: [String]
    @Environment(\.dismiss) private var dismiss
    @State private var input = ""
    @State private var editing: String?
    @State private var error: String?
    @FocusState private var fieldFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tr("Excluded sites")).font(.headline)
                    Text(L10n.tr("Sites and their subdomains stay in your history and can still be opened."))
                        .font(.system(size: Design.TypeSize.caption)).foregroundStyle(.secondary)
                }
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: Design.TypeSize.body, weight: .light))
                        .frame(width: 32, height: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(L10n.tr("Close"))
                .keyboardShortcut(.cancelAction)
            }
            HStack {
                TextField(L10n.tr("Domain or URL"), text: $input).focused($fieldFocused)
                    .onSubmit(save)
                if editing != nil {
                    Button(L10n.tr("Cancel")) { edit(nil) }
                }
                Button(editing == nil ? L10n.tr("Add") : L10n.tr("Save"), action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if let error {
                Text(error).font(.system(size: Design.TypeSize.caption)).foregroundStyle(.secondary)
            }
            Divider()
            ScrollView {
                VStack(spacing: 12) {
                    ForEach(sites, id: \.self) { site in
                        HStack {
                            Text(site).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Button { edit(site) } label: { Image(systemName: "pencil") }
                                .accessibilityLabel(L10n.tr("Edit \(site)"))
                            Button {
                                sites.removeAll { $0 == site }
                                if editing == site { edit(nil) }
                            } label: { Image(systemName: "minus.circle.fill") }
                                .accessibilityLabel(L10n.tr("Remove \(site)"))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 4)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 156)
            .overlay {
                if sites.isEmpty {
                    Text(L10n.tr("No excluded sites.")).foregroundStyle(.secondary)
                        .font(.system(size: Design.TypeSize.caption))
                }
            }
        }
        .padding(24)
        .frame(width: 460)
    }

    private func edit(_ site: String?) {
        editing = site
        input = site ?? ""
        error = nil
        fieldFocused = true
    }

    private func save() {
        guard let domain = CommandBarExclusions.domain(input) else {
            error = L10n.tr("Enter a valid website domain.")
            return
        }
        guard !sites.contains(where: { $0 != editing && CommandBarExclusions.domain($0) == domain }) else {
            error = L10n.tr("This site is already excluded.")
            return
        }
        if let editing, let index = sites.firstIndex(of: editing) {
            sites[index] = domain
        } else {
            sites.append(domain)
        }
        edit(nil)
    }
}
