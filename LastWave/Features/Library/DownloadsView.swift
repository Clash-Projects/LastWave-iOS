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
        .navigationTitle("Downloads")
        .navigationBarTitleDisplayMode(.large)
    }

    private func list(_ groups: DownloadGroups) -> some View {
        SongList(tracks: groups.finished, sort: sort) { offsets in
            for index in offsets { services.downloads.remove(groups.finished[index].id) }
        } header: {
            if !groups.finished.isEmpty {
                let size = services.downloads.totalBytes.formatted(.byteCount(style: .file))
                Text("\(songCount(groups.finished.count)) · \(size) used")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .listRowSeparator(.hidden)
            }
            if !groups.active.isEmpty {
                ListHeading("Downloading")
                ForEach(groups.active) { ActiveDownloadRow(item: $0) }
            }
            if !groups.failed.isEmpty {
                ListHeading("Couldn't Download")
                ForEach(groups.failed) { FailedDownloadRow(item: $0) }
            }
            if !groups.finished.isEmpty, !groups.active.isEmpty || !groups.failed.isEmpty {
                ListHeading("Downloaded")
            }
        }
        .toolbar {
            Menu("More", systemImage: "ellipsis") {
                SongSortPicker(sort: $sort, originalName: "Download Order")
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
                    Circle().stroke(.quaternary, lineWidth: 3)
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
            Button("Retry") { services.downloads.download([item.track]) }
                .buttonStyle(.bordered)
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
            Artwork(url: track.artworkURL, side: Metrics.rowArtwork)
            VStack(alignment: .leading, spacing: 2) {
                Text(track.title).lineLimit(1)
                HStack(spacing: 4) {
                    if isError {
                        Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red).accessibilityHidden(true)
                    }
                    Text(status).lineLimit(isError ? nil : 1).monospacedDigit()
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            trailing
        }
        .frame(minHeight: 56)
    }
}
