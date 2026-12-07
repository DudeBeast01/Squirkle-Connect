// Made by Lumaa

import SwiftUI
import WidgetKit
import UIKit

struct DevicesView: View {
    @Environment(\.dismiss) private var dismiss: DismissAction

    @AppStorage("refreshInterval") private var refreshInterval: Double = 10.0

    @State private var isRefreshing: Bool = false
    /// The computer the whole app plays to, shared with Home
    @AppStorage("homeDeviceID") private var selectedDeviceID: String = ""

    @State private var scannedCode: String?
    @State private var isShowingScanner = false
    @State private var isShowingGuide = false

    @State private var activityCheckTimer: Timer? = nil
    
    // Send to Cider functionality
    @StateObject private var currentMusicService = CurrentMusicService.shared
    @State private var showingSendToCiderAlert = false
    @State private var selectedDeviceForSending: Device?
    @State private var isSendingToCider = false
    @State private var sendResultAlert: SendResultAlert? = nil

    @ObservedObject private var deviceManager: DeviceManager = .shared

    private var devices: [Device] {
        deviceManager.devices
    }

    private var selectedID: UUID? {
        (devices.first { $0.id.uuidString == selectedDeviceID } ?? devices.first)?.id
    }

    private func select(_ device: Device) {
        selectedDeviceID = device.id.uuidString
        UserDefaults.standard.set(selectedDeviceID, forKey: SystemNowPlaying.deviceKey)
        // Widgets without their own choice follow the app
        UserDefaults.main.set(selectedDeviceID, forKey: "widgetDeviceID")
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// The JSON another Squirkle Connect install needs to pair with this Cider
    private func pairingJSON(for device: Device) -> String {
        let payload: [String: Any] = [
            "address": device.host,
            "token": device.token,
            "method": device.connectionMethod.rawValue,
            "initialData": [
                "version": device.version,
                "platform": device.platform.rawValue,
                "os": device.os?.rawValue ?? CiderClient.Platform.unknown.rawValue
            ]
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
              let string = String(data: data, encoding: .utf8) else { return "{}" }
        return string
    }

    var body: some View {
        List {
            if devices.count > 0 {
                ForEach(devices) { device in
                    Button {
                        select(device)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: device.id == selectedID ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(device.id == selectedID ? Color.cider : Color.secondary)
                            DeviceRowView(device: device, hasCurrentMusic: currentMusicService.currentTrack?.hasValidData == true)
                        }
                        .contentShape(Rectangle())
                    }
                    .tint(Color.primary)
                    .accessibilityAddTraits(device.id == selectedID ? .isSelected : [])
                    .contextMenu {
                        Button {
                            UIPasteboard.general.string = pairingJSON(for: device)
                        } label: {
                            Label("Copy Pairing JSON", systemImage: "doc.on.doc")
                        }
                        ShareLink(item: pairingJSON(for: device)) {
                            Label("Share Pairing JSON", systemImage: "square.and.arrow.up")
                        }
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        Button(role: .destructive) {
                            DeviceManager.shared.remove(device)
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                        .tint(Color.red)

                        Button {
                            selectedDeviceForSending = device
                            currentMusicService.updateCurrentTrack()
                            // Add a small delay to allow track info to update
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                                showingSendToCiderAlert = true
                            }
                        } label: {
                            Label("Send to Cider", systemImage: "music.note.list")
                        }
                        .tint(Color.pink) // AM color? allegedly
                        .disabled(!(currentMusicService.currentTrack?.hasValidData ?? false) || !device.isActive)
                    }
                }
            } else {
                ContentUnavailableView {
                    Text("No devices")
                        .bold()
                } description: {
                    Text("Add a Cider device by tapping the plus icon in the top right corner. Troubleshoot errors with the button next to it.")
                }
                .listRowInsets(.all, 0.0)
                .listRowSpacing(0.0)
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.insetGrouped)
        .sensoryFeedback(.selection, trigger: selectedDeviceID)
        .task {
            await self.refreshDevices()
        }
        .refreshable {
            await self.refreshDevices()
        }

        .toolbar {
            ToolbarItem(placement: .principal) {
                header
            }

            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    isShowingGuide = true
                } label: {
                    Label("Connection Guide", systemImage: "book.and.wrench")
                        .foregroundStyle(Color.cider)
                }
            }

            ToolbarSpacer(.fixed, placement: .topBarTrailing)

            ToolbarItem(placement: .topBarTrailing) {
                AddDeviceView(isShowingScanner: $isShowingScanner, scannedCode: $scannedCode) { connection in
					DeviceManager.shared.connectionInfo = connection
					AppPrompt.shared.showingPrompt = .newDevice
                }
                .buttonStyle(.glassProminent)
                .tint(Color.cider)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $isShowingGuide) {
            ConnectionGuideView()
        }
        .alert("Send to Cider", isPresented: $showingSendToCiderAlert) {
            Button("Cancel", role: .cancel) { }
            if !currentMusicService.hasMediaAccess {
                Button("Grant Permission") {
                    // This will trigger permission request
                    currentMusicService.updateCurrentTrack()
                }
            } else if let track = currentMusicService.currentTrack, track.hasValidData {
                Button("Send") {
                    if let device = selectedDeviceForSending {
                        sendCurrentMusicToCider(device: device)
                    }
                }
                .disabled(isSendingToCider)
            } else {
                Button("Refresh") {
                    currentMusicService.updateCurrentTrack()
                    // Re-show alert after refresh
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                        showingSendToCiderAlert = true
                    }
                }
            }
        } message: {
            if !currentMusicService.hasMediaAccess {
                Text("This app needs permission to access your media library to detect currently playing music. Please grant permission to continue.")
            } else if let track = currentMusicService.currentTrack, track.hasValidData {
                if isSendingToCider {
                    Text("Sending \"\(track.title)\" by \(track.artist) to \(selectedDeviceForSending?.friendlyName ?? "Cider")...")
                } else {
                    Text("Send \"\(track.title)\" by \(track.artist) to \(selectedDeviceForSending?.friendlyName ?? "Cider")?")
                }
            } else {
                Text("No music is currently playing on this device. Start playing music in Apple Music, Spotify, or another music app, then try 'Refresh'.")
            }
        }
        .alert(item: $sendResultAlert) { alert in
            Alert(
                title: Text(alert.title),
                message: Text(alert.message),
                dismissButton: .default(Text("OK"))
            )
        }
        .onAppear {
            self.startActivityChecking()
            currentMusicService.updateCurrentTrack()
        }
        .onDisappear {
            self.stopActivityChecking()
        }
    }

