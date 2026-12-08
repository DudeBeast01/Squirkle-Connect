import SwiftUI
import Combine
import SocketIO

/// A single Socket.IO connection to the active Cider, shared app-wide.
///
/// The full player used to be the only thing listening for `API:Playback`
/// events, so the mini player had to poll over HTTP every few seconds and could
/// show a track change seconds late. This keeps one socket open for the whole
/// app and republishes what Cider pushes, so the mini player updates the moment
/// Cider does — no polling delay on a LAN.
@MainActor
final class PlaybackSocket: ObservableObject {
    static let shared = PlaybackSocket()

    /// The track Cider last reported, or nil when nothing is playing.
    @Published private(set) var track: MiniTrack?
    /// Whether Cider is currently playing.
    @Published private(set) var isPlaying: Bool = false
    /// True while the socket is connected; the UI falls back to polling when not.
    @Published private(set) var isConnected: Bool = false

    private var manager: SocketManager?
    private var socket: SocketIOClient?
    private var deviceID: UUID?
    /// Keeps the play/pause button on what was tapped until Cider agrees
    private let playGuard = PlayStateGuard()

    private init() {}

    /// The play button was just tapped: show `playing` now, and ignore reports
    /// that were already on their way until Cider catches up.
    func expect(playing: Bool) {
        playGuard.expect(playing)
        isPlaying = playing
    }

    /// The tap never reached Cider, so go back to what it was.
    func cancelExpectation(restoring playing: Bool) {
        playGuard.clear()
        isPlaying = playing
    }

    /// Whether a play state read some other way (an HTTP check) is current enough to show.
    func allows(_ reported: Bool) -> Bool {
        playGuard.allows(reported)
    }

    /// Connects to `device`, replacing any previous connection.
    func start(_ device: Device) {
        guard deviceID != device.id || socket == nil else { return }
        stop()

        deviceID = device.id
        track = nil
        isPlaying = false

        let base = device.connectionMethod == .tunnel ? "https://\(device.host)" : "http://\(device.host):10767"
        guard let url = URL(string: base) else { return }

        // No `.compress`: on a LAN the deflate step only adds latency.
        // Reconnect can be turned off in Settings; then the HTTP fallback takes over.
        let autoReconnect = UserDefaults.standard.object(forKey: "autoReconnect") as? Bool ?? true
        let manager = SocketManager(socketURL: url, config: [.log(false), .reconnects(autoReconnect)])
        self.manager = manager
        let socket = manager.defaultSocket
        self.socket = socket

        socket.on(clientEvent: .connect) { [weak self] _, _ in
            Task { @MainActor in self?.isConnected = true }
        }
        socket.on(clientEvent: .disconnect) { [weak self] _, _ in
            Task { @MainActor in self?.isConnected = false }
        }
        socket.on("API:Playback") { [weak self] data, _ in
            guard let playback = data.first as? [String: Any],
                  let type = playback["type"] as? String,
                  let info = playback["data"] as? [String: Any] else { return }
            Task { @MainActor in self?.apply(type: type, info: info) }
        }

        socket.connect()
    }

    func stop() {
        socket?.disconnect()
        socket = nil
        manager = nil
        deviceID = nil
        isConnected = false
        playGuard.clear()
    }

    private func apply(type: String, info: [String: Any]) {
        switch type {
        case "playbackStatus.nowPlayingItemDidChange":
            // A new track: everything about it is in this payload.
            guard let newTrack = MiniTrack(info: info) else { return }
            track = newTrack
            // A new song doesn't change whether Cider is playing. Resetting the
            // button to paused here made it flash play on every skip.
            if !newTrack.songID.isEmpty {
                LastPlayed(songID: newTrack.songID, title: newTrack.title, artist: newTrack.artist, artworkURL: newTrack.artworkURL).save()
            }
        case "playbackStatus.nowPlayingStatusDidChange":
            // Same track, but the favourite flag may have flipped.
            guard var current = track else { return }
            if let fav = (info["inFavorites"] as? NSNumber)?.boolValue {
                current.isFavourite = fav
                track = current
            }
        case "playbackStatus.playbackStateDidChange":
            // Loading, seeking and buffering are passing states: the button stays as it is
            if let state = info["state"] as? String,
               let playing = PlayStateGuard.isPlaying(state: state),
               playGuard.allows(playing) {
                isPlaying = playing
            }
        case "playbackStatus.playbackTimeDidChange":
            if let playing = (info["isPlaying"] as? NSNumber)?.boolValue, playGuard.allows(playing) {
                isPlaying = playing
            }
        default:
            break
        }
    }
}

