import Foundation

/// The last song seen, offered again on Home next time the app is opened
struct LastPlayed: Codable, Equatable {
    let songID: String
    let title: String
    let artist: String
    let artworkURL: URL?
    /// When it was played. Older saved entries have none.
    var playedAt: Date? = nil

    private static let key = "lastPlayed"

    private static let historyKey = "listeningHistory"

    static func history() -> [LastPlayed] {
        guard let data = UserDefaults.standard.data(forKey: historyKey) else { return [] }
        return (try? JSONDecoder().decode([LastPlayed].self, from: data)) ?? []
    }

    static func clearHistory() {
        UserDefaults.standard.removeObject(forKey: historyKey)
    }

    /// Keeps the 50 most recent songs, each listed once
    private func addToHistory() {
        var songs = Self.history()
        guard songs.first?.songID != songID else { return }
        songs.removeAll { $0.songID == songID }
        var entry = self
        entry.playedAt = Date()
        songs.insert(entry, at: 0)
        if let data = try? JSONEncoder().encode(Array(songs.prefix(50))) {
            UserDefaults.standard.set(data, forKey: Self.historyKey)
        }
    }

    static func load() -> LastPlayed? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(LastPlayed.self, from: data)
    }

    func save() {
        addToHistory()
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }

    @MainActor
    func play(on device: Device) async -> Bool {
        let path: String
        if songID.hasPrefix("i.") {
            path = "/v1/me/library/songs/\(songID)"
        } else {
            let reply = (try? await device.runAppleMusicAPI(path: "/v1/me/storefront?limit=1")) as? [[String: Any]]
            path = "/v1/catalog/\(reply?.first?["id"] as? String ?? "us")/songs/\(songID)"
        }

        do {
            let endpoint = device.useV2 ? "playback/play-href" : "playback/play-item-href"
            _ = try await device.sendRequest(endpoint: endpoint, method: "POST", body: ["href": path])
            return true
        } catch {
            return false
        }
    }
}
