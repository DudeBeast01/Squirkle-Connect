// Made by Lumaa

import SwiftUI

struct BrowserTabView: View {
    @EnvironmentObject private var device: Device

    let tab: BrowserTab

    /// Rows asked for at a time. Apple allows up to 100 for library lists.
    private static let pageSize: Int = 30
    /// The next page is requested while this many rows are left, so it has arrived
    /// by the time the end is reached instead of the list stalling there.
    private static let prefetchDistance: Int = 8

    @State private var elms: [LibraryElement] = []
    @State private var offset: Int = 0

    @State private var isLoading: Bool = true
    @State private var isLoadingMore: Bool = false
    @State private var canLoadMore: Bool = true
    /// Coming back from an album keeps the list and its scroll position, instead of loading it again
    @State private var hasLoaded: Bool = false
    /// True while Play or Shuffle is queueing songs, so a second tap can't start another run
    @State private var isStarting: Bool = false

    private let columns = UserDevice.shared.isPad ? [
        GridItem(.flexible()),
        GridItem(.flexible()),
        GridItem(.flexible()),
        GridItem(.flexible())
    ] : [
        GridItem(.flexible()),
        GridItem(.flexible())
    ]

    init(_ tab: BrowserTab) {
        self.tab = tab
    }

    var body: some View {
        ZStack {
            if isLoading {
                ProgressView()
                    .progressViewStyle(.circular)
            } else {
                library
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: UIColor.systemBackground))
        .task {
            await self.loadFirstPage()
        }
    }

    var library: some View {
        ScrollView(.vertical) {
            switch tab {
                case .albums, .playlists:
                    grid
                case .songs:
                    songs
                case .artists:
                    artists
            }

            // Space is kept for the spinner, so it appearing never moves the list
            if self.canLoadMore {
                Color.clear
                    .frame(height: 50.0)
                    .overlay {
                        if self.isLoadingMore {
                            ProgressView()
                                .progressViewStyle(.circular)
                        }
                    }
            }
        }
        .navigationTitle(Text(tab.localized))
        .navigationBarTitleDisplayMode(.large)
    }

    private var grid: some View {
        LazyVGrid(columns: columns, alignment: .center) {
            ForEach(self.elms) { elm in
                NavigationLink {
                    destination(for: elm)
                } label: {
                    switch elm {
                        case .album(let a):
                            LibraryRow(from: a)
                        case .playlist(let p):
                            LibraryRow(from: p)
                        default:
                            EmptyView()
                    }

                }
                .buttonStyle(PlainButtonStyle())
                .onAppear {
                    loadMoreIfNeeded(elm)
                }
            }
        }
    }

    private var songs: some View {
        VStack(spacing: 0) {
            playShuffleBar

            LazyVStack(spacing: 0) {
                Divider()

                ForEach(self.elms) { elm in
                    if case .song(let track) = elm {
                        Button {
                            Task { await self.playHref(href: track.href) }
                        } label: {
                            LibraryTrackRow(track, number: track.trackNumber, showCover: true)
                                .padding(.vertical, 5.0)
                        }
                        .buttonStyle(.plain)
                        .onAppear {
                            loadMoreIfNeeded(elm)
                        }

                        Divider()
                    }
                }
            }
        }
        .padding(.horizontal)
    }

    /// Play and Shuffle at the top of the Songs list, like Apple Music
    private var playShuffleBar: some View {
        HStack(spacing: 12.0) {
            Button {
                Task { await self.startLibrary(shuffled: false) }
            } label: {
                Label("Play", systemImage: "play.fill")
                    .frame(maxWidth: .infinity)
            }

            Button {
                Task { await self.startLibrary(shuffled: true) }
            } label: {
                Label("Shuffle", systemImage: "shuffle")
                    .frame(maxWidth: .infinity)
            }
        }
        .font(.headline)
        .buttonStyle(.bordered)
        .buttonBorderShape(.roundedRectangle(radius: 12.0))
        .controlSize(.large)
        .disabled(self.isStarting || self.elms.isEmpty)
        .sensoryFeedback(.impact, trigger: self.isStarting)
        .padding(.top, 8.0)
        .padding(.bottom, 12.0)
    }

    private var artists: some View {
        LazyVStack(spacing: 0) {
            ForEach(self.elms) { elm in
                if case .artist(let artist) = elm {
                    NavigationLink {
                        LibraryArtistView(artist: artist)
                            .environmentObject(device)
                    } label: {
                        HStack(spacing: 12) {
                            ArtworkImage(url: URL(string: artist.artwork), pointSize: 50, symbol: "person.fill")
                                .frame(width: 50, height: 50)
                                .clipShape(Circle())

                            Text(artist.name)
                                .font(.body)
                                .lineLimit(1)

                            Spacer()
                        }
                        .padding(.vertical, 5.0)
                    }
                    .buttonStyle(.plain)
                    .onAppear {
                        loadMoreIfNeeded(elm)
                    }

                    Divider()
                }
            }
        }
        .padding(.horizontal)
    }

