import SwiftUI

/// Listening together: starting or joining a room, and the room itself.
struct JamView: View {
    @Environment(AppServices.self) private var services

    var body: some View {
        WaveScrollPage {
            if let room = services.jam.room { JamRoomView(room: room) } else { JamEntrance() }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(services.jam.room.map { $0.name.isEmpty ? "Room \($0.code)" : $0.name } ?? "Jam")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct JamEntrance: View {
    @Environment(AppServices.self) private var services
    @Environment(Navigator.self) private var navigator
    @State private var code = ""
    @State private var isOpen = true
    @State private var listeners: [String: Int] = [:]

    private var isJoining: Bool { services.jam.state == .joining }

    var body: some View {
        @Bindable var settings = services.settings
        let jam = services.jam
        Text("Hear the same music at the same time as your friends, on iPhone and Android.").foregroundStyle(Color.waveSecondary)
        if case .failed(let problem) = jam.state { ProblemLabel(problem) }
        ConnectedGroup(title: "Your Name", footer: "Everybody in the room sees it.") {
            TextField("Name", text: $settings.jamName).textContentType(.nickname).autocorrectionDisabled().frame(minHeight: Metrics.minTapTarget)
        }
        ConnectedGroup(title: "Start a Room") {
            Toggle("Everyone can choose the music", isOn: $isOpen).waveToggle()
            Button("Start", systemImage: "person.2.wave.2.fill") { jam.start(as: settings.jamName, isOpen: isOpen) }
                .buttonStyle(WavePillStyle(fillsWidth: true))
                .padding(.vertical, 8)
        }
        .disabled(isJoining)
        ConnectedGroup(title: "Join a Room") {
            TextField("Code or invitation link", text: $code, prompt: .hint("Code or invitation link"))
                .autocorrectionDisabled()
                .textInputAutocapitalization(.characters)
                .submitLabel(.join)
                .onSubmit(join)
                .frame(minHeight: Metrics.minTapTarget)
            Button("Join", action: join)
                .buttonStyle(WavePillStyle(isProminent: false, fillsWidth: true))
                .padding(.vertical, 8)
                .disabled(JamLink.code(in: code).isEmpty)
        }
        .disabled(isJoining)
        ConnectedGroup(title: "Always On", footer: "Public rooms that anyone can join.") {
            ForEach(JamStation.all) { station in
                Button { jam.join(station.id, as: settings.jamName) } label: {
                    ValueRow(title: station.title) {
                        if let count = listeners[station.id] { Text("\(count) listening").foregroundStyle(Color.waveSecondary) }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .disabled(isJoining)
        .task { listeners = await jam.listeners() }
        .onChange(of: navigator.jamCode, initial: true) { _, invited in
            guard !invited.isEmpty else { return }
            code = invited
            navigator.jamCode = ""
        }
        if isJoining {
            HStack(spacing: 12) {
                ProgressView()
                Text("Connecting")
                Spacer(minLength: 0)
                Button("Cancel") { jam.leave() }.secondaryAction()
            }
        }
    }

    private func join() { services.jam.join(code, as: services.settings.jamName) }
}

private struct JamRoomView: View {
    let room: JamRoom

    @Environment(AppServices.self) private var services

    var body: some View {
        let jam = services.jam
        if let notice = jam.notice { ProblemLabel(notice) }
        header
        if let track = services.player.current {
            ConnectedGroup(title: "Playing", footer: room.canControl ? nil : "The host chooses the music.") {
                HStack(spacing: 12) {
                    Artwork(url: track.artworkURL, side: Metrics.rowArtwork)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title).font(.body.weight(.medium)).lineLimit(1)
                        Text(track.artistLine).font(.subheadline).foregroundStyle(Color.waveSecondary).lineLimit(1)
                    }
                }
            }
        }
        if !room.isMainHost, !room.upNext.isEmpty {
            ConnectedGroup(title: "Up Next") {
                ForEach(Array(room.upNext.enumerated()), id: \.offset) { _, song in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.title).lineLimit(1)
                        Text(song.artist).font(.subheadline).foregroundStyle(Color.waveSecondary).lineLimit(1)
                    }
                }
            }
        }
        JamChat(room: room)
        ConnectedGroup(title: "In the Room") {
            ForEach(room.members) { member in
                ValueRow(title: member.id == room.userID ? "\(member.name) (you)" : member.name) { role(of: member) }
            }
        }
        if room.isHost, !room.isStation {
            ConnectedGroup {
                Toggle("Everyone can choose the music", isOn: Binding { room.isOpen } set: { jam.setOpen($0) }).waveToggle()
            }
        }
        Button("Leave Room", role: .destructive) { jam.leave() }.secondaryAction().frame(maxWidth: .infinity)
    }

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(room.code).waveFont(.display).textSelection(.enabled)
                Text(room.members.count == 1 ? "1 person" : "\(room.members.count) people").foregroundStyle(Color.waveSecondary)
            }
            Spacer(minLength: 0)
            if let link = JamLink.invitation(to: room.code) {
                ShareLink(item: link) { Label("Invite", systemImage: "square.and.arrow.up") }.prominentAction()
            }
        }
        .waveCard()
    }

