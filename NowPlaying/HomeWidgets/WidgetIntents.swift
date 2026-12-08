import AppIntents
import WidgetKit
import SwiftUI

enum WidgetCommand: String, AppEnum {
    case previous, playPause, next, volumeUp, volumeDown, shuffle

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Command"
    static var caseDisplayRepresentations: [WidgetCommand: DisplayRepresentation] = [
        .previous: "Previous track",
        .playPause: "Play/Pause",
        .next: "Next track",
        .volumeUp: "Volume up",
        .volumeDown: "Volume down",
        .shuffle: "Shuffle"
    ]

    var systemImage: String {
        switch self {
            case .previous: "backward.fill"
            case .playPause: "playpause.fill"
            case .next: "forward.fill"
            case .volumeUp: "speaker.plus.fill"
            case .volumeDown: "speaker.minus.fill"
            case .shuffle: "shuffle"
        }
    }
}

private func reloadEverything() {
    WidgetCenter.shared.reloadAllTimelines()
    ControlCenter.shared.reloadAllControls()
}

/// A button press on a widget
struct WidgetCommandIntent: AppIntent {
    static var title: LocalizedStringResource = "Control Cider from a widget"
    static var isDiscoverable: Bool = false

    @Parameter(title: "Command")
    var command: WidgetCommand

    @Parameter(title: "Device ID")
    var deviceID: String

    init() {}

    init(_ command: WidgetCommand, deviceID: String) {
        self.command = command
        self.deviceID = deviceID
    }

    func perform() async throws -> some IntentResult {
        guard let device = WidgetDevices.resolve(deviceID) else { return .result() }
        await device.perform(command)
        // Give Cider a moment before asking what changed
        try? await Task.sleep(for: .milliseconds(600))
        reloadEverything()
        return .result()
    }
}

/// Tapping a device in the status widget
struct SelectDeviceIntent: AppIntent {
    static var title: LocalizedStringResource = "Use this device in widgets"
    static var isDiscoverable: Bool = false

    @Parameter(title: "Device ID")
    var deviceID: String

    init() {}

    init(deviceID: String) {
        self.deviceID = deviceID
    }

    func perform() async throws -> some IntentResult {
        WidgetDevices.select(deviceID)
        reloadEverything()
        return .result()
    }
}

struct NextDeviceIntent: AppIntent {
    static var title: LocalizedStringResource = "Switch widget device"
    static var isDiscoverable: Bool = false

    func perform() async throws -> some IntentResult {
        let devices = WidgetDevices.all()
        let current = devices.firstIndex { $0.id == WidgetDevices.selected()?.id }
        if let current {
            WidgetDevices.select(devices[(current + 1) % devices.count].id.uuidString)
        }
        reloadEverything()
        return .result()
    }
}

/// Long-press > Edit Widget
struct WidgetDeviceConfiguration: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Select a Device"
    static var description: IntentDescription = IntentDescription("Leave empty to follow the device picked in the Devices widget or Control Center.")

    @Parameter(title: "Device")
    var device: DeviceEntity?
}

struct VolumeControl: ControlWidget {
    static let kind = "com.dudebeast01.squirkleconnect.VolumeControl"

    var body: some ControlWidgetConfiguration {
        AppIntentControlConfiguration(kind: Self.kind, intent: Configuration.self) { config in
            let command: WidgetCommand = config.direction == .down ? .volumeDown : .volumeUp
            let device = WidgetDevices.resolve(config.device?.id.uuidString)

            ControlWidgetButton(action: WidgetCommandIntent(command, deviceID: device?.id.uuidString ?? "")) {
                Label(command == .volumeUp ? "Volume Up" : "Volume Down", systemImage: command.systemImage)
                Text(device?.name ?? "No device")
            }
            .tint(Color.cider)
        }
        .displayName("Cider Volume")
        .description("Turn a Cider device up or down")
    }

    struct Configuration: ControlConfigurationIntent {
        static var title: LocalizedStringResource = "Select a Device & direction"

        @Parameter(title: "Device")
        var device: DeviceEntity?

        @Parameter(title: "Direction")
        var direction: Direction?
    }

    enum Direction: String, AppEnum {
        case up, down

        static var typeDisplayRepresentation: TypeDisplayRepresentation = "Direction"
        static var caseDisplayRepresentations: [Direction: DisplayRepresentation] = [.up: "Up", .down: "Down"]
    }
}

struct SwitchDeviceControl: ControlWidget {
    static let kind = "com.dudebeast01.squirkleconnect.SwitchDeviceControl"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: NextDeviceIntent()) {
                Label(WidgetDevices.selected()?.name ?? "No device", systemImage: "desktopcomputer")
            }
            .tint(Color.cider)
        }
        .displayName("Switch Cider Device")
        .description("Cycle which device your widgets control")
    }
}

struct ShuffleControl: ControlWidget {
    static let kind = "com.dudebeast01.squirkleconnect.ShuffleControl"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: WidgetCommandIntent(.shuffle, deviceID: WidgetDevices.selected()?.id.uuidString ?? "")) {
                Label("Shuffle", systemImage: "shuffle")
            }
            .tint(Color.cider)
        }
        .displayName("Shuffle Cider")
        .description("Toggle shuffle on the selected device")
    }
}