    @ViewBuilder
    private func destination(for elm: LibraryElement) -> some View {
        Group {
            switch elm {
                case .album(let a):
                    LibraryAlbumView(a)
                case .playlist(let p):
                    LibraryPlaylistView(p)
                case .artist(let a):
                    LibraryArtistView(artist: a)
                case .tab(let t):
                    BrowserTabView(t)
                case .song(_):
                    EmptyView()
            }
        }
        .environmentObject(device)
    }

    private func loadMoreIfNeeded(_ elm: LibraryElement) {
        guard self.elms.suffix(Self.prefetchDistance).contains(where: { $0.id == elm.id }) else { return }
        Task { await self.loadMore() }
    }
}

extension BrowserTabView {
    @MainActor
    func loadFirstPage() async {
        guard !self.hasLoaded else { return }

        do {
            let page = try await self.getLibrary(limit: Self.pageSize, offset: 0)
            guard !Task.isCancelled else { return }

            self.elms = page
            self.offset = Self.pageSize
            self.canLoadMore = !page.isEmpty
            self.hasLoaded = true
        } catch {
            // Not marked as loaded, so coming back to this tab tries again
            debugLog("Error getting library: \(error)")
        }

        if !Task.isCancelled {
            self.isLoading = false
        }
    }

    @MainActor
    func loadMore() async {
        guard self.hasLoaded, !self.isLoadingMore, self.canLoadMore else { return }

        self.isLoadingMore = true
        defer { self.isLoadingMore = false }

        do {
            let more = try await self.getLibrary(limit: Self.pageSize, offset: self.offset)
            if more.isEmpty {
                self.canLoadMore = false
            } else {
                // A library that changes while browsing can repeat a row, and a
                // repeated ID makes a lazy list jump and reuse the wrong views
                var known = Set(self.elms.map(\.id))
                self.elms.append(contentsOf: more.filter { known.insert($0.id).inserted })
                self.offset += Self.pageSize
            }
        } catch {
            // The list can still be paged: reaching the last rows again tries once more
            debugLog("Error loading more: \(error)")
        }
    }

    func playHref(href: String) async {
        do {
            let path: String = device.useV2 ? "playback/play-href" : "playback/play-item-href"
            _ = try await device.sendRequest(endpoint: path, method: "POST", body: ["href": href])
        } catch {
            debugLog("Error playing track: \(error)")
        }
    }

    /// How many songs Play and Shuffle line up. Each one is its own request to Cider,
    /// so a whole library is never queued at once.
    private static let queueSize: Int = 40

    /// Plays the library from the top, or a random pick of it.
    ///
    /// The first song starts straight away and the rest are added behind it in the
    /// background, so music begins without waiting for the whole queue.
    @MainActor
    func startLibrary(shuffled: Bool) async {
        guard !self.isStarting else { return }
        self.isStarting = true
        defer { self.isStarting = false }

        var tracks: [LibraryTrack]
        if shuffled {
            tracks = await self.randomTracks(count: Self.queueSize)
        } else {
            tracks = self.loadedTracks
            // Not enough on screen yet: take one more page so Play has a queue to line up
            if tracks.count < Self.queueSize, self.canLoadMore {
                await self.loadMore()
                tracks = self.loadedTracks
            }
        }

        // Songs without a catalog entry can't be played or queued by Cider
        tracks = Array(tracks.filter { $0.catalogId != "[UNKNOWN]" }.prefix(Self.queueSize))
        guard let first = tracks.first else {
            debugLog("Play/Shuffle: no songs to play")
            return
        }

        // Play goes in order and Shuffle gets Cider's shuffle turned on, like Apple Music
        await self.setShuffle(shuffled)
        await self.playHref(href: first.href)

        for track in tracks.dropFirst() {
            guard !Task.isCancelled else { return }
            await self.queueLater(track)
        }
    }

    /// The songs the list has loaded so far, in order
    private var loadedTracks: [LibraryTrack] {
        self.elms.compactMap { elm in
            if case .song(let track) = elm { return track }
            return nil
        }
    }

