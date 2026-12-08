// Made by Lumaa

import WidgetKit
import SwiftUI

/// One song from the shared listening history.
///
/// Matches the keys the app writes for `LastPlayed`, since the widget
/// extension can't see the app's own types.
private struct RecentSong: Codable, Identifiable {
    let songID: String
    let title: String
    let artist: String
    let artworkURL: URL?
    let playedAt: Date?

    var id: String { songID }
}

struct RecentlyPlayedEntry: TimelineEntry {
    let date: Date
    fileprivate let songs: [RecentSong]
}

struct RecentlyPlayedProvider: TimelineProvider {
    func placeholder(in context: Context) -> RecentlyPlayedEntry {
        RecentlyPlayedEntry(date: .now, songs: [
            RecentSong(songID: "preview", title: "Billie Jean", artist: "Michael Jackson", artworkURL: nil, playedAt: .now)
        ])
    }

    func getSnapshot(in context: Context, completion: @escaping @Sendable (RecentlyPlayedEntry) -> Void) {
        completion(entry())
    }

    func getTimeline(in context: Context, completion: @escaping @Sendable (Timeline<RecentlyPlayedEntry>) -> Void) {
        // The app reloads this widget when the history changes; the 15 min
        // policy is only a safety net.
        completion(Timeline(entries: [entry()], policy: .after(.now.addingTimeInterval(15 * 60))))
    }

    private func entry() -> RecentlyPlayedEntry {
        let data = UserDefaults.main.data(forKey: "listeningHistory") ?? Data()
        let songs = (try? JSONDecoder().decode([RecentSong].self, from: data)) ?? []
        return RecentlyPlayedEntry(date: .now, songs: songs)
    }
}

struct RecentlyPlayedWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "com.dudebeast01.squirkleconnect.RecentlyPlayedWidget", provider: RecentlyPlayedProvider()) { entry in
            RecentlyPlayedWidgetView(entry: entry)
        }
        .configurationDisplayName("Recently Played")
        .description("The last songs Squirkle Connect saw playing")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

private struct RecentlyPlayedWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: RecentlyPlayedEntry

    private var rows: Int { family == .systemSmall ? 2 : 4 }

    var body: some View {
        Group {
            if entry.songs.isEmpty {
                Text("Nothing played yet")
                    .font(.footnote)
                    .multilineTextAlignment(.center)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(entry.songs.prefix(rows)) { song in
                        HStack(spacing: 8) {
                            AsyncImage(url: song.artworkURL) { image in
                                image.resizable().scaledToFill()
                            } placeholder: {
                                Color.secondary.opacity(0.2)
                            }
                            .frame(width: 28, height: 28)
                            .clipShape(RoundedRectangle(cornerRadius: 4))

                            VStack(alignment: .leading, spacing: 1) {
                                Text(song.title)
                                    .font(.caption.bold())
                                    .lineLimit(1)
                                Text(song.artist)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .containerBackground(.fill.tertiary, for: .widget)
    }
}