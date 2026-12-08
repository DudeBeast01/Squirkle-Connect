import Foundation
import UIKit

/// What a widget knows about one Cider at a point in time
struct PlaybackSnapshot {
    var isOnline = false
    var isPlaying = false
    var title: String?
    var artist = ""
    var artwork: Data?
    var duration: Double = 0
    var position: Double = 0
    var volume: Double?
    var fetchedAt: Date = .now

    static let preview = PlaybackSnapshot(isOnline: true, isPlaying: true, title: "Song Title", artist: "Artist", duration: 200, position: 60, volume: 0.5)
}

/// Devices shared by the app through the app group
enum WidgetDevices {
    private static let selectedKey = "widgetDeviceID"

    static func all() -> [DeviceEntity] {
        guard let data = UserDefaults.main.data(forKey: "savedDevices"),
              let devices = try? JSONDecoder().decode([Device].self, from: data) else { return [] }
        return devices.map { device in
            var entity = DeviceEntity(id: device.id, name: device.friendlyName, token: device.token, host: device.host, connectionMethod: device.connectionMethod.rawValue, isActive: device.isActive)
            entity.useV2 = device.useV2
            return entity
        }
    }

    /// The device used by widgets that weren't given one
    static func selected() -> DeviceEntity? {
        let devices = all()
        let id = UserDefaults.main.string(forKey: selectedKey)
        return devices.first { $0.id.uuidString == id } ?? devices.first
    }

    /// A widget's own choice if it is still paired, otherwise the selected device
    static func resolve(_ id: String?) -> DeviceEntity? {
        all().first { $0.id.uuidString == id } ?? selected()
    }

    static func select(_ id: String) {
        UserDefaults.main.set(id, forKey: selectedKey)
    }
}

extension DeviceEntity {
    /// Returns the payload of a successful reply, without the v2 "data" wrapper
    private func payload(_ endpoint: String, version: String) async -> [String: Any]? {
        let (status, response) = await sendRequest(endpoint: endpoint, version: version)
        guard (200...299).contains(status), let json = response as? [String: Any] else { return nil }
        return json["data"] as? [String: Any] ?? json
    }

    func snapshot(includeArtwork: Bool = true) async -> PlaybackSnapshot {
        var result = PlaybackSnapshot()
        var info: [String: Any]?

        if useV2, let state = await payload("playback", version: "v2") {
            result.isOnline = true
            result.isPlaying = state["state"] as? String == "playing"
            result.volume = (state["volume"] as? NSNumber)?.doubleValue
            info = state["nowPlaying"] as? [String: Any]
            let time = state["time"] as? [String: Any]
            result.position = (time?["currentTime"] as? NSNumber)?.doubleValue ?? 0
            result.duration = (time?["duration"] as? NSNumber)?.doubleValue ?? 0
        } else {
            let (status, response) = await sendRequest(endpoint: "playback/now-playing")
            guard (200...299).contains(status) else { return result }
            result.isOnline = true
            let json = response as? [String: Any]
            info = (json?["info"] ?? json?["data"]) as? [String: Any]
            result.position = (info?["currentPlaybackTime"] as? NSNumber)?.doubleValue ?? 0
            let playing = await payload("playback/is-playing", version: "v1")
            result.isPlaying = (playing?["is_playing"] as? NSNumber)?.boolValue ?? false
        }

        result.title = info?["name"] as? String
        result.artist = info?["artistName"] as? String ?? ""
        if result.duration == 0 {
            result.duration = ((info?["durationInMillis"] as? NSNumber)?.doubleValue ?? 0) / 1000
        }
        result.fetchedAt = .now

        if includeArtwork,
           let template = (info?["artwork"] as? [String: Any])?["url"] as? String,
           let url = URL(string: template.replacingOccurrences(of: "{w}", with: "400").replacingOccurrences(of: "{h}", with: "400")),
           let (data, _) = try? await URLSession.shared.data(from: url) {
            // Widgets have a small memory budget, so never keep a huge image
            result.artwork = UIImage(data: data)?
                .preparingThumbnail(of: CGSize(width: 400, height: 400))?
                .jpegData(compressionQuality: 0.8)
        }

        return result
    }

    func perform(_ command: WidgetCommand) async {
        let v2 = useV2
        let version = v2 ? "v2" : "v1"

        switch command {
            case .previous:
                _ = await sendRequest(endpoint: "playback/previous", method: "POST", version: version)
            case .next:
                _ = await sendRequest(endpoint: "playback/next", method: "POST", version: version)
            case .playPause:
                _ = await sendRequest(endpoint: v2 ? "playback/toggle" : "playback/playpause", method: "POST", version: version)
            case .mute:
                // Mute is volume 0; remember the old level to restore it
                let path = v2 ? "audio/volume" : "playback/volume"
                guard let current = (await payload(path, version: version)?["volume"] as? NSNumber)?.doubleValue else { return }
                if current > 0 {
                    UserDefaults.main.set(current, forKey: "mutedVolume")
                    _ = await sendRequest(endpoint: path, method: v2 ? "PATCH" : "POST", body: ["volume": 0], version: version)
                } else {
                    let saved = UserDefaults.main.double(forKey: "mutedVolume")
                    _ = await sendRequest(endpoint: path, method: v2 ? "PATCH" : "POST", body: ["volume": saved > 0 ? saved : 0.5], version: version)
                }
            case .volumeUp, .volumeDown:
                let path = v2 ? "audio/volume" : "playback/volume"
                guard let current = (await payload(path, version: version)?["volume"] as? NSNumber)?.doubleValue else { return }
                let step = command == .volumeUp ? 0.1 : -0.1
                let volume = min(max(current + step, 0), 1)
                _ = await sendRequest(endpoint: path, method: v2 ? "PATCH" : "POST", body: ["volume": volume], version: version)
        }
    }
}
