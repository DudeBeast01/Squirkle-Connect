// Made by Lumaa

import SwiftUI

struct BrowserTabView: View {
    @EnvironmentObject private var device: Device

    let tab: BrowserTab

    @State private var elms: [LibraryElement] = []
    @State private var offset: Int = 10

    @State private var isLoading: Bool = true
    @State private var isLoadingMore: Bool = false
    @State private var canLoadMore: Bool = true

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
            defer { self.isLoading = false }
            self.elms = await self.getLibrary()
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

            if self.isLoadingMore {
                ProgressView()
                    .progressViewStyle(.circular)
                    .padding(.vertical, 15.0)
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
        LazyVStack(spacing: 0) {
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
        .padding(.horizontal)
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
                            AsyncImage(url: URL(string: artist.artwork)) { image in
                                image
                                    .resizable()
                                    .scaledToFill()
                            } placeholder: {
                                Color.secondary.opacity(0.2)
                            }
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
        // Reached the end of the loaded rows: fetch the next page
        guard elm.id == self.elms.last?.id else { return }
        Task { await self.loadMore() }
    }
}

extension BrowserTabView {
    @MainActor
    func loadMore() async {
        guard !self.isLoadingMore, self.canLoadMore else { return }

        self.isLoadingMore = true
        let more = await self.getLibrary(offset: self.offset)
        if more.isEmpty {
            self.canLoadMore = false
        } else {
            self.elms.append(contentsOf: more)
            self.offset += 10
        }
        self.isLoadingMore = false
    }

    func playHref(href: String) async {
        do {
            let path: String = device.useV2 ? "playback/play-href" : "playback/play-item-href"
            _ = try await device.sendRequest(endpoint: path, method: "POST", body: ["href": href])
        } catch {
            debugLog("Error playing track: \(error)")
        }
    }

    func getLibrary(limit: Int = 10, offset: Int = 0) async -> [LibraryElement] {
        switch self.tab {
            case .albums:
                return await self.getAlbums(limit: limit, offset: offset).map { LibraryElement.album($0) }
            case .playlists:
                return await self.getPlaylists(limit: limit, offset: offset).map { LibraryElement.playlist($0) }
            case .songs:
                return await self.getSongs(limit: limit, offset: offset).map { LibraryElement.song($0) }
            case .artists:
                return await self.getArtists(limit: limit, offset: offset).map { LibraryElement.artist($0) }
        }
    }

    func getAlbums(limit: Int = 10, offset: Int = 0) async -> [LibraryAlbum] {
        do {
            let data = try await device.runAppleMusicAPI(path: "/v1/me/library/albums?limit=\(limit)&offset=\(offset)")
            var libraries: [LibraryAlbum] = []

            if let arrayd = data as? [[String: Any]] {
                for l in arrayd {
                    let type: String = (l["type"] as? String ?? "[UNKNOWN]")
                    if type == "library-albums" {
                        libraries.append(.init(data: l))
                    }
                }
            }

            return libraries
        } catch {
            debugLog("Error getting library: \(error)")
        }

        return []
    }

    func getPlaylists(limit: Int = 10, offset: Int = 0) async -> [LibraryPlaylist] {
        do {
            let data = try await device.runAppleMusicAPI(path: "/v1/me/library/playlists?limit=\(limit)&offset=\(offset)")
            var libraries: [LibraryPlaylist] = []

            if let arrayd = data as? [[String: Any]] {
                for l in arrayd {
                    let type: String = (l["type"] as? String ?? "[UNKNOWN]")
                    if type == "library-playlists" {
                        libraries.append(.init(data: l))
                    }
                }
            }

            return libraries
        } catch {
            debugLog("Error getting library: \(error)")
        }

        return []
    }

    func getSongs(limit: Int = 10, offset: Int = 0) async -> [LibraryTrack] {
        do {
            let data = try await device.runAppleMusicAPI(path: "/v1/me/library/songs?limit=\(limit)&offset=\(offset)")
            guard let arrayd = data as? [[String: Any]] else { return [] }

            return arrayd
                .filter { ($0["type"] as? String) == "library-songs" }
                .map { LibraryTrack(data: $0) }
        } catch {
            debugLog("Error getting library songs: \(error)")
        }

        return []
    }

    func getArtists(limit: Int = 10, offset: Int = 0) async -> [LibraryArtist] {
        do {
            let data = try await device.runAppleMusicAPI(path: "/v1/me/library/artists?limit=\(limit)&offset=\(offset)")
            guard let arrayd = data as? [[String: Any]] else { return [] }

            return arrayd
                .filter { ($0["type"] as? String) == "library-artists" }
                .map { LibraryArtist(data: $0) }
        } catch {
            debugLog("Error getting library artists: \(error)")
        }

        return []
    }
}
