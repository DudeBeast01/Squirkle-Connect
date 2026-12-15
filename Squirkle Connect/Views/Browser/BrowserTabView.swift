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

    /// Alphabetical order for the loaded rows, or Apple's own order
    @AppStorage("librarySortAZ") private var sortAZ: Bool = false

    /// The loaded rows in display order. Sorting the whole array keeps the
    /// order right as more pages arrive.
    private var sortedElms: [LibraryElement] {
        guard sortAZ else { return elms }
        return elms.sorted {
            $0.sortTitle.localizedCaseInsensitiveCompare($1.sortTitle) == .orderedAscending
        }
    }

    @State private var isLoading: Bool = true
    @State private var isLoadingMore: Bool = false
    @State private var canLoadMore: Bool = true
    /// Coming back from an album keeps the list and its scroll position, instead of loading it again
    @State private var hasLoaded: Bool = false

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
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Order", selection: $sortAZ) {
                        Text("Apple's Order").tag(false)
                        Text("A to Z").tag(true)
                    }
                } label: {
                    Image(systemName: sortAZ ? "arrow.up.arrow.down.circle.fill" : "arrow.up.arrow.down.circle")
                }
                .accessibilityLabel("Sort library")
            }
        }
    }

    private var grid: some View {
        LazyVGrid(columns: columns, alignment: .center) {
            ForEach(self.sortedElms) { elm in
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
        LazyVStack(spacing: 0) {
            ForEach(self.sortedElms) { elm in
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
        .padding(.horizontal)
    }

    private var artists: some View {
        LazyVStack(spacing: 0) {
            ForEach(self.sortedElms) { elm in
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
