import SwiftUI
import UIKit

/// Songs this app has seen playing, newest first
struct HistoryView: View {
    let device: Device
    /// Called once Cider has accepted a song
    let didPlay: () -> Void

    @State private var songs: [LastPlayed] = LastPlayed.history()
    @State private var playFailed: Bool = false

    var body: some View {
        List {
            ForEach(songs, id: \.songID) { song in
                Button {
                    Task {
                        if await song.play(on: device) {
                            didPlay()
                        } else {
                            playFailed = true
                        }
                    }
                } label: {
                    HStack(spacing: 12) {
                        ArtworkImage(url: song.artworkURL, pointSize: 44) {
                            Color.secondary.opacity(0.2)
                        }
                        .frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: 6))

                        VStack(alignment: .leading, spacing: 2) {
                            Text(song.title).font(.subheadline)
                            Text(song.artist).font(.caption).foregroundStyle(.secondary)
                        }
                        .lineLimit(1)
                    }
                }
                .tint(.primary)
                .contextMenu {
                    Button {
                        UIPasteboard.general.string = "\(song.title) - \(song.artist)"
                    } label: {
                        Label("Copy Song Details", systemImage: "doc.on.doc")
                    }
                }
            }
        }
        .overlay {
            if songs.isEmpty {
                ContentUnavailableView("No History Yet", systemImage: "clock", description: Text("Songs appear here as you listen with the app open."))
            }
        }
        .navigationTitle("Listening History")
        .toolbar {
            if !songs.isEmpty {
                Button("Clear", role: .destructive) {
                    LastPlayed.clearHistory()
                    songs = []
                }
            }
        }
        .alert("Couldn't Play", isPresented: $playFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Cider on \(device.friendlyName) didn't accept that song.")
        }
    }
}
