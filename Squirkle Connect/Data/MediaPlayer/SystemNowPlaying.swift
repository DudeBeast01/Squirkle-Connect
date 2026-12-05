import AVFoundation
import MediaPlayer
import UIKit

/// What Squirkle Connect shows on the Lock Screen and in the Dynamic Island
enum LockScreenStyle: String, CaseIterable, Identifiable {
    /// Apple's own Now Playing player
    case system
    /// Squirkle Connect's Live Activity
    case card

    static let enabledKey = "liveActivitiesEnabled"
    static let styleKey = "lockScreenStyle"

    var id: String { rawValue }
    var title: String { self == .system ? "Apple player" : "Squirkle card" }

    /// The chosen style, or nil when turned off
    static var current: LockScreenStyle? {
        let defaults = UserDefaults.standard
        guard defaults.object(forKey: enabledKey) as? Bool ?? true else { return nil }
        return LockScreenStyle(rawValue: defaults.string(forKey: styleKey) ?? "") ?? .system
    }
}

/// Shows what Cider is playing in the system's Now Playing player.
///
/// iOS only gives that player to an app which is playing audio, so this loops a
/// silent clip while Cider plays. That also keeps the app running to stay up to
/// date. It takes over from other audio on the phone, so it only starts once
/// Cider is actually playing, and gives way when something else wants to play.
@MainActor
final class SystemNowPlaying {
    static let shared = SystemNowPlaying()
    /// Marks our entry, so the app never mistakes it for music on this phone
    nonisolated static let contentID = "squirkle-remote"
    /// The device whose music is shown: the last one used on Home or in the player
    nonisolated static let deviceKey = "nowPlayingDeviceID"

    private struct Playing {
        var title: String
        var artist: String
        var album: String
        var artworkURL: URL?
        var position: Double
        var duration: Double
        var isPlaying: Bool
    }

    private var loop: Task<Void, Never>?
    private var silence: AVAudioPlayer?
    private var artwork: (url: URL, item: MPMediaItemArtwork)?
    private var commandsAdded = false
    private(set) var isShowing = false
    /// Set when another app took the audio. Cleared when Squirkle is opened again.
    private var gaveWay = false
    private var misses = 0