    /// A random pick from the whole library. Cider doesn't always say how big it is, so this
    /// guesses a position and narrows the range each time the guess lands past the last song.
    private func randomTracks(count: Int) async -> [LibraryTrack] {
        var picked: [LibraryTrack] = []
        var known = Set<String>()
        var upper = 5_000
        var attempts = 0

        while picked.count < count, attempts < 25 {
            attempts += 1
            let offset = upper > 1 ? Int.random(in: 0..<upper) : 0

            let page = (try? await self.getSongs(limit: 25, offset: offset)) ?? []
            if page.isEmpty {
                // Past the end: look earlier, and stop once the start itself is empty
                if offset == 0 { break }
                upper = offset
                continue
            }

            for track in page.shuffled().prefix(8) where known.insert(track.id).inserted {
                picked.append(track)
            }
        }

        return picked.shuffled()
    }

    /// Adds a song to the end of Cider's queue. The catalog id is tried first; a song that
    /// only exists in the library is added by its library id.
    private func queueLater(_ track: LibraryTrack) async {
        let path: String = device.useV2 ? "queue/add-later" : "playback/play-later"

        if !track.catalogId.hasPrefix("[") {
            do {
                _ = try await device.sendRequest(endpoint: path, method: "POST", body: ["id": track.catalogId, "type": "song"])
                return
            } catch {
                debugLog("Queueing \(track.name) by catalog id failed: \(error)")
            }
        }

        do {
            _ = try await device.sendRequest(endpoint: path, method: "POST", body: ["id": track.id, "type": "library-songs"])
        } catch {
            debugLog("Queueing \(track.name) failed: \(error)")
        }
    }

    /// Turns Cider's shuffle on or off. Nothing is sent when it is already right.
    private func setShuffle(_ on: Bool) async {
        do {
            let path: String = device.useV2 ? "playback/shuffle" : "playback/shuffle-mode"
            let reply = try await device.sendRequest(endpoint: path)
            let info = reply as? [String: Any]

            let current: Bool = device.useV2
                ? (info?["enabled"] as? Bool ?? false)
                : ((info?["value"] as? Int ?? 0) == 1)
            guard current != on else { return }

            let toggle: String = device.useV2 ? "playback/shuffle/toggle" : "playback/toggle-shuffle"
            _ = try await device.sendRequest(endpoint: toggle, method: "POST")
        } catch {
            debugLog("Error setting shuffle: \(error)")
        }
    }

    func getLibrary(limit: Int, offset: Int) async throws -> [LibraryElement] {
        switch self.tab {
            case .albums:
                return try await self.getAlbums(limit: limit, offset: offset).map { LibraryElement.album($0) }
            case .playlists:
                return try await self.getPlaylists(limit: limit, offset: offset).map { LibraryElement.playlist($0) }
            case .songs:
                return try await self.getSongs(limit: limit, offset: offset).map { LibraryElement.song($0) }
            case .artists:
                return try await self.getArtists(limit: limit, offset: offset).map { LibraryElement.artist($0) }
        }
    }

    func getAlbums(limit: Int, offset: Int) async throws -> [LibraryAlbum] {
        let data = try await device.runAppleMusicAPI(path: "/v1/me/library/albums?limit=\(limit)&offset=\(offset)")
        guard let arrayd = data as? [[String: Any]] else { return [] }

        return arrayd
            .filter { ($0["type"] as? String) == "library-albums" }
            .map { LibraryAlbum(data: $0) }
    }

    func getPlaylists(limit: Int, offset: Int) async throws -> [LibraryPlaylist] {
        let data = try await device.runAppleMusicAPI(path: "/v1/me/library/playlists?limit=\(limit)&offset=\(offset)")
        guard let arrayd = data as? [[String: Any]] else { return [] }

        return arrayd
            .filter { ($0["type"] as? String) == "library-playlists" }
            .map { LibraryPlaylist(data: $0) }
    }

    func getSongs(limit: Int, offset: Int) async throws -> [LibraryTrack] {
        let data = try await device.runAppleMusicAPI(path: "/v1/me/library/songs?limit=\(limit)&offset=\(offset)")
        guard let arrayd = data as? [[String: Any]] else { return [] }

        return arrayd
            .filter { ($0["type"] as? String) == "library-songs" }
            .map { LibraryTrack(data: $0) }
    }

    func getArtists(limit: Int, offset: Int) async throws -> [LibraryArtist] {
        let data = try await device.runAppleMusicAPI(path: "/v1/me/library/artists?limit=\(limit)&offset=\(offset)")
        guard let arrayd = data as? [[String: Any]] else { return [] }

        return arrayd
            .filter { ($0["type"] as? String) == "library-artists" }
            .map { LibraryArtist(data: $0) }
    }
}