/// What the mini player shows. Kept outside the view, as iOS rebuilds the view
/// when it moves between its full and compact places around the tab bar.
@MainActor
final class MiniPlayerModel: ObservableObject {
    @Published private(set) var track: MiniTrack?
    @Published private(set) var isPlaying: Bool = false
    @Published private(set) var isBusy: Bool = false

    private var deviceID: UUID?
    private var installed = false
    private var cancellables = Set<AnyCancellable>()

    /// Starts following `device`: live over the shared socket, with HTTP polling
    /// only as a fallback while the socket is down.
    func start(_ device: Device) {
        if deviceID != device.id {
            deviceID = device.id
            track = nil
            isPlaying = false
        }

        PlaybackSocket.shared.start(device)

        // Mirror the socket's published state exactly once.
        guard !installed else { return }
        installed = true

        PlaybackSocket.shared.$track
            .sink { [weak self] newTrack in
                guard let self else { return }
                if self.track != newTrack {
                    self.track = newTrack
                    if let newTrack, !newTrack.songID.isEmpty {
                        LastPlayed(songID: newTrack.songID, title: newTrack.title, artist: newTrack.artist, artworkURL: newTrack.artworkURL).save()
                    }
                }
            }
            .store(in: &cancellables)

        PlaybackSocket.shared.$isPlaying
            .sink { [weak self] playing in
                if self?.isPlaying != playing { self?.isPlaying = playing }
            }
            .store(in: &cancellables)
    }

    /// HTTP fallback used only while the socket is not connected.
    func refresh(_ device: Device) async {
        if deviceID != device.id {
            deviceID = device.id
            track = nil
            isPlaying = false
        }
        guard device.isActive, !PlaybackSocket.shared.isConnected else { return }

        var newTrack = track
        // Stays nil unless Cider actually answered, so a failed check changes nothing
        var reported: Bool?

        // Both requests are independent, so run them together: the fallback
        // then takes one round-trip instead of two.
        let statePath = device.useV2 ? "playback/state" : "playback/is-playing"
        async let nowPlayingReply = device.sendRequest(endpoint: "playback/now-playing")
        async let stateReply = device.sendRequest(endpoint: statePath)

        if let data = try? await nowPlayingReply,
           let dict = data as? [String: Any] {
            // v1 nests the track under "info"; v2 returns it directly
            newTrack = MiniTrack(info: dict["info"] as? [String: Any] ?? dict) ?? newTrack
        }

        if let result = try? await stateReply, let state = result as? [String: Any] {
            if device.useV2 {
                // v2 has no playback/is-playing; the state endpoint is the equivalent
                if let value = state["state"] as? String {
                    reported = PlayStateGuard.isPlaying(state: value)
                }
            } else if let value = (state["is_playing"] as? NSNumber)?.boolValue {
                reported = value
            }
        }

        // The device may have been switched while waiting
        guard deviceID == device.id, !Task.isCancelled else { return }

        // Only publish real changes, so the bar isn't redrawn for nothing
        if track != newTrack {
            track = newTrack
            if let newTrack, !newTrack.songID.isEmpty {
                LastPlayed(songID: newTrack.songID, title: newTrack.title, artist: newTrack.artist, artworkURL: newTrack.artworkURL).save()
            }
        }
        // A check made just after a tap can still see the old state, so it only counts once it is current
        if let reported, PlaybackSocket.shared.allows(reported), isPlaying != reported {
            isPlaying = reported
        }
    }

    func togglePlay(_ device: Device) async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }

        // Show the change straight away and hold it until Cider agrees, so reports
        // that were already on their way can't flip the button back and forth
        let wanted = !isPlaying
        isPlaying = wanted
        PlaybackSocket.shared.expect(playing: wanted)

        let path = device.useV2 ? "playback/toggle" : "playback/playpause"
        do {
            _ = try await device.sendRequest(endpoint: path, method: "POST")
        } catch {
            // Cider never got it, so put the button back
            PlaybackSocket.shared.cancelExpectation(restoring: !wanted)
            isPlaying = !wanted
            return
        }

        if !PlaybackSocket.shared.isConnected {
            // No live updates to confirm it, so check — after giving Cider a moment to change
            try? await Task.sleep(for: .milliseconds(350))
            await refresh(device)
        }
    }

    func toggleFavourite(_ device: Device) async {
        guard var current = track else { return }
        current.isFavourite.toggle()
        track = current

        let path = device.useV2 ? "library/now-playing/rating" : "playback/set-rating"
        do {
            _ = try await device.sendRequest(endpoint: path, method: device.useV2 ? "PUT" : "POST", body: ["rating": current.isFavourite ? 1 : 0])
        } catch {
            // Put the heart back if Cider refused
            if track?.id == current.id { track?.isFavourite.toggle() }
        }
    }

    func previous(_ device: Device) async {
        await skip(device, "playback/previous")
    }

    func next(_ device: Device) async {
        await skip(device, "playback/next")
    }

    private func skip(_ device: Device, _ path: String) async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }

        _ = try? await device.sendRequest(endpoint: path, method: "POST")
        // The socket pushes the new track; poll only if it isn't connected.
        if !PlaybackSocket.shared.isConnected {
            await refresh(device)
        }
    }
}

