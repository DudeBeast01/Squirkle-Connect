//
//  Squirkle_ConnectApp.swift
//  Squirkle Connect
//
//  Created by Elijah Klaumann on 8/26/24.
//

import SwiftUI
import WidgetKit

@main
struct Squirkle_ConnectApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate: AppDelegate

    static var delegate: AppDelegate = .shared

    @Environment(\.scenePhase) private var scenePhase

    /// User-chosen appearance: system, light or dark
    @AppStorage("appAppearance") private var appearance: String = "system"

    private var appearanceOverride: ColorScheme? {
        switch appearance {
            case "light": return .light
            case "dark": return .dark
            default: return nil
        }
    }

    init() {
        // AsyncImage uses the shared cache; the default is too small for artwork
        URLCache.shared = URLCache(memoryCapacity: 50_000_000, diskCapacity: 200_000_000)
    }

    var body: some Scene {
        WindowGroup {
			ZStack {
				if UserDefaults.standard.value(forKey: "onboarded") != nil ? UserDefaults.standard.bool(forKey: "onboarded") : false {
					ContentView()
				} else {
					OnboardingView() 
				}
			}
			.onAppear {
				Self.delegate = self.delegate
				RemoteShortcuts.updateAppShortcutParameters()
				SystemNowPlaying.shared.resume()
				VolumeButtons.shared.update()
			}
			.preferredColorScheme(appearanceOverride)
			// Leaving the app: widgets should show what was just playing
			.onChange(of: scenePhase) { _, phase in
				VolumeButtons.shared.update(appActive: phase == .active)
				if phase == .active {
					SystemNowPlaying.shared.resume()
				}
				if phase == .background {
					WidgetCenter.shared.reloadAllTimelines()
				}
			}
        }
    }
}
