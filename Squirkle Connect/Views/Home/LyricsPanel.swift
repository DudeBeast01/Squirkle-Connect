import SwiftUI

/// Lyrics for the current song, shown beside the app on iPad
struct LyricsPanel: View {
    let device: Device

    @State private var track: Track?
    @State private var time: Double = 0
    @State private var isPlaying: Bool = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if track != nil {
                LyricsView(device: device, currentTrack: $track, currentTime: $time, isPlaying: isPlaying)
            } else {
                ContentUnavailableView("Nothing Playing", systemImage: "quote.bubble")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black)
        .environment(\.colorScheme, .dark)
        // Ask Cider every couple of seconds. The lyrics keep their own time in between.
        .task {
            while !Task.isCancelled {
                if scenePhase == .active { await refresh() }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    @MainActor
    private func refresh() async {
        guard let reply = (try? await device.sendRequest(endpoint: "playback/now-playing")) as? [String: Any] else { return }
        let info = reply["info"] as? [String: Any] ?? reply
        guard let title = info["name"] as? String else {
            track = nil
            return
        }

        let params = info["playParams"] as? [String: Any]
        let id = params?["id"] as? String ?? title
        if track?.id != id || track?.title != title {
            track = Track(
                id: id,
                catalogId: params?["catalogId"] as? String ?? id,
                title: title,
                artist: info["artistName"] as? String ?? "",
                album: info["albumName"] as? String ?? "",
                artwork: "",
                duration: ((info["durationInMillis"] as? NSNumber)?.doubleValue ?? 0) / 1000
            )
        }
        if let position = (info["currentPlaybackTime"] as? NSNumber)?.doubleValue {
            time = position
        }

        let state = (try? await device.sendRequest(endpoint: device.useV2 ? "playback/state" : "playback/is-playing")) as? [String: Any]
        isPlaying = device.useV2
            ? state?["state"] as? String == "playing"
            : (state?["is_playing"] as? NSNumber)?.boolValue ?? false
    }
}
