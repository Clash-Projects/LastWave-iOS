import AVFoundation
import Foundation
import MediaPlayer
import UIKit

/// The equalizer and volume remembered for one pair of headphones,
/// keyed in `AppSettings` by the name iOS gives the output route.
struct DeviceSoundProfile: Codable, Hashable, Sendable {
    /// What the listener calls them; the route name stays the key.
    var displayName: String
    var equalizer: EqualizerSettings
    /// System output volume, 0...1.
    var volume: Double
}

@MainActor
enum HeadphoneProfiles {
    static var currentVolume: Double { Double(AVAudioSession.sharedInstance().outputVolume) }

    /// Applies a saved profile: equalizer now, volume through the system slider.
    static func apply(_ profile: DeviceSoundProfile, to settings: AppSettings) {
        settings.equalizer = profile.equalizer
        setSystemVolume(Float(min(max(profile.volume, 0), 1)))
    }

    /// iOS has no public volume setter; the slider inside `MPVolumeView` is the
    /// supported route. It needs a window, so this is a no-op without one.
    private static func setSystemVolume(_ value: Float) {
        let volumeView = MPVolumeView(frame: CGRect(x: -100, y: -100, width: 1, height: 1))
        volumeView.isHidden = true
        guard let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .flatMap(\.windows)
            .first(where: \.isKeyWindow) ?? UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .flatMap(\.windows)
            .first
        else { return }
        window.addSubview(volumeView)
        // The slider only exists once the view is in a window and laid out.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            if let slider = volumeView.subviews.compactMap({ $0 as? UISlider }).first {
                slider.value = value
                slider.sendActions(for: .valueChanged)
            }
            volumeView.removeFromSuperview()
        }
    }
}
