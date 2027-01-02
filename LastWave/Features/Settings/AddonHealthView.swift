import SwiftUI

/// Per-addon manifest ping: latency, status, and the last error, on demand.
struct AddonHealthView: View {
    @Environment(AppServices.self) private var services
    @State private var isTestingAll = false

    var body: some View {
        let addons = services.addons.addons
        Group {
            if addons.isEmpty {
                ContentUnavailableView(
                    "No Addons", systemImage: "puzzlepiece.extension",
                    description: Text("Install an addon first, then test it here.")
                )
            } else {
                List {
                    ForEach(Array(addons.enumerated()), id: \.element.id) { index, addon in
                        AddonHealthRow(addon: addon).cardRow(index: index, count: addons.count)
                    }
                    Text("Each test asks the addon for its manifest and times the answer. Addresses are never shown in errors.")
                        .font(.footnote)
                        .foregroundStyle(Color.waveSecondary)
                        .padding(.top, 12)
                        .openRow()
                }
                .contentMargins(.top, 12, for: .scrollContent)
                .waveList()
            }
        }
        .wavePage()
        .navigationTitle("Addon Health")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !addons.isEmpty {
                Button(isTestingAll ? "Testing…" : "Test All", systemImage: "waveform.path.ecg") {
                    isTestingAll = true
                    Task {
                        for addon in addons { await services.addons.checkHealth(of: addon.id) }
                        isTestingAll = false
                    }
                }
                .disabled(isTestingAll)
            }
        }
        .task {
            for addon in services.addons.addons where addon.isEnabled {
                await services.addons.checkHealth(of: addon.id)
            }
        }
    }
}

private struct AddonHealthRow: View {
    let addon: InstalledAddon
    @Environment(AppServices.self) private var services
    @State private var isTesting = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(tint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(addon.name)
                Text(detail).font(.footnote).foregroundStyle(Color.waveSecondary)
                if let check = services.addons.lastCheck(of: addon.id) {
                    Text(checkLine(check)).font(.footnote).foregroundStyle(Color.waveSecondary).monospacedDigit()
                }
            }
            Spacer(minLength: 0)
            Button(isTesting ? "Testing…" : "Test") {
                isTesting = true
                Task {
                    await services.addons.checkHealth(of: addon.id)
                    isTesting = false
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.waveAccent)
            .disabled(isTesting)
            .accessibilityLabel("Test \(addon.name)")
        }
        .padding(.vertical, 8)
    }

    private var health: AddonHealth { services.addons.health(of: addon.id) }

    private var symbol: String {
        if !addon.isEnabled { return "pause.circle" }
        return switch health {
        case .unknown: "questionmark.circle"
        case .checking: "clock"
        case .ok: "checkmark.circle.fill"
        case .failed: "xmark.circle.fill"
        }
    }

    private var tint: Color {
        if !addon.isEnabled { return .gray }
        return switch health {
        case .unknown, .checking: .orange
        case .ok: Color.waveAccent
        case .failed: .red
        }
    }

    private var detail: String {
        if !addon.isEnabled { return "Off · \(addon.host)" }
        return switch health {
        case .unknown: "Not checked yet · \(addon.host)"
        case .checking: "Checking…"
        case .ok(let words): words.isEmpty ? "Working · \(addon.host)" : hidingAddresses(in: words)
        case .failed(let reason): hidingAddresses(in: reason)
        }
    }

    private func checkLine(_ check: AddonCheck) -> String {
        let when = check.checkedAt.formatted(date: .omitted, time: .shortened)
        if let latency = check.latencyMilliseconds {
            return "\(latency.formatted()) ms · checked \(when)"
        }
        return "Checked \(when)"
    }
}