/// Now-playing bar in the tab bar's Liquid Glass accessory. It sits above the tab bar,
/// and moves in line with it when the tab bar shrinks on scroll.
struct MiniPlayerView: View {
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement

    @ObservedObject var device: Device
    @ObservedObject var model: MiniPlayerModel
    /// Called when the bar is tapped
    let onOpen: () -> Void
    /// Called when the song is held
    let onVolume: () -> Void

    @State private var holds: Int = 0
    @State private var swipes: Int = 0

    private var isInline: Bool { placement == .inline }

    var body: some View {
        HStack(spacing: isInline ? 8 : 12) {
            HStack(spacing: 0) {
                HStack(spacing: isInline ? 8 : 12) {
                    artwork

                    VStack(alignment: .leading, spacing: 1) {
                        Text(model.track?.title ?? "Not Playing")
                            .font(isInline ? .footnote.weight(.semibold) : .subheadline.weight(.semibold))
                        if !isInline {
                            Text(model.track?.artist ?? device.friendlyName)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .lineLimit(1)

                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .onTapGesture(perform: onOpen)
            .onLongPressGesture {
                holds += 1
                onVolume()
            }
            .sensoryFeedback(.impact, trigger: holds)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onOpen() }
            .accessibilityAction(named: "Volume") { onVolume() }
            // Swipe the song left for the next one, right for the previous one
            .highPriorityGesture(
                DragGesture(minimumDistance: 30).onEnded { value in
                    let x = value.translation.width
                    guard device.isActive, abs(x) > abs(value.translation.height) else { return }
                    swipes += 1
                    Task {
                        if x < 0 {
                            await model.next(device)
                        } else {
                            await model.previous(device)
                        }
                    }
                }
            )
            .sensoryFeedback(.impact(weight: .light), trigger: swipes)
            .accessibilityHint("Opens the player")
            .accessibilityAction(named: "Previous track") { Task { await model.previous(device) } }

            if !isInline, let track = model.track {
                Button {
                    Task { await model.toggleFavourite(device) }
                } label: {
                    Image(systemName: track.isFavourite ? "heart.fill" : "heart")
                        .foregroundStyle(track.isFavourite ? Color.pink : Color.primary)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 34, height: 34)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(track.isFavourite ? "Remove Favourite" : "Favourite")
                .disabled(!device.isActive)
            }

            Button {
                Task { await model.togglePlay(device) }
            } label: {
                Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 34, height: 34)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(model.isPlaying ? "Pause" : "Play")
            .disabled(!device.isActive)

            if !isInline {
                Button {
                    Task { await model.next(device) }
                } label: {
                    Image(systemName: "forward.fill")
                        .frame(width: 34, height: 34)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Next track")
                .disabled(!device.isActive)
            }
        }
        .padding(.horizontal, isInline ? 8 : 12)
    }

    private var artwork: some View {
        let side: CGFloat = isInline ? 26 : 32

        return AsyncImage(url: model.track?.artworkURL) { image in
            image
                .resizable()
                .scaledToFill()
        } placeholder: {
            ZStack {
                Color.secondary.opacity(0.2)
                Image(systemName: "music.note")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}

/// The few fields the mini player needs from Cider's now-playing reply
struct MiniTrack: Equatable {
    let id: String
    let title: String
    let artist: String
    let artworkURL: URL?
    let songID: String
    var isFavourite: Bool

    init?(info: [String: Any]) {
        guard let title = info["name"] as? String, !title.isEmpty else { return nil }

        let playParams = info["playParams"] as? [String: Any]
        self.id = playParams?["id"] as? String ?? title
        self.title = title
        self.songID = playParams?["catalogId"] as? String ?? playParams?["id"] as? String ?? ""
        self.isFavourite = (info["inFavorites"] as? NSNumber)?.boolValue ?? false
        self.artist = info["artistName"] as? String ?? ""

        if let artwork = info["artwork"] as? [String: Any],
           let url = artwork["url"] as? String {
            self.artworkURL = URL(string: url
                .replacingOccurrences(of: "{w}", with: "100")
                .replacingOccurrences(of: "{h}", with: "100")
                .replacingOccurrences(of: "{f}", with: "jpg"))
        } else {
            self.artworkURL = nil
        }
    }
}
