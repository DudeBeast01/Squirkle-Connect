// Made by Lumaa, edited by claude/dudebeast01

import SwiftUI
import UIKit

struct SettingsView: View {
    @Environment(\.openURL) private var openURL: OpenURLAction
    @Environment(\.dismiss) private var dismiss: DismissAction

    // advanced
    @AppStorage("alwaysOn") private var alwaysOn: Bool = false
    @AppStorage("alertLiveActivity") private var alertLiveActivity: Bool = false
    @AppStorage("requireBiometricLock") private var requireBiometricLock: Bool = false
    @AppStorage(LockScreenStyle.enabledKey) private var liveActivities: Bool = true
    @AppStorage(LockScreenStyle.styleKey) private var lockScreenStyle: String = LockScreenStyle.system.rawValue

    @AppStorage(VolumeButtons.enabledKey) private var volumeButtons: Bool = false

    // devices
    @AppStorage("deviceDetails") private var deviceDetails: Bool = false
    @AppStorage("refreshInterval") private var refreshInterval: Double = 10.0

	// other
	@State private var onboardingScreen: Bool = false
    @State private var exported: Int = 0
    @State private var imported: Int = 0
    @State private var importFailed: Bool = false

    /// Settings worth carrying to another install
    private static let exportKeys: [String] = [
        "refreshInterval", "deviceDetails", "alwaysOn", "alertLiveActivity",
        "requireBiometricLock", LockScreenStyle.enabledKey, LockScreenStyle.styleKey,
        VolumeButtons.enabledKey, "showLyricsPanel", "homeDeviceID"
    ]

    private var exportPayload: [String: Any] {
        var payload: [String: Any] = ["exportedAt": ISO8601DateFormatter().string(from: Date())]
        for key in Self.exportKeys {
            if let value = UserDefaults.standard.object(forKey: key) {
                payload[key] = value
            }
        }
        return payload
    }

    var body: some View {
        NavigationStack {
            List {
                Section(header: Text("Feedback")) {
                    Button {
                        if let url = URL(string: "https://github.com/DudeBeast01/Squirkle-Connect/issues/new") {
                            openURL(url)
                        }
                    } label: {
                        Label("Report a Bug", systemImage: "ladybug.fill")
                    }
                }

                Section {
                    Toggle("Live Activities", isOn: $liveActivities)

                    if liveActivities {
                        Picker("Style", selection: $lockScreenStyle) {
                            ForEach(LockScreenStyle.allCases) { style in
                                Text(style.title).tag(style.rawValue)
                            }
                        }
                    }
                } header: {
                    Text("Lock Screen")
                } footer: {
                    Text("Apple player plays silent audio, so it stops other music on this iPhone while Cider is playing.")
                }
                .onChange(of: liveActivities) { _, _ in SystemNowPlaying.shared.resume() }
                .onChange(of: lockScreenStyle) { _, _ in SystemNowPlaying.shared.resume() }

                Section {
                    Toggle("Volume Buttons Control Cider", isOn: $volumeButtons)
                        .onChange(of: volumeButtons) { _, _ in VolumeButtons.shared.update() }
                } header: {
                    Text("Controls")
                } footer: {
                    Text("While Squirkle Connect is open, the volume buttons change Cider's volume instead of this device's.")
                }

                Section(header: Text("Advanced")) {
                    Toggle("Always-on Immersive", isOn: $alwaysOn)

                    Toggle("Require Face ID", isOn: $requireBiometricLock)

                    Toggle(isOn: $alertLiveActivity) {
                        HStack(spacing: 8.0) {
                            unstablePill

                            Text("Playback Notification")
                        }
                    }
                    .disabled(!liveActivities || lockScreenStyle != LockScreenStyle.card.rawValue)
                }

                Section(header: Text("Devices")) {
                    Toggle("Device Information", isOn: $deviceDetails)

                    VStack(alignment: .leading) {
                        HStack(alignment: .center) {
                            Text("Refresh Interval")
                                .foregroundStyle(Color(uiColor: UIColor.label))
                            Spacer()
                            Text("\(Int(refreshInterval)) seconds")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        Slider(value: $refreshInterval, in: 5...60, step: 5) {
                            Text("Refresh Interval: \(Int(refreshInterval)) seconds")
                        }
                    }
                }

                Section {
                    Button {
                        if let data = try? JSONSerialization.data(withJSONObject: exportPayload, options: [.prettyPrinted, .sortedKeys]),
                           let string = String(data: data, encoding: .utf8) {
                            UIPasteboard.general.string = string
                            exported += 1
                        }
                    } label: {
                        Label("Export Settings", systemImage: "square.and.arrow.up")
                    }

                    Button {
                        guard let raw = UIPasteboard.general.string,
                              let data = raw.data(using: .utf8),
                              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                            importFailed = true
                            return
                        }
                        for (key, value) in dict where key != "exportedAt" {
                            UserDefaults.standard.set(value, forKey: key)
                        }
                        imported += 1
                    } label: {
                        Label("Import Settings from Clipboard", systemImage: "square.and.arrow.down")
                    }
                } header: {
                    Text("Backup")
                } footer: {
                    Text("Copies your settings as JSON, or restores them from a JSON text on the clipboard.")
                }
                .sensoryFeedback(.success, trigger: exported)
                .sensoryFeedback(.success, trigger: imported)
                .alert("Couldn't Import", isPresented: $importFailed) {
                    Button("OK", role: .cancel) {}
                } message: {
                    Text("The clipboard doesn't contain exported settings JSON.")
                }

				Section {
					Button {
						self.onboardingScreen = true
					} label: {
						Text("Show Onboarding")
					}
				}
				.fullScreenCover(isPresented: $onboardingScreen) {
					OnboardingView {
						self.onboardingScreen = false
					}
				}

                Section(header: Text("About")) {
					LabeledContent {
						Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "Unknown")
					} label: {
						Text("Version")
					}

                    NavigationLink {
                        ChangelogsView()
                    } label: {
                        Text("Changelogs")
                    }
                }

                Section {
                    NavigationLink {
                        ContributorsView()
                    } label: {
                        Text("Original Creators of Cider Remote")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle(Text("Settings"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                    }
                }
            }
        }
    }

    private var unstablePill: some View {
        Text("Unstable")
            .font(.caption)
            .padding(.horizontal, 6.0)
            .padding(.vertical, 3.0)
            .background(Color.blue)
            .foregroundStyle(Color.white)
            .clipShape(Capsule())
    }
}
