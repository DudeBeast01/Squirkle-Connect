// Made by Lumaa

import AVKit
import SwiftUI

struct LibraryAlbumView: View {
    @EnvironmentObject private var device: Device

    @State var album: LibraryAlbum

    @State private var isLoading: Bool = true
    /// Coming back to this screen keeps what is already loaded, instead of loading it again
    @State private var hasLoaded: Bool = false

    @State private var multiDisc: Bool = false
    @State private var releaseDate: Date? = nil

    @State private var player: AVPlayer? = nil
    @State private var videoURL: URL? = nil
    @State private var loopObserver: NSObjectProtocol? = nil

    @State private var sharingTrack: LibraryTrack? = nil
    @State private var sharingImage: UIImage? = nil

    init(_ album: LibraryAlbum) {
        self.album = album
    }

    var body: some View {
        ScrollView(.vertical) {
            header

            if isLoading || self.album.tracks == nil {
                ProgressView()
                    .progressViewStyle(.circular)
                    .padding(.top, 100)
            } else {
                LazyVStack {
                    releaseEvent
                        .padding(.vertical, 12.0)

                    ForEach(self.album.tracks!) { track in
                        Divider()

                        if track.trackNumber == 1 && self.multiDisc {
                            HStack {
                                Image(.compactDisc)
                                    .resizable()
                                    .frame(width: 20, height: 20)
                                    .padding(.trailing)

                                Text("Disc \(track.discNumber)")
                                    .font(.title2.bold())
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal)

                            Divider()
                        }

                        HStack {
                            Button {
                                Task {
                                    await self.playHref(href: track.href)
//                                    await self.clearQueue()
//                                    self.playNext(from: track)
//
//                                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
//                                        Task {
//                                            await self.skipTrack()
//                                        }
//                                    }
                                }
                            } label: {
                                LibraryTrackRow(track, number: track.trackNumber, showCover: false)
                                    .padding(.vertical, UserDevice.shared.isBeta ? 15.0 : 5.0)
                            }
                            .disabled(track.catalogId == "[UNKNOWN]")
                            .tint(Color(uiColor: UIColor.label))
                            .buttonStyle(PlainButtonStyle())
                            .contentShape(Rectangle())

                            Spacer()

                            Menu {
                                Button {
                                    self.sharingTrack = track
                                } label: {
                                    Label("Share", systemImage: "square.and.arrow.up")
                                }

                                Divider()

                                Button {
                                    self.playNext(from: track)
                                } label: {
                                    Label("Play Next", image: "PlayNext")
                                }

                                Button {
                                    self.playLater(from: track)
                                } label: {
                                    Label("Play Later", image: "PlayLater")
                                }
                            } label: {
                                Image(systemName: "ellipsis")
                                    .padding(7.0)
                            }
                            .disabled(track.catalogId == "[UNKNOWN]")
                            .tint(Color(uiColor: UIColor.label))
                            .buttonStyle(PlainButtonStyle())
                        }
                        .padding(.horizontal)
                    }
                    Divider()
                }
                .padding(.top, videoURL != nil ? 0 : 15.0)
            }
        }
        .padding(.top, videoURL != nil ? -120 : 0)
        .navigationTitle(Text(album.title))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard !self.hasLoaded else { return }

            // The cover video and the tracks don't depend on each other, so ask for both
            // at once. The page waits for both, so the header doesn't change under the list.
            async let cover = self.album.getAnimatedCover(using: device, size: .tall)
            let tracks = await self.getTracks(from: self.album)
            let amData: (URL?, Track.AudioType) = await cover
            guard !Task.isCancelled else { return }

            self.videoURL = amData.0
            self.album.audioType = amData.1
            self.album.tracks = tracks
            self.setupPlayer()

            if let last = tracks.last?.discNumber {
                self.multiDisc = last > 1
            }

            // An empty result is most likely a failed request, so leave it to try again
            self.hasLoaded = !tracks.isEmpty
            self.isLoading = false

            // Only unreleased albums need this, and it shouldn't hold up the track list
            if tracks.contains(where: { $0.catalogId == "[UNKNOWN]" }),
               let available = tracks.first(where: { $0.catalogId != "[UNKNOWN]" }) {
                await self.getAlbum(using: available)
            }
        }
        .onAppear {
            // Coming back to the screen: pick the cover video up again
            if let player {
                self.loop(player)
                player.play()
            }
        }
        .onDisappear {
            // The video would otherwise keep decoding behind whatever is open next
            player?.pause()
            self.stopLooping()
        }
        .sheet(item: $sharingTrack) { t in
            ActivityViewController(item: .track(track: .init(from: t)))
                .presentationDetents([.medium, .large])
        }
    }

    var header: some View {
        LazyVStack {
            if let player {
                UninteractableVideoPlayer(player: player)
                    .aspectRatio(LibraryAlbum.AnimatedCover.tall.ratio, contentMode: .fit)
                    .frame(maxWidth: .infinity)
                    .overlay(alignment: .bottom) {
                        VStack {
                            Text(self.album.title)
                                .font(.body.bold())
                                .lineLimit(2)
                                .multilineTextAlignment(.center)

                            Text(self.album.artist)
                                .font(.body)
                                .lineLimit(1)
                                .foregroundStyle(Color.secondary)

                            if self.album.audioType != .unknown {
                                self.album.audioType.view
                            }
                        }
                        .padding(10.0)
                        .frame(width: 250, alignment: .center)
                        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 15.0))
                        .padding(.vertical, 25.0)
                    }
            } else {
                ArtworkImage(url: URL(string: album.artwork), pointSize: 220)
                .frame(width: 220, height: 220)
                .clipShape(RoundedRectangle(cornerRadius: 7))
                .contextMenu {
                    Button {
                        Task {
                            guard let url = URL(string: album.artwork),
                                  let (data, _) = try? await URLSession.shared.data(from: url),
                                  let image = UIImage(data: data) else {
                                return
                            }

                            UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil)
                        }
                    } label: {
                        Label("Save artwork", systemImage: "photo.badge.plus")
                    }

                    Button {
                        Task {
                            guard let url = URL(string: album.artwork),
                                  let (data, _) = try? await URLSession.shared.data(from: url),
                                  let image = UIImage(data: data) else {
                                return
                            }
                            self.sharingImage = image
                        }
                    } label: {
                        Label("Share image", systemImage: "square.and.arrow.up")
                    }
                }
                .sheet(item: Binding<UIImage?>(
                    get: { sharingImage },
                    set: { newValue in sharingImage = newValue }
                )) { image in
                    ActivityViewController(item: .image(images: [image]))
                        .presentationDetents([.medium, .large])
                }

                Text(self.album.title)
                    .font(.body.bold())
                    .lineLimit(2)
                    .multilineTextAlignment(.center)

                Text(self.album.artist)
                    .font(.body)
                    .lineLimit(1)
                    .foregroundStyle(Color.secondary)

                if self.album.audioType != .unknown {
                    self.album.audioType.view
                }
            }
        }
        .padding(.horizontal, self.videoURL == nil ? 5.0 : 0.0)
    }

    @ViewBuilder
    var releaseEvent: some View {
        if let releaseDate {
            VStack {
                Text("Releases in...")
                    .foregroundStyle(Color.white)
                    .font(.callout)
                    .lineLimit(1)

                Text(releaseDate, style: .relative)
                    .foregroundStyle(Color.white)
                    .font(.title2.bold())
            }
            .padding()
            .background(Color.cider)
            .clipShape(RoundedRectangle(cornerRadius: 10.0))
        }
    }

    private func setupPlayer() {
        guard player == nil, let videoURL else { return }

        let newPlayer = AVPlayer(url: videoURL)
        self.player = newPlayer

        self.loop(newPlayer)
        newPlayer.play()
    }

    /// Restarts the cover video when it ends. The player is only held weakly, so leaving
    /// the album lets it go, instead of it playing on in the background for good.
    private func loop(_ player: AVPlayer) {
        self.stopLooping()

        self.loopObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification,
            object: player.currentItem,
            queue: .main
        ) { [weak player] _ in
            player?.seek(to: .zero)
            player?.play()
        }
    }

    private func stopLooping() {
        if let loopObserver {
            NotificationCenter.default.removeObserver(loopObserver)
            self.loopObserver = nil
        }
    }
}

