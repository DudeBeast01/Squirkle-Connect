import SwiftUI

/// Landing screen: music, library and search for the paired Cider
struct HomeView: View {
    /// Opens the app settings sheet, owned by `ContentView`
    var onSettings: () -> Void = {}

    @ObservedObject private var deviceManager: DeviceManager = .shared

    @AppStorage("refreshInterval") private var refreshInterval: Double = 10.0

    /// Chosen in the device list
    @AppStorage("homeDeviceID") private var homeDeviceID: String = ""

    /// The device Home's music comes from and plays on
    private var homeDevice: Device? {
        deviceManager.devices.first { $0.id.uuidString == homeDeviceID } ?? deviceManager.devices.first
    }

    @State private var viewingDevice: Device? = nil
    /// Sleep-timer minutes requested by a shortcut
    @State private var pendingSleepMinutes: Int? = nil
    /// Bumped by pull to refresh so the music rows reload too
    @State private var feedReloadToken: Int = 0
    @State private var selectedTab: HomeTab = .home
    @StateObject private var miniPlayer = MiniPlayerModel()
    /// Read once, so it stays what was playing the last time the app was used
    @State private var lastSession: LastPlayed? = LastPlayed.load()
    @State private var volumeDevice: Device? = nil
    @AppStorage("showLyricsPanel") private var showLyricsPanel: Bool = false
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.scenePhase) private var scenePhase
    /// Why Surprise Me failed, shown in an alert
    @State private var surpriseError: String? = nil
    @State private var isSurprising: Bool = false

    enum HomeTab: String, Hashable {
        case library
        case home
        case radio
        case search
    }

    private var greeting: String {
        switch Calendar.current.component(.hour, from: Date()) {
            case 5..<12:
                return "Good morning"
            case 12..<18:
                return "Good afternoon"
            default:
                return "Good evening"
        }
    }

    var body: some View {
        Group {
            if let homeDevice {
                HStack(spacing: 0) {
                    tabs(homeDevice)

                    if UserDevice.shared.isPad && sizeClass == .regular && showLyricsPanel {
                        LyricsPanel(device: homeDevice)
                            .id(homeDevice.id)
                            .frame(width: 360)
                    }
                }
                .sheet(item: $volumeDevice) { device in
                    VolumeSheet(device: device)
                }
            } else {
                emptyDevicesStack
            }
        }
        .fullScreenCover(item: $viewingDevice, onDismiss: { pendingSleepMinutes = nil }) { device in
            MusicPlayerView(device: device, sleepTimerOnOpen: pendingSleepMinutes)
                .tint(Color.cider)
        }
        // The loop stops when Home is no longer visible. Checks already running are
        // left to finish, as a cancelled request would show the device as offline.
        .task {
            while !Task.isCancelled {
                for device in deviceManager.devices {
                    // The live socket already proves the home device is
                    // reachable, so don't also spend a request on it.
                    if device.id == homeDevice?.id, PlaybackSocket.shared.isConnected {
                        if !device.isActive { device.isActive = true }
                        continue
                    }
                    Task { await deviceManager.checkDeviceActivity(device) }
                }
                try? await Task.sleep(for: .seconds(max(refreshInterval, 1)))
            }
        }
    }

    @ViewBuilder
    private func tabs(_ device: Device) -> some View {
        TabView(selection: $selectedTab) {
            Tab("Library", systemImage: "play.square.stack", value: HomeTab.library) {
                tabStack(device, title: "Library") {
                    BrowserView(device: device, embedded: true)
                }
            }

            Tab("Home", systemImage: "house", value: HomeTab.home) {
                tabStack(device, title: greeting) {
                    homeTab(device)
                }
            }

            Tab("Radio", systemImage: "dot.radiowaves.left.and.right", value: HomeTab.radio) {
                tabStack(device, title: "Radio") {
                    // A new identity per device, so one PC's stations never show for another
                    RadioView(device: device) {
                        viewingDevice = device
                    }
                    .id(device.id)
                }
            }

            Tab("Search", systemImage: "magnifyingglass", value: HomeTab.search) {
                tabStack(device, title: "Search") {
                    SongSearchView(device: device)
                }
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .tabViewBottomAccessory {
            MiniPlayerView(device: device, model: miniPlayer) {
                viewingDevice = device
            } onVolume: {
                volumeDevice = device
            }
        }
        .task(id: device.id) {
            UserDefaults.standard.set(device.id.uuidString, forKey: SystemNowPlaying.deviceKey)
            miniPlayer.start(device)
            while !Task.isCancelled {
                // A shortcut asked for a sleep timer: open the player and start it
                if viewingDevice == nil, let minutes = UserDefaults.main.object(forKey: "pendingSleepMinutes") as? Int {
                    UserDefaults.main.removeObject(forKey: "pendingSleepMinutes")
                    pendingSleepMinutes = minutes
                    viewingDevice = device
                }
                // The full player does its own updating while it is open, the
                // shared socket pushes changes the rest of the time, and nobody
                // sees the bar in the background. Only poll as a fallback while
                // the socket is down.
                if viewingDevice == nil && scenePhase == .active {
                    await miniPlayer.refresh(device)
                }
                // Check again quickly until the device has answered
                try? await Task.sleep(for: .seconds(device.isActive ? 4 : 1))
            }
            PlaybackSocket.shared.stop()
        }
        .tint(.blue)
        .sensoryFeedback(.selection, trigger: selectedTab)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                adoptWidgetDevice()
                // Catch up straight away instead of waiting for the next check
                Task { await miniPlayer.refresh(device) }
            }
        }
    }

    /// Switching device from Control Center or a widget only changes the shared choice,
    /// so the app follows it when it opens
    private func adoptWidgetDevice() {
        guard let id = UserDefaults.main.string(forKey: "widgetDeviceID"), !id.isEmpty else { return }

        let seen = UserDefaults.standard.string(forKey: "lastSeenWidgetDeviceID")
        guard id != seen else { return }
        UserDefaults.standard.set(id, forKey: "lastSeenWidgetDeviceID")

        guard id != homeDeviceID, deviceManager.devices.contains(where: { $0.id.uuidString == id }) else { return }
        homeDeviceID = id
        UserDefaults.standard.set(id, forKey: SystemNowPlaying.deviceKey)
    }

    /// Every tab owns its navigation stack so pushed screens keep the tab bar.
    @ViewBuilder
    private func tabStack<Content: View>(_ device: Device, title: String, @ViewBuilder content: () -> Content) -> some View {
        NavigationStack {
            content()
                .id(device.id)
                .navigationTitle(title)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            onSettings()
                        } label: {
                            Image(systemName: "gear")
                        }
                    }
                    if UserDevice.shared.isPad && sizeClass == .regular {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button {
                                withAnimation { showLyricsPanel.toggle() }
                            } label: {
                                Label("Lyrics", systemImage: showLyricsPanel ? "quote.bubble.fill" : "quote.bubble")
                            }
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        NavigationLink {
                            DevicesView()
                        } label: {
                            Image(systemName: "desktopcomputer")
                        }
                    }
                }
        }
    }

    private var emptyDevicesStack: some View {
        NavigationStack {
            emptyDevices
                .navigationTitle("Home")
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            onSettings()
                        } label: {
                            Image(systemName: "gear")
                        }
                    }
                }
        }
    }

    @ViewBuilder
    private func homeTab(_ device: Device) -> some View {
        List {
            if !device.isActive {
                offlineBanner(device)
            }

            if let lastSession, device.isActive, miniPlayer.track?.title != lastSession.title {
                jumpBackIn(lastSession, device)
            }

            if device.isActive {
                Button {
                    Task {
                        if await surpriseMe(device) { viewingDevice = device }
                    }
                } label: {
                    HStack {
                        Label("Surprise Me", systemImage: "dice")
                        if isSurprising {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .tint(.primary)
                .disabled(isSurprising)
            }

            NavigationLink {
                HistoryView(device: device) {
                    viewingDevice = device
                }
            } label: {
                Label("Listening History", systemImage: "clock.arrow.circlepath")
            }

            // A new identity per device, so one PC's music never shows for another
            HomeFeedView(device: device, reloadToken: feedReloadToken) {
                viewingDevice = device
            }
            .id(device.id)
        }
        .listStyle(.insetGrouped)
        .refreshable {
            await refreshHome()
        }
        .alert("Couldn't Surprise You", isPresented: Binding(
            get: { surpriseError != nil },
            set: { if !$0 { surpriseError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(surpriseError ?? "")
        }
    }

    /// Plays a random song from the library
    @MainActor
    private func surpriseMe(_ device: Device) async -> Bool {
        guard !isSurprising else { return false }
        isSurprising = true
        defer { isSurprising = false }

        do {
            guard let song = try await randomLibrarySong(device),
                  let id = song["id"] as? String else {
                surpriseError = "No songs were found in your library."
                return false
            }

            let endpoint = device.useV2 ? "playback/play-href" : "playback/play-item-href"
            _ = try await device.sendRequest(endpoint: endpoint, method: "POST", body: ["href": "/v1/me/library/songs/\(id)"])
            return true
        } catch {
            surpriseError = "Cider didn't play the song (\(error))."
            return false
        }
    }

    /// Cider doesn't always say how big the library is, so this guesses a position
    /// and narrows the range each time the guess lands past the last song
    private func randomLibrarySong(_ device: Device) async throws -> [String: Any]? {
        var upper = 5_000

        while upper > 1 {
            let offset = Int.random(in: 0..<upper)
            // A position past the end can come back empty or as an error
            let songs = try? await librarySongs(device, offset: offset)
            if let song = songs?.randomElement() { return song }
            upper = offset
        }

        // Errors are let through here, so a real connection problem is reported
        return try await librarySongs(device, offset: 0).randomElement()
    }

    /// The same request the Library's Songs list makes
    private func librarySongs(_ device: Device, offset: Int) async throws -> [[String: Any]] {
        let reply = try await device.runAppleMusicAPI(path: "/v1/me/library/songs?limit=25&offset=\(offset)")
        return (reply as? [[String: Any]] ?? []).filter { $0["type"] as? String == "library-songs" }
    }

    private func offlineBanner(_ device: Device) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Label("Can't reach \(device.friendlyName)", systemImage: "wifi.exclamationmark")
                    .font(.headline)
                Text("Check that Cider is open and on the same network.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Button("Try Again") {
                    Task { await DeviceManager.shared.checkDeviceActivity(device) }
                }
                .buttonStyle(.bordered)
            }
            .padding(.vertical, 4)
        }
    }

    private func jumpBackIn(_ song: LastPlayed, _ device: Device) -> some View {
        Section("Jump Back In") {
            Button {
                Task {
                    if await song.play(on: device) {
                        lastSession = nil
                        viewingDevice = device
                    }
                }
            } label: {
                HStack(spacing: 12) {
                    ArtworkImage(url: song.artworkURL, pointSize: 64) {
                        Color.secondary.opacity(0.2)
                    }
                    .frame(width: 64, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 8))

                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.title).font(.headline)
                        Text(song.artist).font(.subheadline).foregroundStyle(.secondary)
                    }
                    .lineLimit(1)

                    Spacer()

                    Image(systemName: "play.fill")
                }
            }
            .tint(.primary)
        }
    }

    private var emptyDevices: some View {
        ContentUnavailableView {
            Label("No devices", systemImage: "desktopcomputer")
        } description: {
            Text("Pair with Cider on your computer to get started.")
        } actions: {
            NavigationLink("Manage Devices") {
                DevicesView()
            }
        }
    }

    @MainActor
    private func refreshHome() async {
        feedReloadToken += 1
        for device in deviceManager.devices {
            await deviceManager.checkDeviceActivity(device)
        }
    }
}
