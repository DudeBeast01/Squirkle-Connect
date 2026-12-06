import SwiftUI

/// Apple Music's radio stations, played on the given Cider device
struct RadioView: View {
    @ObservedObject var device: Device
    /// Called once Cider has accepted a station
    let didPlay: () -> Void

    @State private var feed = RadioFeed.Result()
    @State private var isLoading: Bool = false
    @State private var playFailed: Bool = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                if !device.isActive {
                    Text("Open Cider on your computer to see radio stations.")
                        .foregroundStyle(.secondary)
                        .padding(.horizontal)
                } else if isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.top, 40)
                } else if feed.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Button("Nothing loaded. Try again") {
                            Task { await load() }
                        }
                        if let failure = feed.failure {
                            Text(failure)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal)
                }

                if !feed.live.isEmpty {
                    row("Live Radio", feed.live, side: 280)
                }

                ForEach(feed.shelves) { shelf in
                    row(shelf.title, shelf.items, side: 160)
                }
            }
            .padding(.vertical)
            .disabled(!device.isActive)
        }
        .refreshable {
            await load()
        }
        // Loads when the device comes online
        .task(id: device.isActive) {
            if feed.isEmpty { await load() }
        }
        .alert("Couldn't Play", isPresented: $playFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Cider on \(device.friendlyName) didn't accept that station.")
        }
    }

    private func row(_ title: String, _ stations: [HomeItem], side: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.title2.bold())
                .padding(.horizontal)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(stations) { station in
                        tile(station, side: side)
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    private func tile(_ station: HomeItem, side: CGFloat) -> some View {
        Button {
            Task { await play(station) }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                AsyncImage(url: station.artworkURL) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Color.secondary.opacity(0.2)
                }
                .frame(width: side, height: side)
                .clipShape(RoundedRectangle(cornerRadius: 10))

                Text(station.title)
                    .font(.subheadline)
                    .lineLimit(1)
                if !station.subtitle.isEmpty {
                    Text(station.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            .frame(width: side, alignment: .leading)
        }
        .buttonStyle(.plain)
        .modifier(MusicMenu(device: device, type: station.type, id: station.id, shareURL: station.shareURL))
    }

    @MainActor
    private func load() async {
        guard device.isActive else { return }

        isLoading = feed.isEmpty
        let result = await RadioFeed.load(from: device)
        guard !Task.isCancelled else { return }

        // Keep what is on screen if this load came back empty
        if !result.isEmpty || feed.isEmpty {
            feed = result
        }
        isLoading = false
    }

    @MainActor
    private func play(_ station: HomeItem) async {
        do {
            let path = device.useV2 ? "playback/play-href" : "playback/play-item-href"
            _ = try await device.sendRequest(endpoint: path, method: "POST", body: ["href": station.href])
            didPlay()
        } catch {
            debugLog("Error playing \(station.href): \(error)")
            playFailed = true
        }
    }
}
