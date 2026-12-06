// Made by Lumaa

import SwiftUI

struct BrowserView: View {
    @Environment(\.dismiss) private var dismiss: DismissAction

    let device: Device
    /// When embedded in another navigation stack, skip the wrapper and close button
    var embedded: Bool = false

    @State private var isLoading: Bool = true
    @State private var isLoadingMore: Bool = false
    @State private var canLoadMore: Bool = true
    @State private var offset: Int = 10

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
        ZStack {
            if isLoading {
                ProgressView()
                    .progressViewStyle(.circular)
            } else {
                library
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                        // Reached the end of the loaded rows: fetch the next page
                        if elm.id == self.elms.last?.id {
                            Task { await self.loadMore() }
                        }
                    }
                }
            }

            if self.isLoadingMore {
                ProgressView()
                    .progressViewStyle(.circular)
                    .padding(.vertical, 15.0)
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

    func getLibrary(offset: Int = 0) async -> [LibraryElement] {
        do {
            let data = try await device.runAppleMusicAPI(path: "/v1/me/library/recently-added?offset=\(offset)")
            var libraries: [LibraryElement] = []

            if let arrayd = data as? [[String: Any]] {
                for l in arrayd {
                    let type: String = (l["type"] as? String ?? "[UNKNOWN]")
                    if type == "library-albums" {
                        libraries.append(.album(.init(data: l)))
                    } else if type == "library-playlists" {
                        libraries.append(.playlist(.init(data: l)))
                    }
                }
            }

            return libraries
        } catch {
            debugLog("Error getting library: \(error)")
        }

        return []
    }
}

