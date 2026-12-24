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
                    Button("Add Addon") { isAdding = true }.buttonStyle(.bordered)
                }
            } else {
                List {
                    Section {
                        ForEach(addons) { AddonRow(addon: $0) }
                            .onDelete { offsets in
                                for index in offsets { services.addons.remove(addons[index].id) }
                            }
                            .onMove { source, destination in
                                services.addons.move(fromOffsets: source, toOffset: destination)
                                moves += 1
                            }
                    } footer: {
                        Text("LastWave asks addons from top to bottom and plays the first match. Tap Edit to change the order.")
                    }
                }
            }
        }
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
                Text(addon.name)
                if addon.host != addon.name {
                    Text(addon.host).font(.footnote).foregroundStyle(.secondary)
                }
                status.font(.footnote)
            }
        }
        .task(id: addon.isEnabled) {
            if addon.isEnabled { await services.addons.checkHealth(of: addon.id) }
        }
    }

    private var status: some View {
        let (words, color): (String, Color) = if !addon.isEnabled {
            ("Off", .gray)
        } else {
            switch services.addons.health(of: addon.id) {
            case .unknown: ("Not Checked", .gray)
            case .checking: ("Checking…", .orange)
            case .ok: ("Working", .green)
            case .failed(let reason): (hidingAddresses(in: reason), .red)
            }
        }
        return HStack(alignment: .firstTextBaseline, spacing: 4) {
            Image(systemName: "circle.fill").imageScale(.small).font(.caption2).foregroundStyle(color).accessibilityHidden(true)
            Text(words).foregroundStyle(.secondary)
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
            Form {
                Section {
                    HStack {
                        TextField("Addon Address", text: $address, prompt: Text("https://"))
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
                    }
                } footer: {
                    if let problem {
                        Label {
                            Text(problem).foregroundStyle(.primary)
                        } icon: {
                            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red)
                        }
                    } else {
                        Text("Paste the address you were given. Keep it private: it may be yours alone.")
                    }
                }
            }
            .disabled(installation != nil)
            .navigationTitle("Add Addon")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if installation == nil {
                        Button("Add", action: install).disabled(isBlank)
                    } else {
                        ProgressView()
                    }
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
