// Made by Lumaa

import SwiftUI

struct BrowserView: View {
    @Environment(\.dismiss) private var dismiss: DismissAction

    let device: Device
    /// When embedded in another navigation stack, skip the wrapper and close button
    var embedded: Bool = false

    /// Apple sends recently added items ten at a time
    private static let pageSize: Int = 10
    /// The next page is requested while this many rows are left, so it has arrived
    /// by the time the end is reached instead of the list stalling there.
    private static let prefetchDistance: Int = 6

    @State private var isLoading: Bool = true
    @State private var isLoadingMore: Bool = false
    @State private var canLoadMore: Bool = true
    @State private var offset: Int = 0
    /// Coming back from an album keeps the list and its scroll position, instead of loading it again
    @State private var hasLoaded: Bool = false

    @State private var elms: [LibraryElement] = []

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
        // The page is on screen straight away: the pins and tabs start loading with the
        // first page, and don't wait for it and then push everything down.
        library
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(uiColor: UIColor.systemBackground))
            .task {
                await self.loadFirstPage()
            }
    }

    var library: some View {
        Group {
            if embedded {
                libraryContent
            } else {
                NavigationStack {
                    libraryContent
                        .navigationTitle(Text("Recently Added"))
                        .navigationBarTitleDisplayMode(.large)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button {
                                    dismiss()
                                } label: {
                                    Image(systemName: "xmark")
                                        .foregroundStyle(UserDevice.shared.isBeta ? Color(uiColor: UIColor.label) : Color.cider)
                                }
                            }
                        }
                }
                .tint(Color.cider)
            }
        }
    }

    private var libraryContent: some View {
        ScrollView(.vertical) {
            PinnedGrid(device: device)

            tabs
            Divider()

            if self.isLoading {
                ProgressView()
                    .progressViewStyle(.circular)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40.0)
            } else {
                grid
            }

            // Space is kept for the spinner, so it appearing never moves the list
            if self.canLoadMore && !self.isLoading {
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

    @ViewBuilder
    private func destination(for elm: LibraryElement) -> some View {
        Group {
            switch elm {
                case .album(let a):
                    LibraryAlbumView(a)
                case .playlist(let p):
                    LibraryPlaylistView(p)
                case .tab(let t):
                    BrowserTabView(t)
                case .artist(let a):
                    LibraryArtistView(artist: a)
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

    @ViewBuilder
    private var tabs: some View {
        ForEach(BrowserTab.allCases) { tab in
            Divider()
            NavigationLink {
                BrowserTabView(tab)
                    .environmentObject(device)
            } label: {
                ZStack(alignment: .leading) {
                    tab.view
                        .padding(.leading)
                        .padding(.vertical, 5.0)
                        .foregroundStyle(Color.cider)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    static func access(_ sheetVisible: Binding<Bool>, background: Color = Color.clear) -> some View {
        Button {
            sheetVisible.wrappedValue.toggle()
        } label: {
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: "play.square.stack.fill")
                    .imageScale(.medium)
                    .foregroundStyle(Color.white)

                Text("View Library")
                    .font(.callout.bold())
                    .foregroundStyle(Color.white)
                    .lineLimit(1)
            }
            .padding(.horizontal)
            .padding(.vertical, 7.5)
        }
        .buttonStyle(.glass)
    }
}

extension BrowserView {
    @MainActor
    func loadFirstPage() async {
        guard !self.hasLoaded else { return }

        do {
            let page = try await self.getLibrary(offset: 0)
            guard !Task.isCancelled else { return }

            self.elms = page
            self.offset = Self.pageSize
            self.canLoadMore = !page.isEmpty
            self.hasLoaded = true
        } catch {
            // Not marked as loaded, so coming back to this page tries again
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
            let more = try await self.getLibrary(offset: self.offset)
            if more.isEmpty {
                self.canLoadMore = false
            } else {
                // A library that changes while browsing can repeat a row, and a
                // repeated ID makes a lazy grid jump and reuse the wrong views
                var known = Set(self.elms.map(\.id))
                self.elms.append(contentsOf: more.filter { known.insert($0.id).inserted })
                self.offset += Self.pageSize
            }
        } catch {
            // The list can still be paged: reaching the last rows again tries once more
            debugLog("Error loading more: \(error)")
        }
    }

    func getLibrary(offset: Int) async throws -> [LibraryElement] {
        let data = try await device.runAppleMusicAPI(path: "/v1/me/library/recently-added?offset=\(offset)")
        guard let arrayd = data as? [[String: Any]] else { return [] }

        var libraries: [LibraryElement] = []
        for l in arrayd {
            let type: String = (l["type"] as? String ?? "[UNKNOWN]")
            if type == "library-albums" {
                libraries.append(.album(.init(data: l)))
            } else if type == "library-playlists" {
                libraries.append(.playlist(.init(data: l)))
            }
        }

        return libraries
    }
}
