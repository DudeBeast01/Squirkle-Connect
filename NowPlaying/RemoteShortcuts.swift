// Made by Lumaa

import Foundation
import AppIntents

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
            )
        ]
    }
}

/// Siri commands act on the computer picked in the app
private enum SiriRemote {
    struct Unreachable: Error, CustomLocalizedStringResourceConvertible {
        var localizedStringResource: LocalizedStringResource { "I couldn't reach Cider." }
    }

    static func device() async throws -> DeviceEntity {
        let devices = try await DeviceQuery().suggestedEntities()
        let id = UserDefaults.main.string(forKey: "widgetDeviceID")
        guard let device = devices.first(where: { $0.id.uuidString == id }) ?? devices.first else { throw Unreachable() }
        return device
    }

    static func skip(_ path: String) async throws {
        let device = try await device()
        let (status, _) = await device.sendRequest(endpoint: path, method: "POST", version: device.useV2 ? "v2" : "v1")
        guard (200...299).contains(status) else { throw Unreachable() }
    }

    static func changeVolume(by step: Double) async throws {
        let device = try await device()
        let version = device.useV2 ? "v2" : "v1"
        let path = device.useV2 ? "audio/volume" : "playback/volume"

        let (_, response) = await device.sendRequest(endpoint: path, version: version)
        let json = response as? [String: Any]
        let payload = json?["data"] as? [String: Any] ?? json
        guard let current = (payload?["volume"] as? NSNumber)?.doubleValue else { throw Unreachable() }

        let (status, _) = await device.sendRequest(endpoint: path, method: device.useV2 ? "PATCH" : "POST", body: ["volume": min(max(current + step, 0), 1)], version: version)
        guard (200...299).contains(status) else { throw Unreachable() }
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
