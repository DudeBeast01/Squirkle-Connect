// Made by Lumaa

import SwiftUI

/// The albums an artist has in your library
struct LibraryArtistView: View {
    @EnvironmentObject private var device: Device

    let artist: LibraryArtist

    @State private var albums: [LibraryAlbum] = []
    @State private var isLoading: Bool = true
    /// Coming back from an album keeps the albums already loaded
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

    var body: some View {
        Group {
            if isLoading {
                ProgressView()
                    .progressViewStyle(.circular)
            } else if albums.isEmpty {
                ContentUnavailableView {
                    Label("No Albums", systemImage: "square.stack")
                } description: {
                    Text("This artist has no albums in your library.")
                }
            } else {
                ScrollView(.vertical) {
                    LazyVGrid(columns: columns, alignment: .center) {
                        ForEach(albums) { album in
                            NavigationLink {
                                LibraryAlbumView(album)
                                    .environmentObject(device)
                            } label: {
                                LibraryRow(from: album)
                            }
                            .buttonStyle(PlainButtonStyle())
                        }
                    }
                    .padding()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: UIColor.systemBackground))
        .navigationTitle(artist.name)
        .task {
            guard !hasLoaded else { return }

            let found = await loadAlbums()
            guard !Task.isCancelled else { return }

            albums = found
            // An empty result is most likely a failed request, so leave it to try again
            hasLoaded = !found.isEmpty
            isLoading = false
        }
    }

    private func loadAlbums() async -> [LibraryAlbum] {
        do {
            let data = try await device.runAppleMusicAPI(path: "/v1/me/library/artists/\(artist.id)/albums?limit=50")
            guard let arrayd = data as? [[String: Any]] else { return [] }

            return arrayd.compactMap { l in
                (l["type"] as? String) == "library-albums" ? LibraryAlbum(data: l) : nil
            }
        } catch {
            debugLog("Error getting artist albums: \(error)")
        }

        return []
    }
}
