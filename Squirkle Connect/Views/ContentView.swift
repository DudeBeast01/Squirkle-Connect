//
//  ContentView.swift
//  Squirkle Connect
//

import SwiftUI

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase

    @State private var showingSettings = false
    @StateObject private var prompt: AppPrompt = .shared

    @State private var updatePopup: Bool = false
    /// Search term sent by `squirkle://search?q=`
    @State private var searchRequest: SearchRequest? = nil

    @AppStorage("requireBiometricLock") private var requireBiometricLock: Bool = false
    @State private var isUnlocked: Bool = false

    private var isGlass: Bool {
        if #available(iOS 26.0, *) {
            return true
        } else {
            return false
        }
    }

    var body: some View {
        ZStack {
            HomeView(onSettings: {
                self.showingSettings.toggle()
            }, searchRequest: searchRequest)

            if !isGlass {
                if AppPrompt.shared.showingPrompt == .newDevice {
                    FriendlyNamePromptView()
                }

                if AppPrompt.shared.showingPrompt == .oldDevice {
                    OldDeviceAlertView()
                }

                if AppPrompt.shared.showingPrompt == .accesCamera {
                    CameraPromptView()
                }

                if AppPrompt.shared.showingPrompt == .update {
                    UpdatePromptView()
                }
            }

            if requireBiometricLock && !isUnlocked {
                LockScreenView {
                    isUnlocked = true
                }
                .transition(.opacity)
                .zIndex(10)
            }
        }
        .sheet(isPresented: $showingSettings) {
            SettingsView()
        }
        .conditionalSheet(item: $prompt.showingPrompt, condition: isGlass) { prompt in
            ZStack {
                switch prompt {
                    case .accesCamera:
                        CameraPromptView()
                            .presentationDetents([.medium])
                    case .newDevice:
                        FriendlyNamePromptView()
                            .presentationDetents([.medium])
                    case .oldDevice:
                        OldDeviceAlertView()
                            .presentationDetents([.medium])
                    case .update:
                        UpdatePromptView()
                            .presentationDetents([.medium])
                }
            }
        }
        .onAppear {
			#if DEBUG
            UserDefaults.standard.removeObject(forKey: "updatePopup_v4")
			#endif

            if !UserDefaults.standard.bool(forKey: "updatePopup_v4") {
                AppPrompt.shared.showingPrompt = .update
            }
        }
        .onOpenURL { url in
            self.handle(url)
        }
        .onChange(of: scenePhase) { _, newValue in
            if newValue != .active {
                isUnlocked = false
                showingSettings = false
            }
        }
    }

    /// Handles links from Shortcuts, NFC tags or other apps, on the picked computer:
    /// `squirkle://play?href=...`, `squirkle://toggle`, `squirkle://next`,
    /// `squirkle://previous` and `squirkle://search?q=...`
    private func handle(_ url: URL) {
        let devices = DeviceManager.shared.devices
        let picked = UserDefaults.standard.string(forKey: "homeDeviceID")
        guard url.scheme?.lowercased() == "squirkle",
              let command = url.host?.lowercased(),
              let device = devices.first(where: { $0.id.uuidString == picked }) ?? devices.first else { return }

        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)

        // Search opens the Search tab instead of sending a playback command
        if command == "search" {
            let term = components?.queryItems?.first(where: { $0.name == "q" })?.value?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !term.isEmpty else { return }
            searchRequest = SearchRequest(query: term)
            return
        }

        let path: String
        var body: [String: Any]? = nil

        switch command {
            case "play":
                guard let href = components?.queryItems?.first(where: { $0.name == "href" })?.value else { return }
                path = device.useV2 ? "playback/play-href" : "playback/play-item-href"
                body = ["href": href]
            case "toggle":
                path = device.useV2 ? "playback/toggle" : "playback/playpause"
            case "next":
                path = "playback/next"
            case "previous":
                path = "playback/previous"
            default:
                return
        }

        Task {
            _ = try? await device.sendRequest(endpoint: path, method: "POST", body: body)
        }
    }
}

struct UpdatePromptView: View {
    var prompt: Prompt {
        var p: Prompt = Prompt(
            symbol: "wand.and.sparkles.inverse",
            title: "Squirkle Connect 27.0",
            view: AnyView(self.txt),
            actionLabel: "OK",
            action: {
                UserDefaults.standard.set(false, forKey: "updatePopup_v4")
            }
        )
        return p.cancellable(false)
    }

    var body: some View {
        FullPrompt(prompt) {
            AppPrompt.shared.showingPrompt = nil
        }
    }

    var txt: some View {
        Text("Welcome to Squirkle Connect 27.0")
            .font(.subheadline)
            .multilineTextAlignment(.leading)
            .padding(.horizontal)
    }
}

struct OldDeviceAlertView: View {
    var prompt: Prompt {
        var p: Prompt = Prompt(
            symbol: "exclamationmark.triangle",
            title: "Incompatible Device",
            view: AnyView(self.txt),
            actionLabel: "OK",
            action: {}
        )
        return p.cancellable(false)
    }

    var body: some View {
        FullPrompt(prompt) {
            AppPrompt.shared.showingPrompt = nil
        }
    }

