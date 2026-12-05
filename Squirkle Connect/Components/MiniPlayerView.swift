import SwiftUI
import Combine

/// What the mini player shows. Kept outside the view, as iOS rebuilds the view
/// when it moves between its full and compact places around the tab bar.
@MainActor
final class MiniPlayerModel: ObservableObject {
    @Published private(set) var track: MiniTrack?
    @Published private(set) var isPlaying: Bool = false
    @Published private(set) var isBusy: Bool = false

    private var deviceID: UUID?

    func refresh(_ device: Device) async {
        if deviceID != device.id {
            deviceID = device.id
            track = nil
            isPlaying = false
        }
        guard device.isActive else {
            if track != nil { track = nil }
            return
        }

        var newTrack = track
        var playing = isPlaying

        if let data = try? await device.sendRequest(endpoint: "playback/now-playing"),
           let dict = data as? [String: Any] {
            // v1 nests the track under "info"; v2 returns it directly
            newTrack = MiniTrack(info: dict["info"] as? [String: Any] ?? dict) ?? newTrack
        }

        if device.useV2 {
            // v2 has no playback/is-playing; the state endpoint is the equivalent
            if let result = try? await device.sendRequest(endpoint: "playback/state"),
               let state = (result as? [String: Any])?["state"] as? String {
                playing = state == "playing"
            }
        } else if let result = try? await device.sendRequest(endpoint: "playback/is-playing"),
                  let state = (result as? [String: Any])?["is_playing"] as? Int {
            playing = state == 1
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
        if isPlaying != playing { isPlaying = playing }
    }

    func togglePlay(_ device: Device) async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }

        // Show the change straight away; the refresh corrects it if Cider refused
        isPlaying.toggle()
        let path = device.useV2 ? "playback/toggle" : "playback/playpause"
        _ = try? await device.sendRequest(endpoint: path, method: "POST")
        try? await Task.sleep(for: .milliseconds(300))
        await refresh(device)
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
        try? await Task.sleep(for: .milliseconds(300))
        await refresh(device)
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
