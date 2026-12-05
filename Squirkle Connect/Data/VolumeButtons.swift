import AVFoundation
import MediaPlayer
import UIKit

/// While the app is open, turns presses of the volume buttons into Cider volume changes.
///
/// iOS has no event for the buttons, so this watches the phone's volume, passes
/// each change on, and puts the phone's volume back where it was.
@MainActor
final class VolumeButtons {
    static let shared = VolumeButtons()
    static let enabledKey = "volumeButtonsControlCider"

    private var observation: NSKeyValueObservation?
    private var volumeView: MPVolumeView?
    private var label: UILabel?
    private var hideLabel: Task<Void, Never>?
    /// The phone's volume before taking over, restored afterwards
    private var original: Float = 0.5
    /// Kept away from 0 and 1, where a press would change nothing
    private var baseline: Float = 0.5
    private var pending: Double = 0
    private var isSending = false

    private var slider: UISlider? {
        volumeView?.subviews.compactMap { $0 as? UISlider }.first
    }

    private var window: UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first { $0.isKeyWindow }
    }

    /// Starts or stops to match the setting
    func update(appActive: Bool = true) {
        if appActive && UserDefaults.standard.bool(forKey: Self.enabledKey) {
            start()
        } else {
            stop()
        }
    }

    /// The volume can only be watched while an audio session is active
    func activateSession() {
        guard observation != nil else { return }
        let session = AVAudioSession.sharedInstance()
        // The Lock Screen player's own session must be left as it is
        if !SystemNowPlaying.shared.isShowing {
            try? session.setCategory(.ambient)
        }
        try? session.setActive(true)
    }

    private func start() {
        guard observation == nil, let window else { return }

        // An off-screen volume view also hides the system's volume overlay
        let view = MPVolumeView(frame: CGRect(x: -2000, y: -2000, width: 100, height: 40))
        window.addSubview(view)
        volumeView = view

        let session = AVAudioSession.sharedInstance()
        observation = session.observe(\.outputVolume, options: [.new]) { _, change in
            guard let value = change.newValue else { return }
            Task { @MainActor in VolumeButtons.shared.changed(to: value) }
        }
        activateSession()

        original = session.outputVolume
        baseline = min(max(original, 0.1), 0.9)
        // The slider appears a moment after the view is added
        Task {
            try? await Task.sleep(for: .milliseconds(200))
            slider?.value = baseline
        }
    }

    private func stop() {
        guard observation != nil else { return }
        observation?.invalidate()
        observation = nil
        slider?.value = original
        label?.removeFromSuperview()
        label = nil

        // Removed a moment later so the restored volume takes effect
        let view = volumeView
        volumeView = nil
        Task {
            try? await Task.sleep(for: .milliseconds(200))
            view?.removeFromSuperview()
        }
    }

    private func changed(to value: Float) {
        // Our own reset lands on the baseline and is ignored
        guard observation != nil, abs(value - baseline) > 0.005 else { return }
        pending += value > baseline ? 0.05 : -0.05
        slider?.value = baseline
        send()
    }

    private func send() {
        guard !isSending else { return }
        let id = UserDefaults.standard.string(forKey: "homeDeviceID")
        let devices = DeviceManager.shared.devices
        guard let device = devices.first(where: { $0.id.uuidString == id }) ?? devices.first else { return }
        isSending = true

        Task {
            defer { isSending = false }
            let path = device.useV2 ? "audio/volume" : "playback/volume"

            // Presses made while waiting are added up and sent together
            while pending != 0 {
                guard let reply = (try? await device.sendRequest(endpoint: path)) as? [String: Any],
                      let current = (reply["volume"] as? NSNumber)?.doubleValue else {
                    pending = 0
                    show("Couldn't reach \(device.friendlyName)")
                    return
                }
                let volume = min(max(current + pending, 0), 1)
                pending = 0
                _ = try? await device.sendRequest(endpoint: path, method: device.useV2 ? "PATCH" : "POST", body: ["volume": volume])
                show("\(device.friendlyName) volume \(Int((volume * 100).rounded()))%")
            }
        }
    }

    /// A short message above whatever is on screen
    private func show(_ text: String) {
        guard let window else { return }
        let message = label ?? UILabel()
        message.font = .preferredFont(forTextStyle: .subheadline)
        message.textAlignment = .center
        message.textColor = .white
        message.backgroundColor = UIColor.black.withAlphaComponent(0.8)
        message.layer.cornerRadius = 18
        message.clipsToBounds = true
        message.text = text
        let width = min(message.intrinsicContentSize.width + 32, window.bounds.width - 32)
        message.frame = CGRect(x: (window.bounds.width - width) / 2, y: window.safeAreaInsets.top + 8, width: width, height: 36)
        window.addSubview(message)
        label = message

        hideLabel?.cancel()
        hideLabel = Task {
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            message.removeFromSuperview()
        }
    }
}
