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
    @State private var copiedDiagnostics: Int = 0

    /// Plain-text summary of the app and its Cider connections, for bug reports
    private var diagnostics: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "Unknown"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "Unknown"
        var lines: [String] = [
            "Squirkle Connect \(version) (\(build))",
            "iOS \(UIDevice.current.systemVersion) · \(UIDevice.current.model)",
            "Devices: \(DeviceManager.shared.devices.count)"
        ]
        for device in DeviceManager.shared.devices {
            lines.append("")
            lines.append("- \(device.friendlyName)")
            lines.append("  host: \(device.host) (\(device.connectionMethod.rawValue))")
            lines.append("  cider: \(device.version) · \(device.platform.rawValue) · \(device.os?.rawValue ?? "unknown")")
            lines.append("  online: \(device.isActive)")
        }
        return lines.joined(separator: "\n")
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

                    Button {
                        UIPasteboard.general.string = diagnostics
                        copiedDiagnostics += 1
                    } label: {
                        Label("Copy Connection Diagnostics", systemImage: "doc.on.doc")
                    }
                    .sensoryFeedback(.success, trigger: copiedDiagnostics)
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
