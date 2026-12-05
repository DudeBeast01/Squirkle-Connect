import Foundation

/// The last song seen, offered again on Home next time the app is opened
struct LastPlayed: Codable, Equatable {
    let songID: String
    let title: String
    let artist: String
    let artworkURL: URL?

    private static let key = "lastPlayed"

    static func load() -> LastPlayed? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(LastPlayed.self, from: data)
    }

    func save() {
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
