import SwiftUI

/// Songs this app has seen playing, newest first
struct HistoryView: View {
    let device: Device
    /// Called once Cider has accepted a song
    let didPlay: () -> Void

    @State private var songs: [LastPlayed] = LastPlayed.history()
    @State private var playFailed: Bool = false

    private struct DayGroup: Identifiable {
        let day: Date?
        let songs: [LastPlayed]
        var id: Date? { day }
    }

    /// History split into Today / Yesterday / each older day, newest first
    private var grouped: [DayGroup] {
        var order: [Date?] = []
        var buckets: [Date?: [LastPlayed]] = [:]
        for song in songs {
            let day = song.playedAt.map { Calendar.current.startOfDay(for: $0) }
            if buckets[day] == nil { order.append(day) }
            buckets[day, default: []].append(song)
        }
        return order.map { DayGroup(day: $0, songs: buckets[$0] ?? []) }
    }

    private func title(for day: Date?) -> String {
        guard let day else { return "Earlier" }
        if Calendar.current.isDateInToday(day) { return "Today" }
        if Calendar.current.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(date: .abbreviated, time: .omitted)
    }

    var body: some View {
        List {
            ForEach(grouped) { group in
                Section(header: Text(title(for: group.day))) {
                    ForEach(group.songs, id: \.songID) { song in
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
