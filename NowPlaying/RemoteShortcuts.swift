// Made by Lumaa

import Foundation
import AppIntents
import WidgetKit

struct RemoteShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        return [
            AppShortcut(
                intent: TogglePlayIntent(),
                phrases: [
                    "Pause on \(.applicationName)",
                    "Play on \(.applicationName)",
                    "Stop \(.applicationName)"
                ],
                shortTitle: "Play/Pause Squirkle Connect",
                systemImageName: "playpause.fill"
            ),
            AppShortcut(
                intent: SkipTrackIntent(),
                phrases: ["Skip on \(.applicationName)", "Next song on \(.applicationName)"],
                shortTitle: "Next Track",
                systemImageName: "forward.fill"
            ),
            AppShortcut(
                intent: PreviousTrackIntent(),
                phrases: ["Go back on \(.applicationName)", "Previous song on \(.applicationName)"],
                shortTitle: "Previous Track",
                systemImageName: "backward.fill"
            ),
            AppShortcut(
                intent: VolumeUpIntent(),
                phrases: ["Turn up \(.applicationName)", "Volume up on \(.applicationName)"],
                shortTitle: "Volume Up",
                systemImageName: "speaker.plus.fill"
            ),
            AppShortcut(
                intent: VolumeDownIntent(),
                phrases: ["Turn down \(.applicationName)", "Volume down on \(.applicationName)"],
                shortTitle: "Volume Down",
                systemImageName: "speaker.minus.fill"
            ),
            AppShortcut(
                intent: WhatsPlayingIntent(),
                phrases: ["What is playing on \(.applicationName)", "What song is on \(.applicationName)"],
                shortTitle: "What's Playing",
                systemImageName: "music.note"
            ),
            AppShortcut(
                intent: PlaySongIntent(),
                phrases: ["Play a song on \(.applicationName)", "Search for a song on \(.applicationName)"],
                shortTitle: "Play a Song",
                systemImageName: "magnifyingglass"
            ),
            AppShortcut(
                intent: ShuffleIntent(),
                phrases: ["Shuffle on \(.applicationName)", "Toggle shuffle on \(.applicationName)"],
                shortTitle: "Shuffle",
                systemImageName: "shuffle"
            ),
            AppShortcut(
                intent: RepeatIntent(),
                phrases: ["Repeat on \(.applicationName)", "Toggle repeat on \(.applicationName)"],
                shortTitle: "Repeat",
                systemImageName: "repeat"
            ),
            AppShortcut(
                intent: FavoriteSongIntent(),
                phrases: ["Favorite this song on \(.applicationName)", "Love this song on \(.applicationName)"],
                shortTitle: "Favorite Song",
                systemImageName: "heart.fill"
            )
        ]
    }
}

/// Siri commands act on the computer picked in the app
private enum SiriRemote {
    struct Unreachable: Error, CustomLocalizedStringResourceConvertible {
        var localizedStringResource: LocalizedStringResource { "I couldn't reach Cider." }
    }

    struct Failure: Error, CustomLocalizedStringResourceConvertible {
        let message: String
        var localizedStringResource: LocalizedStringResource { "\(message)" }
    }

    static func device() async throws -> DeviceEntity {
        let devices = try await DeviceQuery().suggestedEntities()
        let id = UserDefaults.main.string(forKey: "widgetDeviceID")
        guard let device = devices.first(where: { $0.id.uuidString == id }) ?? devices.first else { throw Unreachable() }
        return device
    }

    /// Cider answers `{ data: ... }` on the newer API
    private static func payload(_ response: Any) -> [String: Any]? {
        let json = response as? [String: Any]
        return json?["data"] as? [String: Any] ?? json
    }

    private static func version(_ device: DeviceEntity) -> String {
        device.useV2 ? "v2" : "v1"
    }

    static func skip(_ path: String) async throws {
        let device = try await device()
        let (status, _) = await device.sendRequest(endpoint: path, method: "POST", version: version(device))
        guard (200...299).contains(status) else { throw Unreachable() }
    }

    /// Sends a command whose name differs between the two APIs
    @discardableResult
    static func send(v2: String, v1: String, method: String = "POST", body: [String: Any]? = nil) async throws -> DeviceEntity {
        let device = try await device()
        let (status, _) = await device.sendRequest(endpoint: device.useV2 ? v2 : v1, method: method, body: body, version: version(device))
        guard (200...299).contains(status) else { throw Unreachable() }
        return device
    }

    static func volume(on device: DeviceEntity) async throws -> Double {
        let path = device.useV2 ? "audio/volume" : "playback/volume"
        let (_, response) = await device.sendRequest(endpoint: path, version: version(device))
        guard let current = (payload(response)?["volume"] as? NSNumber)?.doubleValue else { throw Unreachable() }
        return current
    }

