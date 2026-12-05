import SwiftUI

/// Long-press menu for a song, album, playlist or station
struct MusicMenu: ViewModifier {
    let device: Device
    /// The item's Apple Music type, e.g. "songs"
    let type: String
    let id: String
    let shareURL: URL?

    @State private var failed: Bool = false
    @State private var added: Int = 0

    /// Stations play on their own and can't be queued
    private var canQueue: Bool {
        ["songs", "albums", "playlists", "library-songs", "library-albums", "library-playlists"].contains(type)
    }

    func body(content: Content) -> some View {
        content
            .contextMenu {
                if canQueue {
                    Button {
                        add(next: true)
                    } label: {
                        Label("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward")
                    }
                    Button {
                        add(next: false)
                    } label: {
                        Label("Play Last", systemImage: "text.line.last.and.arrowtriangle.forward")
                    }
                }
                if let shareURL {
                    ShareLink(item: shareURL) {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                }
            }
            .sensoryFeedback(.success, trigger: added)
            .alert("Couldn't Add to Queue", isPresented: $failed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Cider on \(device.friendlyName) didn't accept that item.")
            }
    }

    private func add(next: Bool) {
        let path = device.useV2
            ? (next ? "queue/add-next" : "queue/add-later")
            : (next ? "playback/play-next" : "playback/play-later")

        Task { @MainActor in
            do {
                _ = try await device.sendRequest(endpoint: path, method: "POST", body: ["type": String(type.dropLast()), "id": id])
                added += 1
            } catch {
                failed = true
            }
        }
    }
}
