import SwiftUI

/// What is actually playing, beside what was asked for. Only values the stream
/// itself reported are shown; nothing is guessed.
struct QualityPassportView: View {
    @Environment(AppServices.self) private var services
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            WaveScrollPage {
                if let quality = services.player.streamQuality {
                    VStack(alignment: .leading, spacing: 12) {
                        header(quality)
                        rows(quality)
                        Text("Delivered values come from the stream itself. If an addon cannot give the quality you asked for, LastWave plays the best it offered and says so here.")
                            .font(.footnote)
                            .foregroundStyle(Color.waveSecondary)
                    }
                } else {
                    ContentUnavailableView(
                        "Nothing Playing", systemImage: "waveform",
                        description: Text("Play a song and its quality passport appears here.")
                    )
                }
            }
            .navigationTitle("Quality Passport")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func header(_ quality: StreamQuality) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(quality.badge, systemImage: quality.isLossless ? "checkmark.seal.fill" : "waveform")
                .waveFont(.section)
                .foregroundStyle(Color.waveAccent)
            if let track = services.player.current {
                Text(track.title).font(.headline).lineLimit(1)
                Text(track.artistLine).font(.subheadline).foregroundStyle(Color.waveSecondary).lineLimit(1)
            }
            Text(verdict(quality)).font(.subheadline)
        }
        .waveCard()
    }

    private func rows(_ quality: StreamQuality) -> some View {
        ConnectedGroup(title: "Delivered") {
            ValueRow(title: "Codec") { value(quality.codec == .unknown ? "Unknown" : quality.codec.rawValue.uppercased()) }
            ValueRow(title: "Format") { value(quality.detail) }
            if let sampleRate = quality.sampleRate {
                ValueRow(title: "Sample Rate") { value("\(Int(sampleRate).formatted()) Hz") }
            }
            if let bitDepth = quality.bitDepth {
                ValueRow(title: "Bit Depth") { value("\(bitDepth)-bit") }
            }
            if let bitrate = quality.bitrate {
                ValueRow(title: "Bitrate") { value("\(bitrate / 1000) kbps") }
            }
            ValueRow(title: "Lossless") { value(quality.isLossless ? "Yes" : "No") }
            if quality.isAtmos {
                ValueRow(title: "Spatial") { value("Dolby Atmos") }
            }
            if let provider = services.player.streamProvider {
                ValueRow(title: "Source") { value(provider) }
            }
            ValueRow(title: "Asked For (Wi-Fi)") { value(services.settings.wifiQuality.title) }
            ValueRow(title: "Asked For (Cellular)") { value(services.settings.cellularQuality.title) }
        }
    }

    private func value(_ text: String) -> some View {
        Text(text).foregroundStyle(Color.waveSecondary).multilineTextAlignment(.trailing)
    }

    /// Compares the delivered badge with the Wi-Fi preference, the usual case;
    /// the rows below show both preferences so nothing is hidden.
    private func verdict(_ quality: StreamQuality) -> String {
        let asked = services.settings.wifiQuality
        let deliveredRank = rank(of: quality)
        let askedRank = switch asked {
        case .low: 0
        case .high: 1
        case .lossless: 2
        case .hiRes, .atmos: 3
        }
        if quality.isAtmos { return "Playing in Dolby Atmos." }
        if deliveredRank >= askedRank { return "You are getting the quality you asked for." }
        return "Below your \(asked.title) setting: the source offered \(quality.badge) for this song."
    }

    private func rank(of quality: StreamQuality) -> Int {
        if quality.isLossless {
            return (quality.bitDepth ?? 16) > 16 || (quality.sampleRate ?? 0) > 48_000 ? 3 : 2
        }
        return quality.codec == .unknown ? 0 : 1
    }
}