    static func setVolume(_ value: Double, on device: DeviceEntity) async throws {
        let path = device.useV2 ? "audio/volume" : "playback/volume"
        let (status, _) = await device.sendRequest(endpoint: path, method: device.useV2 ? "PATCH" : "POST", body: ["volume": min(max(value, 0), 1)], version: version(device))
        guard (200...299).contains(status) else { throw Unreachable() }
    }

    static func changeVolume(by step: Double) async throws {
        let device = try await device()
        try await setVolume(try await volume(on: device) + step, on: device)
    }

    /// "Song by Artist", or nil when nothing is playing
    static func nowPlaying() async throws -> String? {
        let device = try await device()
        let (status, response) = await device.sendRequest(endpoint: "playback/now-playing", version: version(device))
        guard (200...299).contains(status) else { throw Unreachable() }

        let json = response as? [String: Any]
        let info = json?["info"] as? [String: Any] ?? payload(response)
        guard let name = info?["name"] as? String, !name.isEmpty else { return nil }

        let artist = info?["artistName"] as? String ?? ""
        return artist.isEmpty ? name : "\(name) by \(artist)"
    }

    static func storefront(on device: DeviceEntity) async -> String {
        let (_, response) = await device.sendRequest(endpoint: "amapi/run-v3", method: "POST", body: ["path": "/v1/me/storefront?limit=1"], version: "v1")
        let outer = (response as? [String: Any])?["data"]
        let list = outer as? [[String: Any]] ?? (outer as? [String: Any])?["data"] as? [[String: Any]]
        return list?.first?["id"] as? String ?? "us"
    }

    /// Finds the best Apple Music match for the words and starts it. Returns what is now playing.
    static func play(search term: String) async throws -> String {
        let query = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, let encoded = query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else {
            throw Failure(message: "I didn't catch the song.")
        }

        let device = try await device()
        let storefront = await storefront(on: device)
        let (status, response) = await device.sendRequest(
            endpoint: "amapi/run-v3",
            method: "POST",
            body: ["path": "/v1/catalog/\(storefront)/search?term=\(encoded)&types=songs&limit=1"],
            version: "v1"
        )
        guard (200...299).contains(status) else { throw Unreachable() }

        let json = response as? [String: Any]
        let results = json?["results"] as? [String: Any] ?? (json?["data"] as? [String: Any])?["results"] as? [String: Any]
        let songs = (results?["songs"] as? [String: Any])?["data"] as? [[String: Any]]
        guard let song = songs?.first, let href = song["href"] as? String else {
            throw Failure(message: "I couldn't find \(query) on Apple Music.")
        }

        let (playStatus, _) = await device.sendRequest(
            endpoint: device.useV2 ? "playback/play-href" : "playback/play-item-href",
            method: "POST",
            body: ["href": href],
            version: version(device)
        )
        guard (200...299).contains(playStatus) else { throw Unreachable() }

        let attributes = song["attributes"] as? [String: Any]
        let name = attributes?["name"] as? String ?? query
        let artist = attributes?["artistName"] as? String ?? ""
        return artist.isEmpty ? name : "\(name) by \(artist)"
    }

    /// Whether shuffle is on, for saying so out loud
    static func shuffleIsOn(on device: DeviceEntity) async -> Bool? {
        let (_, response) = await device.sendRequest(endpoint: device.useV2 ? "playback/shuffle" : "playback/shuffle-mode", version: version(device))
        let data = payload(response)
        if device.useV2 { return (data?["enabled"] as? NSNumber)?.boolValue }
        return (data?["value"] as? NSNumber).map { $0.intValue == 1 }
    }

    /// What repeat is set to, for saying so out loud
    static func repeatDescription(on device: DeviceEntity) async -> String? {
        let (_, response) = await device.sendRequest(endpoint: device.useV2 ? "playback/repeat" : "playback/repeat-mode", version: version(device))
        let data = payload(response)

        let mode: String?
        if device.useV2 {
            mode = data?["mode"] as? String
        } else {
            switch (data?["value"] as? NSNumber)?.intValue {
                case 0: mode = "none"
                case 1: mode = "one"
                case 2: mode = "all"
                default: mode = nil
            }
        }

        switch mode {
            case "none", "off": return "off"
            case "one": return "on for this song"
            case "all": return "on for everything"
            default: return nil
        }
    }
}

struct SkipTrackIntent: AppIntent {
    static var title: LocalizedStringResource = "Next Track on Cider"

    func perform() async throws -> some IntentResult {
        try await SiriRemote.skip("playback/next")
        return .result()
    }
}

struct PreviousTrackIntent: AppIntent {
    static var title: LocalizedStringResource = "Previous Track on Cider"

    func perform() async throws -> some IntentResult {
        try await SiriRemote.skip("playback/previous")
        return .result()
    }
}

struct VolumeUpIntent: AppIntent {
    static var title: LocalizedStringResource = "Turn Cider Up"

    func perform() async throws -> some IntentResult {
        try await SiriRemote.changeVolume(by: 0.1)
        return .result()
    }
}

