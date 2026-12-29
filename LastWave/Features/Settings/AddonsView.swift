import SwiftUI

struct AddonsView: View {
    @Environment(AppServices.self) private var services
    @State private var isAdding = false
    @State private var installs = 0
    @State private var moves = 0

    var body: some View {
        let addons = services.addons.addons
        Group {
            if addons.isEmpty {
                ContentUnavailableView {
                    Label("No Addons", systemImage: "puzzlepiece.extension")
                } description: {
                    Text("Addons find songs in other places, often in better quality.")
                } actions: {
                    Button("Add Addon") { isAdding = true }.prominentAction()
                }
            } else {
                List {
                    Section {
                    HStack(spacing: 14) {
                        Image(systemName: "puzzlepiece.extension").foregroundStyle(.white).frame(width: 44, height: 44).background(Color.waveAccent, in: RoundedRectangle(cornerRadius: 12))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Your addons").fontWeight(.semibold)
                            Text("\(addons.count) installed - asked top to bottom, first match plays").font(.footnote).foregroundStyle(Color.waveSecondary)
                        }
                    }.padding(.vertical, 10).cardRow(index: 0, count: 1)
                    NavigationLink { AddonHealthView() } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "waveform.path.ecg").foregroundStyle(Color.waveAccent).frame(width: 40, height: 40).background(Color.waveAccent.opacity(0.15), in: Circle())
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Addon Health").fontWeight(.semibold)
                                Text("Manifest ping, latency and last error").font(.footnote).foregroundStyle(Color.waveSecondary)
                            }
                        }.frame(minHeight: 56).padding(.vertical, 6)
                    }.cardRow(index: 0, count: 1)
                    }
                    Section {
                    ForEach(Array(addons.enumerated()), id: \.element.id) { index, addon in
                        AddonRow(addon: addon).cardRow(index: index, count: addons.count)
                    }
                    .onDelete { offsets in
                        for index in offsets { services.addons.remove(addons[index].id) }
                    }
                    .onMove { source, destination in
                        services.addons.move(fromOffsets: source, toOffset: destination)
                        moves += 1
                    }
                    Text("LastWave asks addons from top to bottom and plays the first match. Tap Edit to change the order.")
                        .font(.footnote)
                        .foregroundStyle(Color.waveSecondary)
                        .padding(.top, 12)
                        .openRow()
                    }
                }
                .listSectionSpacing(16)
                .contentMargins(.top, 12, for: .scrollContent)
                .waveList()
            }
        }
        .wavePage()
        .navigationTitle("Addons")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if !addons.isEmpty { EditButton() }
                Button("Add Addon", systemImage: "plus") { isAdding = true }
            }
        }
        .sheet(isPresented: $isAdding) {
            AddAddonView { installs += 1 }
        }
        .sensoryFeedback(.success, trigger: installs)
        .sensoryFeedback(.selection, trigger: moves)
    }
}

private struct AddonRow: View {
    let addon: InstalledAddon
    @Environment(AppServices.self) private var services

    var body: some View {
        let isEnabled = Binding { addon.isEnabled } set: { services.addons.setEnabled(addon.id, $0) }
        Toggle(isOn: isEnabled) {
            VStack(alignment: .leading, spacing: 2) {
                Text(addon.name).fontWeight(.semibold)
                if addon.host != addon.name {
                    Text(addon.host).font(.footnote).foregroundStyle(Color.waveSecondary)
                }
                status.font(.footnote)
            }
            .padding(.vertical, 8)
        }
        .tint(Color(.systemGreen))
        .task(id: addon.isEnabled) {
            if addon.isEnabled { await services.addons.checkHealth(of: addon.id) }
        }
    }

    private var status: some View {
        let (words, symbol, color): (String, String, Color) = if !addon.isEnabled {
            ("Off", "pause.circle", .gray)
        } else {
            switch services.addons.health(of: addon.id) {
            case .unknown: ("Not Checked", "questionmark.circle", .gray)
            case .checking: ("Checking…", "clock", .orange)
            case .ok: ("Working", "checkmark.circle.fill", Color.waveAccent)
            case .failed(let reason): (hidingAddresses(in: reason), "xmark.circle.fill", .red)
            }
        }
        return HStack(alignment: .firstTextBaseline, spacing: 4) {
            Image(systemName: symbol).foregroundStyle(color).accessibilityHidden(true)
            Text(words).foregroundStyle(Color.waveSecondary)
        }
    }
}

struct AddAddonView: View {
    let onInstalled: () -> Void

    @Environment(AppServices.self) private var services
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var problem: String?
    @State private var installation: Task<Void, Never>?
    @FocusState private var isFocused: Bool

    private var isBlank: Bool { address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        NavigationStack {
            WaveScrollPage {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        TextField("Addon Address", text: $address, prompt: .hint("https://"))
                            .keyboardType(.URL)
                            .textContentType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.done)
                            .focused($isFocused)
                            .onSubmit(install)
                        PasteButton(payloadType: String.self) { @Sendable strings in
                            Task { @MainActor in address = strings.first ?? address }
                        }
                        .labelStyle(.iconOnly)
                        .buttonBorderShape(.capsule)
                        // The system draws its label white, which the light accent of dark mode would hide.
                        .tint(Color(.darkGray))
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 60)
                    .connectedRow(index: 0, count: 1)
                    if let problem {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red).accessibilityHidden(true)
                            Text(problem)
                        }
                        .font(.footnote)
                    } else {
                        Text("Paste the address you were given. Keep it private: it may be yours alone.")
                            .font(.footnote)
                            .foregroundStyle(Color.waveSecondary)
                    }
                }
                Button(action: install) {
                    if installation == nil { Text("Add Addon") } else { ProgressView().tint(Color.waveOnAccent) }
                }
                .buttonStyle(WavePillStyle(fillsWidth: true))
                .disabled(isBlank)
            }
            .disabled(installation != nil)
            .navigationTitle("Add Addon")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear { isFocused = true }
        .onChange(of: address) { problem = nil }
        .onDisappear { installation?.cancel() }
    }

    private func install() {
        guard !isBlank, installation == nil else { return }
        problem = nil
        installation = Task {
            do {
                try await services.addons.install(from: address)
                onInstalled()
                dismiss()
            } catch {
                if !Task.isCancelled {
                    problem = hidingAddresses(in: error.localizedDescription, typed: address)
                    isFocused = true
                }
            }
            installation = nil
        }
    }
}

/// An address can hold a personal token, so messages are cleaned before they are shown.
func hidingAddresses(in message: String, typed: String = "") -> String {
    let typed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
    return (typed.isEmpty ? message : message.replacingOccurrences(of: typed, with: "that address"))
        .replacing(/[A-Za-z][A-Za-z0-9+.\-]*:\/\/\S+/, with: "that address")
}