    private init() {
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            guard raw == AVAudioSession.InterruptionType.began.rawValue else { return }
            Task { @MainActor in
                SystemNowPlaying.shared.gaveWay = true
                SystemNowPlaying.shared.stop()
            }
        }
    }

    private var device: Device? {
        let id = UserDefaults.standard.string(forKey: Self.deviceKey)
        let devices = DeviceManager.shared.devices
        return devices.first { $0.id.uuidString == id } ?? devices.first
    }

    /// Call when the app opens or the setting changes
    func resume() {
        gaveWay = false
        if LockScreenStyle.current != .system { stop() }
        if LockScreenStyle.current != .card { LiveActivityManager.shared.stopActivity() }

        loop?.cancel()
        guard LockScreenStyle.current == .system else { return }
        loop = Task {
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private func stop() {
        guard isShowing else { return }
        isShowing = false
        silence?.stop()
        silence = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        setCommands(enabled: false)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        VolumeButtons.shared.activateSession()
    }

    private func refresh() async {
        guard !gaveWay, LockScreenStyle.current == .system, let device else {
            stop()
            return
        }

        guard let playing = await fetch(device) else {
            // Allow for a hiccup before taking the player away
            misses += 1
            if misses >= 3 { stop() }
            return
        }
        misses = 0
        guard !Task.isCancelled, !gaveWay else { return }

        // Don't interrupt the phone's own audio until Cider is really playing
        guard isShowing || playing.isPlaying else { return }

        await loadArtwork(playing.artworkURL)
        guard !Task.isCancelled, !gaveWay else { return }
        show(playing)
    }

    private func fetch(_ device: Device) async -> Playing? {
        var info: [String: Any]?
        var position: Double?
        var duration: Double?
        var isPlaying = false

        if device.useV2,
           let state = (try? await device.sendRequest(endpoint: "playback")) as? [String: Any],
           let track = state["nowPlaying"] as? [String: Any] {
            info = track
            isPlaying = state["state"] as? String == "playing"
            let time = state["time"] as? [String: Any]
            position = (time?["currentTime"] as? NSNumber)?.doubleValue
            duration = (time?["duration"] as? NSNumber)?.doubleValue
        } else if let reply = (try? await device.sendRequest(endpoint: "playback/now-playing")) as? [String: Any] {
            info = reply["info"] as? [String: Any] ?? reply
            if device.useV2 {
                let state = (try? await device.sendRequest(endpoint: "playback/state")) as? [String: Any]
                isPlaying = state?["state"] as? String == "playing"
            } else {
                let state = (try? await device.sendRequest(endpoint: "playback/is-playing")) as? [String: Any]
                isPlaying = (state?["is_playing"] as? NSNumber)?.boolValue ?? false
            }
        }

        guard let info, let title = info["name"] as? String, !title.isEmpty else { return nil }
        let template = (info["artwork"] as? [String: Any])?["url"] as? String

        return Playing(
            title: title,
            artist: info["artistName"] as? String ?? "",
            album: info["albumName"] as? String ?? "",
            artworkURL: template.flatMap {
                URL(string: $0
                    .replacingOccurrences(of: "{w}", with: "600")
                    .replacingOccurrences(of: "{h}", with: "600")
                    .replacingOccurrences(of: "{f}", with: "jpg"))
            },
            position: position ?? (info["currentPlaybackTime"] as? NSNumber)?.doubleValue ?? 0,
            duration: duration ?? ((info["durationInMillis"] as? NSNumber)?.doubleValue ?? 0) / 1000,
            isPlaying: isPlaying
        )
    }

    private func loadArtwork(_ url: URL?) async {
        guard let url else {
            artwork = nil
            return
        }
        guard artwork?.url != url,
              let (data, _) = try? await URLSession.shared.data(from: url),
              let image = UIImage(data: data) else { return }
        artwork = (url, Self.artworkItem(image))
    }

    /// iOS asks for the image off the main thread, so this must not be tied to it
    private nonisolated static func artworkItem(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    private func show(_ playing: Playing) {
        if silence == nil {
            do {
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playback, mode: .default)
                try session.setActive(true)
                let player = try AVAudioPlayer(data: Self.silentClip())
                player.numberOfLoops = -1
                silence = player
            } catch {
                // Starting from the background can be refused
                debugLog("Couldn't start Now Playing: \(error)")
                return
            }
        }

        isShowing = true
        setCommands(enabled: true)

        // The system's play/pause button follows whether our audio is running
        if playing.isPlaying {
            if silence?.isPlaying == false { silence?.play() }
        } else {
            // A clip must have played once for the player to appear
            if silence?.currentTime == 0 { silence?.play() }
            silence?.pause()
        }

        var info: [String: Any] = [
            MPMediaItemPropertyTitle: playing.title,
            MPMediaItemPropertyArtist: playing.artist,
            MPMediaItemPropertyAlbumTitle: playing.album,
            MPMediaItemPropertyPlaybackDuration: playing.duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: playing.position,
            MPNowPlayingInfoPropertyPlaybackRate: playing.isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyExternalContentIdentifier: Self.contentID
        ]
        if let artwork, artwork.url == playing.artworkURL {
            info[MPMediaItemPropertyArtwork] = artwork.item
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    // MARK: - Buttons and seek bar

    private func setCommands(enabled: Bool) {
        let center = MPRemoteCommandCenter.shared()

        if !commandsAdded {
            commandsAdded = true
            center.playCommand.addTarget { _ in Self.send("playback/play") }
            center.pauseCommand.addTarget { _ in Self.send("playback/pause") }
            center.togglePlayPauseCommand.addTarget { _ in Self.send("toggle") }
            center.nextTrackCommand.addTarget { _ in Self.send("playback/next") }
            center.previousTrackCommand.addTarget { _ in Self.send("playback/previous") }
            center.changePlaybackPositionCommand.addTarget { event in
                guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
                return Self.send("playback/seek", body: ["position": event.positionTime])
            }
        }

        for command in [center.playCommand, center.pauseCommand, center.togglePlayPauseCommand,
                        center.nextTrackCommand, center.previousTrackCommand, center.changePlaybackPositionCommand] as [MPRemoteCommand] {
            command.isEnabled = enabled
        }
    }

    private nonisolated static func send(_ endpoint: String, body: [String: Any]? = nil) -> MPRemoteCommandHandlerStatus {
        let position = body?["position"] as? Double
        Task { @MainActor in
            let player = SystemNowPlaying.shared
            guard let device = player.device else { return }
            let path = endpoint == "toggle" ? (device.useV2 ? "playback/toggle" : "playback/playpause") : endpoint
            _ = try? await device.sendRequest(endpoint: path, method: "POST", body: position.map { ["position": $0] })
            try? await Task.sleep(for: .milliseconds(500))
            await player.refresh()
        }
        return .success
    }

    /// One second of silence as a WAV file
    private static func silentClip() -> Data {
        let rate: UInt32 = 8000
        let size = rate * 2 // 16-bit mono
        var data = Data()
        func text(_ value: String) { data.append(contentsOf: value.utf8) }
        func number<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }

        text("RIFF"); number(36 + size); text("WAVE")
        text("fmt "); number(UInt32(16)); number(UInt16(1)); number(UInt16(1))
        number(rate); number(rate * 2); number(UInt16(2)); number(UInt16(16))
        text("data"); number(size)
        data.append(Data(count: Int(size)))
        return data
    }
}
