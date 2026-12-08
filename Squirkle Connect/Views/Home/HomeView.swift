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
    @State private var surpriseFailed: Bool = false
    @State private var recentPlayFailed: Bool = false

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
        .fullScreenCover(item: $viewingDevice) { device in
            MusicPlayerView(device: device)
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

            recentRow(device)

            if device.isActive {
                Button {
                    Task {
                        if await surpriseMe(device) { viewingDevice = device }
                    }
                } label: {
                    Label("Surprise Me", systemImage: "dice")
                }
                .tint(.primary)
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
        .alert("Couldn't Surprise You", isPresented: $surpriseFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Cider didn't play a song from your library. Make sure it's open and your library has songs.")
        }
        .alert("Couldn't Play That Song", isPresented: $recentPlayFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Cider on \(device.friendlyName) didn't accept it. It may have been removed from your library.")
        }
    }

    /// A horizontal strip of the songs played recently, ready to play again
    @ViewBuilder
    private func recentRow(_ device: Device) -> some View {
        let recents = Array(LastPlayed.history().prefix(10))

        if device.isActive, !recents.isEmpty {
            Section("Recently Played") {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 10) {
                        ForEach(recents, id: \.songID) { song in
                            Button {
                                Task {
                                    if !(await song.play(on: device)) {
                                        recentPlayFailed = true
                                    }
                                }
                            } label: {
                                VStack(spacing: 4) {
                                    ArtworkImage(url: song.artworkURL, pointSize: 64) {
                                        Color.secondary.opacity(0.2)
                                    }
                                    .frame(width: 64, height: 64)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))

                                    Text(song.title)
                                        .font(.caption2)
                                        .lineLimit(1)
                                        .frame(width: 64)
                                }
                            }
                            .buttonStyle(.plain)
                            .tint(.primary)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 0))
            }
        }
    }

    /// Plays a random song from the library
    @MainActor
    private func surpriseMe(_ device: Device) async -> Bool {
        do {
            // The song count isn't always sent, so fall back to counting pages
            let first = try await device.runAppleMusicAPI(path: "/v1/me/library/songs?limit=1", returnContent: false)
            let top = first as? [String: Any]
            var total = ((top?["data"] as? [String: Any])?["meta"] as? [String: Any])?["total"] as? Int
                ?? (top?["meta"] as? [String: Any])?["total"] as? Int
                ?? 0

            if total == 0 {
                var offset = 0
                while offset < 20_000 {
                    let page = try await device.runAppleMusicAPI(path: "/v1/me/library/songs?limit=100&offset=\(offset)")
                    let count = (page as? [[String: Any]])?.count ?? 0
                    offset += count
                    if count < 100 { break }
                }
                total = offset
            }
            guard total > 0 else { surpriseFailed = true; return false }

            let pick = try await device.runAppleMusicAPI(path: "/v1/me/library/songs?limit=1&offset=\(Int.random(in: 0..<total))")
            guard let song = (pick as? [[String: Any]])?.first, let id = song["id"] as? String else {
                surpriseFailed = true
                return false
            }

            let endpoint = device.useV2 ? "playback/play-href" : "playback/play-item-href"
            let href = song["href"] as? String ?? "/v1/me/library/songs/\(id)"
            _ = try await device.sendRequest(endpoint: endpoint, method: "POST", body: ["href": href])
            return true
        } catch {
            surpriseFailed = true
            return false
        }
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
