import SwiftUI

/// Rows of Apple Music content which play on the given Cider device
struct HomeFeedView: View {
    @ObservedObject var device: Device
    /// Bump this to reload the rows, e.g. from pull to refresh
    var reloadToken: Int = 0
    /// Called once Cider has accepted the item
    let didPlay: () -> Void

    @State private var shelves: [HomeShelf] = []
    @State private var isLoading: Bool = false
    @State private var playFailed: Bool = false
    @State private var failure: String? = nil

    /// Reloads when the device comes online or the token changes
    private var loadKey: String {
        "\(device.isActive)-\(reloadToken)"
    }

    var body: some View {
        Group {
            // Only show the status row when there is something to say. An empty
            // status used to leave a blank white row above the first shelf.
            if !device.isActive || shelves.isEmpty {
                Section {
                    // The container stays put while its content changes. With the task on
                    // `status` itself, showing the spinner could cancel the load.
                    VStack {
                        status
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .alert("Couldn't Play", isPresented: $playFailed) {
                        Button("OK", role: .cancel) {}
                    } message: {
                        Text("Cider on \(device.friendlyName) didn't accept that item.")
                    }
                }
            }

            ForEach(shelves) { shelf in
                Section {
                    Group {
                        if shelf.isGrid {
                            songGrid(shelf.items)
                        } else {
                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(alignment: .top, spacing: 12) {
                                    ForEach(shelf.items) { item in
                                        tile(item)
                                    }
                                }
                                .padding(.horizontal)
                            }
                        }
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                } header: {
                    Text(shelf.title)
                }
                .disabled(!device.isActive)
            }
        }
        .task(id: loadKey) {
            await load()
        }
    }

    @ViewBuilder
    private var status: some View {
        if !device.isActive {
            Text("Open Cider on your computer to see your music.")
                .foregroundStyle(.secondary)
        } else if isLoading {
            ProgressView()
                .frame(maxWidth: .infinity)
        } else if shelves.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Button("Nothing loaded. Try again") {
                    Task { await load() }
                }
                if let failure {
                    Text(failure)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func songGrid(_ songs: [HomeItem]) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible())], spacing: 8) {
            ForEach(songs) { song in
                Button {
                    Task { await play(song) }
                } label: {
                    HStack(spacing: 8) {
                        AsyncImage(url: song.artworkURL) { image in
                            image.resizable().scaledToFill()
                        } placeholder: {
                            Color.secondary.opacity(0.2)
                        }
                        .frame(width: 48, height: 48)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(song.title)
                                .font(.footnote.weight(.semibold))
                            Text(song.subtitle)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .lineLimit(1)

                        Spacer(minLength: 0)
                    }
                    .padding(.trailing, 6)
                    .background(Color(uiColor: .secondarySystemGroupedBackground))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .modifier(MusicMenu(device: device, type: song.type, id: song.id, shareURL: song.shareURL))
            }
        }
    }

    private func tile(_ item: HomeItem) -> some View {
        Button {
            Task { await play(item) }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                AsyncImage(url: item.artworkURL) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Color.secondary.opacity(0.2)
                }
                .frame(width: 140, height: 140)
                .clipShape(RoundedRectangle(cornerRadius: 10))

                Text(item.title)
                    .font(.subheadline)
                    .lineLimit(1)
                Text(item.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(width: 140, alignment: .leading)
        }
        .buttonStyle(.plain)
        .modifier(MusicMenu(device: device, type: item.type, id: item.id, shareURL: item.shareURL))
    }

    @MainActor
    private func load() async {
        guard device.isActive else { return }

        isLoading = shelves.isEmpty
        let result = await HomeFeed.load(from: device)
        // A cancelled load leaves everything to the one that replaced it
        guard !Task.isCancelled else { return }

        // Keep what is on screen if this load came back empty
        if !result.shelves.isEmpty {
            shelves = result.shelves
        }
        failure = result.failure
        isLoading = false
    }

    @MainActor
    private func play(_ item: HomeItem) async {
        do {
            let path = device.useV2 ? "playback/play-href" : "playback/play-item-href"
            _ = try await device.sendRequest(endpoint: path, method: "POST", body: ["href": item.href])
            didPlay()
        } catch {
            debugLog("Error playing \(item.href): \(error)")
            playFailed = true
        }
    }
}
