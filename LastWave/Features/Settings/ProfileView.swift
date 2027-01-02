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

/// The listener's page: who they are, how they listen, and the edit
/// controls underneath. Stats come from this device's counted plays.
struct ProfileView: View {
    @Environment(AppServices.self) private var services
    @Environment(\.colorScheme) private var scheme
    @State private var picked: PhotosPickerItem?
    @State private var problem: String?
    @State private var stats: ListeningStats?
    @State private var shareImage: UIImage?

    var body: some View {
        @Bindable var settings = services.settings
        WaveScrollPage {
            hero
            statTiles
            if let stats, stats.total.plays > 0 {
                topArtists(stats)
                topSongs(stats)
                badges(stats)
            } else if stats != nil {
                Text("Play some music and your top artists, songs and badges will appear here.")
                    .font(.subheadline).foregroundStyle(Color.waveSecondary)
                    .waveCard()
            }
            quickLinks
            editSection(settings: settings)
        }
        .navigationTitle("Profile")
        .navigationBarTitleDisplayMode(.inline)
        .task { await loadStats() }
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

    private var displayName: String { services.profileName.isEmpty ? "Your Profile" : services.profileName }

    private var hero: some View {
        VStack(spacing: 10) {
            ProfilePicture(side: 112)
                .overlay { Circle().strokeBorder(.white.opacity(0.35), lineWidth: 1) }
                .shadow(color: .black.opacity(0.25), radius: 16, y: 8)
            Text(displayName)
                .waveFont(.display)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Text(services.profileAccount != nil ? "From YouTube Music" : "On this device")
                .font(.subheadline).foregroundStyle(Color.waveSecondary)
            HStack(spacing: 8) {
                if let stats, stats.currentStreak.days > 0 {
                    Label("\(stats.currentStreak.days)-day streak", systemImage: "flame.fill")
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(Color.waveAccent.opacity(0.16), in: .capsule)
                }
                if let shareImage {
                    let image = Image(uiImage: shareImage)
                    ShareLink(item: image, preview: SharePreview("\(displayName) on LastWave", image: image)) {
                        Label("Share Profile", systemImage: "square.and.arrow.up")
                            .font(.footnote.weight(.semibold))
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(Color.waveControl, in: .capsule)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24).padding(.horizontal, 16)
        .background(
            LinearGradient(colors: [Color.waveAccent.opacity(0.28), Color.waveCard], startPoint: .top, endPoint: .bottom),
            in: .rect(cornerRadius: Metrics.cardRadius, style: .continuous)
        )
    }

    private var statTiles: some View {
        let library = services.library
        let tiles: [(String, String, String)] = [
            ("Plays", stats.map { "\($0.total.plays)" } ?? "–", "play.circle.fill"),
            ("Listening", stats.map { Self.timeText($0.total.time) } ?? "–", "clock.fill"),
            ("Songs", stats.map { "\($0.songCount)" } ?? "–", "music.note"),
            ("Artists", stats.map { "\($0.artistCount)" } ?? "–", "person.2.fill"),
            ("Active Days", stats.map { "\($0.activeDays)" } ?? "–", "calendar"),
            ("Liked", "\(library.liked.count)", "heart.fill"),
        ]
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
            ForEach(tiles, id: \.0) { tile in
                VStack(spacing: 4) {
                    Image(systemName: tile.2).foregroundStyle(Color.waveAccent).accessibilityHidden(true)
                    Text(tile.1).font(.title3.weight(.bold)).lineLimit(1).minimumScaleFactor(0.7)
                    Text(tile.0).font(.caption).foregroundStyle(Color.waveSecondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(Color.waveCard, in: .rect(cornerRadius: Metrics.cardRadius, style: .continuous))
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func topArtists(_ stats: ListeningStats) -> some View {
        let artists = Array((stats.top[.artists] ?? []).prefix(10))
        return Group {
            if !artists.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Top Artists").waveFont(.title)
                    ScrollView(.horizontal) {
                        LazyHStack(alignment: .top, spacing: 16) {
                            ForEach(artists) { artist in
                                VStack(spacing: 6) {
                                    Artwork(url: artist.artworkURL, side: 84, isCircle: true)
                                    Text(artist.title).font(.footnote.weight(.semibold)).lineLimit(1)
                                    Text("\(artist.plays) plays").font(.caption).foregroundStyle(Color.waveSecondary)
                                }
                                .frame(width: 92)
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                }
            }
        }
    }

    private func topSongs(_ stats: ListeningStats) -> some View {
        let songs = Array((stats.top[.songs] ?? []).prefix(5))
        return Group {
            if !songs.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Top Songs").waveFont(.title)
                    ForEach(Array(songs.enumerated()), id: \.element.id) { index, song in
                        Button {
                            if let track = song.track { services.player.play([track], startingAt: 0) }
                        } label: {
                            HStack(spacing: 12) {
                                Text("\(index + 1)").font(.headline.weight(.bold))
                                    .foregroundStyle(Color.waveAccent).frame(width: 24)
                                Artwork(url: song.artworkURL, side: 48)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(song.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                                    if let subtitle = song.subtitle {
                                        Text(subtitle).font(.footnote).foregroundStyle(Color.waveSecondary).lineLimit(1)
                                    }
                                }
                                Spacer(minLength: 0)
                                Text("\(song.plays) plays").font(.footnote).foregroundStyle(Color.waveSecondary)
                                if song.track != nil {
                                    Image(systemName: "play.circle.fill").foregroundStyle(Color.waveAccent)
                                        .accessibilityHidden(true)
                                }
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .disabled(song.track == nil)
                    }
                }
                .waveCard()
            }
        }
    }

    private func badges(_ stats: ListeningStats) -> some View {
        let liked = services.library.liked.count
        let night = stats.busiestHour.map { $0 >= 22 || $0 < 5 } ?? false
        let all: [(String, String, Bool)] = [
            ("First Play", "play.fill", stats.total.plays >= 1),
            ("100 Plays", "bolt.fill", stats.total.plays >= 100),
            ("1,000 Plays", "crown.fill", stats.total.plays >= 1000),
            ("Week Streak", "flame.fill", stats.longestStreak.days >= 7),
            ("Month Streak", "calendar.badge.checkmark", stats.longestStreak.days >= 30),
            ("Night Owl", "moon.stars.fill", night),
            ("Explorer", "safari.fill", stats.artistCount >= 50),
            ("Collector", "heart.fill", liked >= 50),
            ("Marathon", "timer", stats.total.time >= 36_000),
        ]
        return VStack(alignment: .leading, spacing: 12) {
            Text("Badges").waveFont(.title)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                ForEach(all, id: \.0) { badge in
                    VStack(spacing: 6) {
                        Image(systemName: badge.1)
                            .font(.title3)
                            .foregroundStyle(badge.2 ? Color.waveAccent : Color.waveSecondary.opacity(0.5))
                            .accessibilityHidden(true)
                        Text(badge.0).font(.caption.weight(.semibold))
                            .foregroundStyle(badge.2 ? Color.primary : Color.waveSecondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, minHeight: 76)
                    .background(Color.waveCard, in: .rect(cornerRadius: Metrics.cardRadius, style: .continuous))
                    .opacity(badge.2 ? 1 : 0.55)
                    .accessibilityElement(children: .combine)
                    .accessibilityValue(badge.2 ? "Earned" : "Not earned yet")
                }
            }
        }
    }

    private var quickLinks: some View {
        ConnectedGroup(title: "Your Music") {
            RouteRow(title: "Stats and Wrapped", value: "", route: .stats)
            RouteRow(title: "Liked Songs", value: "\(services.library.liked.count)", route: .likedSongs)
            RouteRow(title: "History", value: "\(services.library.history.count)", route: .history)
            RouteRow(title: "Downloads", value: "", route: .downloads)
            RouteRow(title: "Accounts", value: "", route: .accounts)
        }
    }

    @ViewBuilder
    private func editSection(settings: AppSettings) -> some View {
        @Bindable var settings = settings
        VStack(alignment: .leading, spacing: 12) {
            Text("Edit Profile").waveFont(.title)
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
                    PhotosPicker(settings.profilePhoto == nil ? "Choose Photo" : "Change Photo", selection: $picked, matching: .images)
                        .frame(minHeight: Metrics.minTapTarget)
                    if settings.profilePhoto != nil {
                        Button("Remove Photo", role: .destructive) { settings.profilePhoto = nil }
                            .frame(minHeight: Metrics.minTapTarget)
                    }
                }
            }
        }
    }

    private func loadStats() async {
        let now = Date.now
        let since = StatsRange.year.historyStart(now: now, calendar: .current)
        guard let history = try? await services.listens.history(from: .local, since: since, refresh: false) else { return }
        let computed = ListeningStats(history.listens, range: .year, calendar: .current, now: now, since: since)
        guard !Task.isCancelled else { return }
        stats = computed
        drawShareCard(computed)
    }

    private func drawShareCard(_ stats: ListeningStats) {
        let card = ProfileShareCard(
            name: displayName,
            plays: stats.total.plays,
            time: Self.timeText(stats.total.time),
            streak: stats.currentStreak.days,
            topArtist: stats.top[.artists]?.first?.title,
            topSong: stats.top[.songs]?.first?.title
        )
        let renderer = ImageRenderer(content: card.frame(width: 360, height: 360).environment(\.colorScheme, scheme))
        renderer.scale = 3
        shareImage = renderer.uiImage
    }

    static func timeText(_ seconds: TimeInterval) -> String {
        if seconds >= 3600 { return "\(Int(seconds / 3600))h" }
        if seconds >= 60 { return "\(Int(seconds / 60))m" }
        return "\(Int(seconds))s"
    }
}

/// The picture Share Profile sends. Values only, no live services.
private struct ProfileShareCard: View {
    let name: String
    let plays: Int
    let time: String
    let streak: Int
    let topArtist: String?
    let topSong: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                WaveMark().fill(Color.waveOnAccent).frame(width: 22, height: 24)
                    .frame(width: 40, height: 40)
                    .background(Color.waveAccentGradient, in: .rect(cornerRadius: 10, style: .continuous))
                Text("LastWave").font(.title3.weight(.bold))
            }
            Text(name).font(.largeTitle.weight(.bold)).lineLimit(2)
            HStack(spacing: 20) {
                stat("\(plays)", "Plays")
                stat(time, "Listening")
                if streak > 0 { stat("\(streak)", "Day Streak") }
            }
            if let topArtist { labelled("Top Artist", topArtist) }
            if let topSong { labelled("Top Song", topSong) }
            Spacer(minLength: 0)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(LinearGradient(colors: [Color.waveAccent.opacity(0.35), Color.waveBackground], startPoint: .top, endPoint: .bottom))
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.title.weight(.bold))
            Text(label).font(.caption).foregroundStyle(Color.waveSecondary)
        }
    }

    private func labelled(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label.uppercased()).font(.caption.weight(.semibold)).foregroundStyle(Color.waveSecondary)
            Text(value).font(.headline).lineLimit(1)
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
