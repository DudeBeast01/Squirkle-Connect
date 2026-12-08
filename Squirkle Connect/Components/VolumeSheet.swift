import SwiftUI

/// Cider's volume, opened by holding the mini player
struct VolumeSheet: View {
    let device: Device

    @State private var volume: Double = 0
    @State private var isLoaded: Bool = false

    /// Rounded to 10% steps, so a tick fires each time one is crossed
    private var volumeStep: Int { Int((volume * 10).rounded()) }

    private var path: String { device.useV2 ? "audio/volume" : "playback/volume" }

    var body: some View {
        VStack(spacing: 16) {
            Text("\(device.friendlyName) Volume")
                .font(.headline)

            Slider(value: $volume, in: 0...1) {
                Text("Volume")
            } minimumValueLabel: {
                Image(systemName: "speaker.fill")
            } maximumValueLabel: {
                Image(systemName: "speaker.wave.3.fill")
            } onEditingChanged: { editing in
                if !editing { Task { await send() } }
            }
            .disabled(!isLoaded)
            // A light tick per 10% while dragging
            .sensoryFeedback(.selection, trigger: volumeStep)
        }
        .padding(24)
        .presentationDetents([.height(160)])
        .presentationDragIndicator(.visible)
        .task {
            if let reply = (try? await device.sendRequest(endpoint: path)) as? [String: Any],
               let value = (reply["volume"] as? NSNumber)?.doubleValue {
                volume = value
                isLoaded = true
            }
        }
    }

    private func send() async {
        _ = try? await device.sendRequest(endpoint: path, method: device.useV2 ? "PATCH" : "POST", body: ["volume": volume])
    }
}
