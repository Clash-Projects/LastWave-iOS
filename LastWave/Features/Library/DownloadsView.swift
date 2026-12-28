import SwiftUI

struct DownloadsView: View {
    @Environment(AppServices.self) private var services
    @State private var sort = SongSort.original
    @State private var isRemovingAll = false

    var body: some View {
        let groups = DownloadGroups(services.downloads.items)
        Group {
            if services.downloads.items.isEmpty {
                ContentUnavailableView(
                    "No Downloads", systemImage: "arrow.down.circle",
                    description: Text("Songs you download play without a connection.")
                )
            } else {
                list(groups)
            }
        }
        .wavePage()
        .task { SmartCache.refresh(services: services) }
        .navigationTitle("Downloads")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func list(_ groups: DownloadGroups) -> some View {
        SongList(tracks: groups.finished, sort: sort) { offsets in
            for index in offsets { services.downloads.remove(groups.finished[index].id) }
        } header: {
            if !groups.finished.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text(services.downloads.totalBytes, format: .byteCount(style: .file)).waveFont(.display)
                    Text("\(songCount(groups.finished.count)) on this device")
                        .font(.subheadline)
                        .foregroundStyle(Color.waveSecondary)
                    if services.settings.smartCacheEnabled {
                        Text("Smart Cache on · limit \(Int64(services.settings.smartCacheCapMB) * 1_000_000, format: .byteCount(style: .file))")
                            .font(.footnote)
                            .foregroundStyle(Color.waveAccent)
                    }
                }
                .accessibilityElement(children: .combine)
                .waveCard()
                .padding(.top, 12)
                .openRow()
            }
            if !groups.active.isEmpty {
                ListHeading("Downloading")
                ForEach(Array(groups.active.enumerated()), id: \.element.id) { index, item in
                    ActiveDownloadRow(item: item).cardRow(index: index, count: groups.active.count)
                }
            }
            if !groups.failed.isEmpty {
                ListHeading("Couldn't Download")
                ForEach(Array(groups.failed.enumerated()), id: \.element.id) { index, item in
                    FailedDownloadRow(item: item).cardRow(index: index, count: groups.failed.count)
                }
            }
            if !groups.finished.isEmpty, !groups.active.isEmpty || !groups.failed.isEmpty {
                ListHeading("Downloaded")
            }
        }
        .toolbar {
            Menu("More", systemImage: "ellipsis") {
                SongSortPicker(sort: $sort, originalName: "Download Order")
                if services.settings.smartCacheEnabled {
                    Button("Refresh Smart Cache", systemImage: "arrow.triangle.2.circlepath") {
                        SmartCache.refresh(services: services)
                    }
                }
                Menu("Share Downloaded File", systemImage: "square.and.arrow.up") {
                    ForEach(groups.finished) { track in
                        if let url = services.downloads.fileURL(for: track.id) {
                            ShareLink(item: url) { Text(track.title) }
                        }
                    }
                }
                Button("Remove All Downloads…", systemImage: "trash", role: .destructive) { isRemovingAll = true }
            }
            .confirmationDialog("Remove all downloads?", isPresented: $isRemovingAll, titleVisibility: .visible) {
                Button("Remove All", role: .destructive) { services.downloads.removeAll() }
            } message: {
                Text("The songs stay in your library, but you'll need a connection to play them.")
            }
        }
    }
}

struct DownloadGroups {
    /// Running and waiting, in the order they were asked for.
    var active: [DownloadItem] = []
    var failed: [DownloadItem] = []
    var finished: [Track] = []

    init(_ items: [DownloadItem]) {
        for item in items {
            switch item.state {
            case .queued, .downloading: active.append(item)
            case .failed: failed.append(item)
            case .done: finished.append(item.track)
            }
        }
    }
}

private struct ActiveDownloadRow: View {
    let item: DownloadItem
    @Environment(AppServices.self) private var services

    private var progress: Double? {
        if case .downloading(let value) = item.state { value } else { nil }
    }

    var body: some View {
        let status = progress?.formatted(.percent.precision(.fractionLength(0))) ?? "Waiting"
        DownloadRow(track: item.track, status: status) {
            Button { services.downloads.remove(item.id) } label: {
                ZStack {
                    Circle().stroke(Color.waveControl, lineWidth: 3)
                    Circle()
                        .trim(from: 0, to: progress ?? 0)
                        .stroke(.tint, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.smooth, value: progress)
                    Image(systemName: "stop.fill").imageScale(.small).font(.caption).foregroundStyle(.tint)
                }
                .frame(width: 28, height: 28)
                .frame(width: Metrics.minTapTarget, height: Metrics.minTapTarget)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .padding(.trailing, -8)
            .accessibilityLabel("Cancel download of \(item.track.title)")
            .accessibilityValue(status)
        }
    }
}

private struct FailedDownloadRow: View {
    let item: DownloadItem
    @Environment(AppServices.self) private var services

    private var reason: String {
        if case .failed(let message) = item.state { message } else { "" }
    }

    var body: some View {
        DownloadRow(track: item.track, status: reason, isError: true) {
            Button { services.downloads.download([item.track]) } label: { Text("Retry").waveChip() }
                .buttonStyle(.plain)
                .accessibilityLabel("Retry \(item.track.title)")
        }
        .swipeActions {
            Button("Remove", systemImage: "trash", role: .destructive) { services.downloads.remove(item.id) }
        }
    }
}

private struct DownloadRow<Trailing: View>: View {
    let track: Track
    let status: String
    var isError = false
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            Artwork(track: track, side: Metrics.rowArtwork)
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title).lineLimit(1)
                HStack(spacing: 4) {
                    if isError {
                        Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red).accessibilityHidden(true)
                    }
                    Text(status).lineLimit(isError ? nil : 1).monospacedDigit()
                }
                .font(.subheadline)
                .foregroundStyle(Color.waveSecondary)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            trailing
        }
        .frame(minHeight: 56)
    }
}