extension UIImage: @retroactive Identifiable {
    /// Stays the same for as long as the image exists. A new value on every read made a
    /// sheet shown for an image think it had a different image each time the view redrew.
    public var id: ObjectIdentifier {
        ObjectIdentifier(self)
    }
}

extension LibraryAlbumView {
    func playHref(href: String) async {
        do {
			let path: String = device.useV2 ? "playback/play-href" : "playback/play-item-href"
			_ = try await device.sendRequest(endpoint: path, method: "POST", body: ["href": href])
        } catch {
            debugLog("Error playing track: \(error)")
        }
    }

    func clearQueue() async {
        do {
			let path: String = device.useV2 ? "queue" : "playback/queue/clear-queue"
			let method: String = device.useV2 ? "DELETE" : "POST"

			_ = try await device.sendRequest(endpoint: path, method: method)
        } catch {
            debugLog("Error clearing queue: \(error)")
        }
    }

    func skipTrack() async {
        do {
            _ = try await device.sendRequest(endpoint: "playback/next", method: "POST")
        } catch {
            debugLog("Error playing next track: \(error)")
        }
    }

    func playLater(from playingTrack: LibraryTrack)  {
        Task {
            do {
				let path: String = device.useV2 ? "queue/add-later" : "playback/play-later"
				let _ = try await device.sendRequest(endpoint: path, method: "POST", body: ["id": playingTrack.id, "type": "song"])
            } catch {
                debugLog("Error playing next: \(error)")
            }
        }
    }

    func playNext(from playingTrack: LibraryTrack)  {
        Task {
            do {
				let path: String = device.useV2 ? "queue/add-next" : "playback/play-next"
                let _ = try await device.sendRequest(endpoint: path, method: "POST", body: ["id": playingTrack.id, "type": "song"])
            } catch {
                debugLog("Error playing next: \(error)")
            }
        }
    }

    func getTracks(from album: LibraryAlbum) async -> [LibraryTrack] {
        do {
            let data = try await device.runAppleMusicAPI(path: "/v1/me/library/albums/\(album.id)/tracks")
            var libraries: [LibraryTrack] = []

            if let arrayd = data as? [[String: Any]] {
                for l in arrayd {
                    libraries.append(.init(data: l, from: album))
                }
            }

            return libraries
        } catch {
            debugLog("Error getting library: \(error)")
        }

        return []
    }

    func getAlbum(using track: LibraryTrack) async {
        do {
            guard let data: [[String: Any]] = try await device.runAppleMusicAPI(path: "/v1/catalog/us/songs/\(track.catalogId)/albums") as? [[String: Any]], data.count > 0 else { return }

            if let attributes: [String: Any] = data[0]["attributes"] as? [String: Any], attributes["isPrerelease"] as? Int == 1 {
                let dateFormat: DateFormatter = .init()
                dateFormat.dateFormat = "YYYY-MM-dd"

                if let dateString = attributes["releaseDate"] as? String {
                    self.releaseDate = dateFormat.date(from: dateString)
                }
            }
        } catch {
            debugLog("Error getting album details: \(error)")
        }
    }
}