    var txt: some View {
        Text("The scanned QR code is from an older version of Cider. Please update your Cider client to make it work with this Squirkle.")
            .font(.subheadline)
            .multilineTextAlignment(.center)
            .padding(.horizontal)
    }
}

struct FriendlyNamePromptView: View {
    @Environment(\.colorScheme) private var systemColorScheme

    @State private var friendlyName: String = ""

    var prompt: Prompt {
        return .init(symbol: "desktopcomputer", image: self.osImage, title: "Add new device?", view: AnyView(self.fields), actionLabel: "OK", action: {
            self.addNewDevice(withName: friendlyName)
        })
    }

    /// The scanned Cider's OS icon, when the QR code told us which one it is
    private var osImage: Image? {
        guard let os = DeviceManager.shared.connectionInfo?.initialData.os else { return nil }

        switch os {
            case .windows:
                return Image("Windows")
            case .macos:
                return Image("macOS")
            case .linux:
                return Image("Linux")
            default:
                return nil
        }
    }

    var body: some View {
        FullPrompt(prompt) {
            AppPrompt.shared.showingPrompt = nil
        }
    }

    @ViewBuilder
    var fields: some View {
        Text("Please enter a friendly name for this device:")
            .font(.subheadline)
            .multilineTextAlignment(.center)

        VStack(alignment: .leading, spacing: 8) {
            Text("Friendly Name")
                .font(.caption)
                .foregroundStyle(.secondary)

            TextField("e.g. Living Room PC", text: $friendlyName)
                .textFieldStyle(RoundedBorderTextFieldStyle())
                .autocapitalization(.words)
        }
    }

    private func addNewDevice(withName friendlyName: String) {
        guard let connectionInfo = DeviceManager.shared.connectionInfo else { return }

        let newDevice = Device(
            id: UUID(),
            host: connectionInfo.address,
            token: connectionInfo.token,
            friendlyName: friendlyName,
            creationTime: Int(Date().timeIntervalSince1970),
            version: connectionInfo.initialData.version,
            platform: connectionInfo.initialData.platform,
            backend: connectionInfo.initialData.platform, // Using platform as backend for now
            connectionMethod: connectionInfo.method,
            isActive: false,
            os: connectionInfo.initialData.os
        )

        if let existingIndex = DeviceManager.shared.devices.firstIndex(where: { $0.host == newDevice.host }) {
            // Update existing device
            DeviceManager.shared.set(newDevice, at: existingIndex)
        } else {
            // Add new device
            DeviceManager.shared.add(newDevice)
        }

        Task { await DeviceManager.shared.checkDeviceActivity(newDevice) }

        // Reset the new device info and close the prompt
        DeviceManager.shared.connectionInfo = nil
        AppPrompt.shared.showingPrompt = nil
    }
}

struct CameraPromptView: View {
    @Environment(\.openURL) private var openURL: OpenURLAction

    var prompt: Prompt {
        return .init(symbol: "camera", title: "Enable Camera", view: AnyView(self.text), actionLabel: "Open Settings", action: {
            if let url = URL(string: UIApplication.openSettingsURLString) {
                openURL(url)
            }
        })
    }

    var body: some View {
        FullPrompt(prompt) {
            AppPrompt.shared.showingPrompt = nil
        }
    }

    @ViewBuilder
    var text: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Squirkle Connect needs access to your camera to scan the device's QR code")
                .multilineTextAlignment(.leading)

            Text("Devices cannot be added without the camera and/or the QR code")
                .multilineTextAlignment(.leading)
        }
    }
}

struct StatusIndicator: View {
    let status: DeviceStatus

    var color: Color {
        switch status {
            case .offline:
                Color.red
            case .online:
                Color.green
            case .refreshing:
                Color.clear
        }
    }

    var body: some View {
        if status != DeviceStatus.refreshing {
            Circle()
                .fill(color)
                .frame(width: 12, height: 12)
                .overlay(
                    Circle()
                        .stroke(Color.white, lineWidth: 2)
                )
                .shadow(color: color.opacity(0.5), radius: 2)
        } else {
            ProgressView()
                .progressViewStyle(.circular)
                .frame(width: 12, height: 12)
        }
    }
}

struct DeviceIconView: View {
    let device: Device

    var body: some View {
        deviceImage
            .resizable()
            .aspectRatio(contentMode: .fit)
            .frame(width: 40, height: 40)
            .padding(8)
            .background(Color.secondary.opacity(0.1))
            .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    var deviceImage: Image {
		let osType = device.os

        switch osType {
			case .windows:
				return Image("Windows")
			case .macos:
				return Image("macOS")
			case .linux:
				return Image("Linux")
			default:
				return Image(systemName: "desktopcomputer")
        }
    }
}

struct DeleteButton: View {
    let action: () -> Void
    
    var body: some View {
        Button(action: action) {
            Image(systemName: "trash")
                .foregroundStyle(.red)
                .offset(x: 60)
        }
        .padding()
    }
}

enum DeviceStatus {
    case offline
    case online
    case refreshing
}

#Preview {
    ContentView()
}