    var header: some View {
        HStack(spacing: 12) {
            Image("Logo")
                .resizable()
                .scaledToFit()
                .frame(height: 40)

            Text("Squirkle Connect")
                .font(.title2)
                .fontWeight(.bold)
        }
        .frame(maxWidth: .infinity)
    }

    @MainActor
    func refreshDevices() async {
        isRefreshing = true

        for device in DeviceManager.shared.devices {
            await DeviceManager.shared.checkDeviceActivity(device)
        }

        // Simulate a slight delay to show the refresh indicator
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        isRefreshing = false
    }

    @MainActor
    func refreshDevice(_ device: Device) async {
        isRefreshing = true

        await DeviceManager.shared.checkDeviceActivity(device)

        // Simulate a slight delay to show the refresh indicator
        try? await Task.sleep(nanoseconds: 1_000_000_000)

        isRefreshing = false
    }

    private func finishRefreshing() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            self.isRefreshing = false
        }
    }

    func startActivityChecking() {
        stopActivityChecking() // Ensure we're not running multiple timers

        // Schedule refreshes based on the refresh interval
        activityCheckTimer = Timer.scheduledTimer(withTimeInterval: refreshInterval, repeats: true) { _ in
            for device in DeviceManager.shared.devices {
                Task { await DeviceManager.shared.checkDeviceActivity(device) }
            }
        }
    }

    func stopActivityChecking() {
        activityCheckTimer?.invalidate()
        activityCheckTimer = nil
    }
    
    private func sendCurrentMusicToCider(device: Device) {
        guard !isSendingToCider else { return }
        
        isSendingToCider = true
        
        Task {
            let success = await currentMusicService.sendToCider(device: device)
            
            await MainActor.run {
                isSendingToCider = false
                
                if success {
                    sendResultAlert = SendResultAlert(
                        title: "Success",
                        message: "Successfully sent music to \(device.friendlyName)"
                    )
                } else {
                    sendResultAlert = SendResultAlert(
                        title: "Failed",
                        message: "Could not send music to \(device.friendlyName). Make sure the device is connected and try again."
                    )
                }
            }
        }
    }
}

struct SendResultAlert: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}
