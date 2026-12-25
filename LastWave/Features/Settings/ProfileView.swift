import ImageIO
import PhotosUI
import SwiftUI

extension AppServices {
    /// The YouTube account, when the listener wants to be shown by it and is signed in.
    var profileAccount: MusicAccount? { settings.profileSource == .youTube ? accounts.account(for: .youTube) : nil }

    var profileName: String { profileAccount?.name ?? settings.profileName }

    var hasProfile: Bool { profileAccount != nil || !settings.profileName.isEmpty || settings.profilePhoto != nil }
}

/// The listener's photo, or their initials.
struct ProfilePicture: View {
    let side: CGFloat

    @Environment(AppServices.self) private var services
    /// Decoded once for each photo.
    @State private var photo: UIImage?

    var body: some View {
        let account = services.profileAccount
        let data = account == nil ? services.settings.profilePhoto : nil
        ZStack {
            if let url = account?.artworkURL {
                Artwork(url: url, side: side, isCircle: true)
            } else if data != nil, let photo {
                Image(uiImage: photo).resizable().scaledToFill()
            } else {
                QuietField(color: .indigo).overlay {
                    if let initials = Self.initials(of: services.profileName) {
                        Text(initials).font(.system(size: side * 0.38, weight: .bold, design: .rounded))
                    } else {
                        Image(systemName: "person.fill").font(.system(size: side * 0.42))
                    }
                }
            }
        }
        .foregroundStyle(Color.primary)
        .frame(width: side, height: side)
        .clipShape(.circle)
        .onChange(of: data, initial: true) { photo = data.flatMap { UIImage(data: $0) } }
        .accessibilityHidden(true)
    }

    /// "MV" for "Mira Vale"; nil without a letter.
    static func initials(of name: String) -> String? {
        let words = name.split(whereSeparator: \.isWhitespace)
        let letters = [words.first, words.count > 1 ? words.last : nil].compactMap { $0?.first { $0.isLetter || $0.isNumber } }
        return letters.isEmpty ? nil : String(letters).uppercased()
    }
}

/// On top of Settings.
struct ProfileCard: View {
    @Environment(AppServices.self) private var services
    @Environment(Navigator.self) private var navigator

    var body: some View {
        Button { navigator.open(.profile) } label: {
            HStack(spacing: Metrics.gridGap) {
                ProfilePicture(side: 68)
                VStack(alignment: .leading, spacing: 2) {
                    Text(services.profileName.isEmpty ? "Your Profile" : services.profileName).waveFont(.title).lineLimit(2)
                    Text(detail).font(.subheadline).foregroundStyle(Color.waveSecondary)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(Color.waveSecondary).accessibilityHidden(true)
            }
            .waveCard(padding: 16)
        }
        .buttonStyle(WaveCardStyle())
    }

    private var detail: String {
        if services.profileAccount != nil { return "From YouTube Music" }
        return services.hasProfile ? "On this device" : "Add your name and photo"
    }
}

/// Chooses between the YouTube account and a name and photo that stay on this device.
struct ProfileView: View {
    @Environment(AppServices.self) private var services
    @State private var picked: PhotosPickerItem?
    @State private var problem: String?

    var body: some View {
        @Bindable var settings = services.settings
        WaveScrollPage {
            VStack(spacing: 12) {
                ProfilePicture(side: 128)
                Text(services.profileName.isEmpty ? "Your Profile" : services.profileName)
                    .waveFont(.display)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
            }
            .frame(maxWidth: .infinity)
            WaveSegments(options: ProfileSource.allCases, selection: $settings.profileSource) { $0 == .youTube ? "YouTube" : "This Device" }
            switch settings.profileSource {
            case .youTube:
                ConnectedGroup(footer: "Shows the name and photo of your YouTube account.") {
                    RouteRow(title: "Account", value: services.profileAccount?.name ?? "Sign In", route: .accounts)
                }
            case .device:
                ConnectedGroup(footer: problem ?? "Your name and photo stay on this device. No account needed.") {
                    TextField("Name", text: $settings.profileName)
                        .textContentType(.name)
                        .submitLabel(.done)
                        .frame(minHeight: Metrics.minTapTarget)
                    PhotosPicker(selection: $picked, matching: .images) {
                        ValueRow(title: settings.profilePhoto == nil ? "Choose Photo" : "Change Photo") {
                            Image(systemName: "photo").foregroundStyle(Color.waveSecondary).accessibilityHidden(true)
                        }
                    }
                    .buttonStyle(.plain)
                    if settings.profilePhoto != nil {
                        Button("Remove Photo", role: .destructive) { settings.profilePhoto = nil }
                            .frame(minHeight: Metrics.minTapTarget)
                    }
                }
            }
        }
        .navigationTitle("Profile")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: picked) {
            guard let picked else { return }
            problem = nil
            let data = try? await picked.loadTransferable(type: Data.self)
            let photo = await Task.detached { data.flatMap(ProfilePhoto.shrink) }.value
            guard !Task.isCancelled else { return }
            if let photo { settings.profilePhoto = photo } else { problem = "That photo couldn't be opened. Try another one." }
            self.picked = nil
        }
    }
}

enum ProfilePhoto {
    /// A JPEG of at most 512 pixels a side, small enough to keep with the settings, and without the photo's place and date.
    static func shrink(_ data: Data) -> Data? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 512,
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image).jpegData(compressionQuality: 0.85)
    }
}