    @ViewBuilder
    private func role(of member: JamMember) -> some View {
        let isCohost = member.id == room.cohostID
        if member.id == room.hostID {
            Text("Host").foregroundStyle(Color.waveSecondary)
        } else if room.isMainHost, !room.isStation {
            Button(isCohost ? "Remove Co-Host" : "Make Co-Host") { services.jam.setCohost(member.id, !isCohost) }
                .waveChip(isOn: isCohost)
                .buttonStyle(.plain)
        } else if isCohost {
            Text("Co-host").foregroundStyle(Color.waveSecondary)
        }
    }
}

private struct JamChat: View {
    let room: JamRoom

    @Environment(AppServices.self) private var services
    @State private var text = ""
    @State private var answered: JamMessage?

    private var isEmpty: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            WaveSectionTitle("Chat")
            // The page scrolls, so the chat shows only what is recent.
            ForEach(services.jam.messages.suffix(20)) { bubble($0) }
            if let answered {
                HStack {
                    Text("Replying to \(answered.sender)").font(.footnote).foregroundStyle(Color.waveSecondary)
                    Spacer(minLength: 0)
                    Button("Cancel") { self.answered = nil }.font(.footnote)
                }
            }
            HStack(spacing: 8) {
                TextField("Message", text: $text, prompt: .hint("Message")).submitLabel(.send).onSubmit(send)
                Button("Send", systemImage: "arrow.up", action: send).buttonStyle(WaveCircleStyle(isProminent: !isEmpty)).disabled(isEmpty)
            }
            .padding(.leading, 16)
            .padding(.trailing, 8)
            .frame(minHeight: 60)
            .connectedRow(index: 0, count: 1)
        }
    }

    private func bubble(_ message: JamMessage) -> some View {
        let isMine = message.senderID == room.userID
        return VStack(alignment: .leading, spacing: 4) {
            if !isMine { Text(message.sender).waveFont(.label).foregroundStyle(Color.waveSecondary) }
            if let quote = message.quote { Text(quote).font(.footnote).lineLimit(2).opacity(0.7) }
            Text(message.text)
        }
        .foregroundStyle(isMine ? Color.waveOnAccent : Color.primary)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(isMine ? Color.waveAccent : Color.waveCard, in: .rect(cornerRadius: 20, style: .continuous))
        .contextMenu {
            Button("Reply", systemImage: "arrowshape.turn.up.left") { answered = message }
            Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = message.text }
        }
        .frame(maxWidth: .infinity, alignment: isMine ? .trailing : .leading)
        .accessibilityElement(children: .combine)
    }

    private func send() {
        services.jam.send(text, replyingTo: answered?.id)
        text = ""
        answered = nil
    }
}
