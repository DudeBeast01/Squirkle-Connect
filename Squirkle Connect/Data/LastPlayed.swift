import Foundation
import WidgetKit

/// The last song seen, offered again on Home next time the app is opened
struct LastPlayed: Codable, Equatable {
    let songID: String
    let title: String
    let artist: String
    let artworkURL: URL?

    private static let key = "lastPlayed"

    private static let historyKey = "listeningHistory"

    static func history() -> [LastPlayed] {
        guard let data = UserDefaults.standard.data(forKey: historyKey) else { return [] }
        return (try? JSONDecoder().decode([LastPlayed].self, from: data)) ?? []
    }

    static func clearHistory() {
        UserDefaults.standard.removeObject(forKey: historyKey)
        UserDefaults.main.removeObject(forKey: historyKey)
        WidgetCenter.shared.reloadTimelines(ofKind: widgetKind)
    }

    /// Widget kind that reads the shared history
    private static let widgetKind = "com.dudebeast01.squirkleconnect.RecentlyPlayedWidget"

    /// Keeps the app and the widget extension's shared copy in step
    private static func saveHistory(_ data: Data) {
        UserDefaults.standard.set(data, forKey: historyKey)
        UserDefaults.main.set(data, forKey: historyKey)
        WidgetCenter.shared.reloadTimelines(ofKind: widgetKind)
    }

    /// Keeps the 50 most recent songs, each listed once
    private func addToHistory() {
        var songs = Self.history()
        guard songs.first?.songID != songID else { return }
        songs.removeAll { $0.songID == songID }
        songs.insert(self, at: 0)
        if let data = try? JSONEncoder().encode(Array(songs.prefix(50))) {
            Self.saveHistory(data)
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