struct VolumeDownIntent: AppIntent {
    static var title: LocalizedStringResource = "Turn Cider Down"

    func perform() async throws -> some IntentResult {
        try await SiriRemote.changeVolume(by: -0.1)
        return .result()
    }
}

struct WhatsPlayingIntent: AppIntent {
    static var title: LocalizedStringResource = "What's Playing on Cider"
    static var description: IntentDescription = IntentDescription(stringLiteral: "Tells you the song that is playing on Cider")

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let text = try await SiriRemote.nowPlaying().map { "Playing \($0)." } ?? "Nothing is playing right now."
        return .result(value: text, dialog: IntentDialog(stringLiteral: text))
    }
}

struct PlaySongIntent: AppIntent {
    static var title: LocalizedStringResource = "Play a Song on Cider"
    static var description: IntentDescription = IntentDescription(stringLiteral: "Searches Apple Music for a song and plays the best match on Cider")

    @Parameter(title: "Song", requestValueDialog: IntentDialog(stringLiteral: "Which song do you want to play?"))
    var song: String

    init() {}

    static var parameterSummary: some ParameterSummary {
        Summary("Play \(\.$song) on Cider")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let played = try await SiriRemote.play(search: song)
        return .result(dialog: IntentDialog(stringLiteral: "Playing \(played)."))
    }
}

struct ShuffleIntent: AppIntent {
    static var title: LocalizedStringResource = "Toggle Shuffle on Cider"

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let device = try await SiriRemote.send(v2: "playback/shuffle/toggle", v1: "playback/toggle-shuffle")
        let text: String
        switch await SiriRemote.shuffleIsOn(on: device) {
            case true?: text = "Shuffle is on."
            case false?: text = "Shuffle is off."
            case nil: text = "Done."
        }
        return .result(dialog: IntentDialog(stringLiteral: text))
    }
}

struct RepeatIntent: AppIntent {
    static var title: LocalizedStringResource = "Change Repeat on Cider"

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let device = try await SiriRemote.send(v2: "playback/repeat/toggle", v1: "playback/toggle-repeat")
        let text = await SiriRemote.repeatDescription(on: device).map { "Repeat is \($0)." } ?? "Done."
        return .result(dialog: IntentDialog(stringLiteral: text))
    }
}

struct FavoriteSongIntent: AppIntent {
    static var title: LocalizedStringResource = "Favorite the Current Song on Cider"

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await SiriRemote.send(v2: "library/now-playing/rating", v1: "playback/set-rating", method: "PUT", body: ["rating": 1])
        return .result(dialog: IntentDialog(stringLiteral: "Added to your favorites."))
    }
}

/// Only in the Shortcuts app, as a spoken phrase can't hold a number
struct SetVolumeIntent: AppIntent {
    static var title: LocalizedStringResource = "Set Cider Volume"
    static var description: IntentDescription = IntentDescription(stringLiteral: "Sets how loud Cider is, from 0 to 100")

    @Parameter(title: "Volume", default: 50)
    var percent: Int

    init() {}

    static var parameterSummary: some ParameterSummary {
        Summary("Set Cider volume to \(\.$percent) percent")
    }

    func perform() async throws -> some IntentResult {
        let device = try await SiriRemote.device()
        try await SiriRemote.setVolume(Double(min(max(percent, 0), 100)) / 100, on: device)
        return .result()
    }
}

/// Starts a sleep timer when the app comes forward
struct SetSleepTimerIntent: AppIntent {
    static var title: LocalizedStringResource = "Set Sleep Timer in Squirkle Connect"
    static var description: IntentDescription = IntentDescription(stringLiteral: "Starts a sleep timer in the app, pausing Cider after the chosen minutes")

    static var openAppWhenRun: Bool = true

    @Parameter(title: "Minutes", default: 30)
    var minutes: Int

    init() {}

    static var parameterSummary: some ParameterSummary {
        Summary("Sleep after \(\.$minutes) minutes")
    }

    func perform() async throws -> some IntentResult {
        UserDefaults.main.set(min(max(minutes, 1), 600), forKey: "pendingSleepMinutes")
        return .result()
    }
}

/// Picks the computer that Siri, widgets and the controls talk to. The app follows when it opens.
struct SwitchDeviceIntent: AppIntent {
    static var title: LocalizedStringResource = "Switch Cider Computer"
    static var description: IntentDescription = IntentDescription(stringLiteral: "Chooses which computer Squirkle Connect controls")

    @Parameter(title: "Computer", requestValueDialog: IntentDialog(stringLiteral: "Which computer?"))
    var device: DeviceEntity

    init() {}

    static var parameterSummary: some ParameterSummary {
        Summary("Control \(\.$device) with Squirkle Connect")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        UserDefaults.main.set(device.id.uuidString, forKey: "widgetDeviceID")
        WidgetCenter.shared.reloadAllTimelines()
        return .result(dialog: IntentDialog(stringLiteral: "Now controlling \(device.name)."))
    }
}
