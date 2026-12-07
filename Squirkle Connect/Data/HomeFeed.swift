import Foundation

/// A playable tile on Home: a station, playlist, album or song
struct HomeItem: Identifiable, Equatable {
    let id: String
    let href: String
    let title: String
    let subtitle: String
    let artworkURL: URL?
    let type: String
    let shareURL: URL?

    init?(json: [String: Any]) {
        guard let id = json["id"] as? String,
              let href = json["href"] as? String,
              let attributes = json["attributes"] as? [String: Any],
              let title = attributes["name"] as? String else { return nil }

        self.id = id
        self.href = href
        self.type = json["type"] as? String ?? ""
        self.shareURL = (attributes["url"] as? String).flatMap { URL(string: $0) }
        self.title = title
        self.subtitle = attributes["artistName"] as? String
            ?? attributes["curatorName"] as? String
            ?? (attributes["editorialNotes"] as? [String: Any])?["short"] as? String
            ?? ""

        let template = (attributes["artwork"] as? [String: Any])?["url"] as? String
        self.artworkURL = template.flatMap {
            URL(string: $0
                .replacingOccurrences(of: "{w}", with: "300")
                .replacingOccurrences(of: "{h}", with: "300")
                .replacingOccurrences(of: "{f}", with: "jpg"))
        }
    }
}

struct HomeShelf: Identifiable {
    let id = UUID()
    let title: String
    let items: [HomeItem]
    /// Shown as a compact two column grid instead of a sideways row
    var isGrid: Bool = false
}

/// Apple Music home content, requested through the paired Cider so it uses that account
enum HomeFeed {
    @MainActor
    static func load(from device: Device) async -> (shelves: [HomeShelf], failure: String?) {
        var failure: String? = nil

        /// A failed request only hides its own row, and is remembered in case nothing loads
        func resources(_ path: String) async -> [[String: Any]] {
            do {
                guard let json = try await device.runAppleMusicAPI(path: path) as? [[String: Any]] else {
                    failure = "Unexpected reply for \(path)"
                    return []
                }
                return json
            } catch {
                failure = "\(path): \(error.localizedDescription)"
                return []
            }
        }

        let storefront = await resources("/v1/me/storefront?limit=1").first?["id"] as? String ?? "us"

        var shelves: [HomeShelf] = []
        var shelfTitles: Set<String> = []

        /// Adds a row once, without duplicate tiles and capped to a readable length
        func add(_ title: String, _ json: [[String: Any]]) {
            guard !shelfTitles.contains(title) else { return }

            var itemIDs: Set<String> = []
            let items = json.compactMap { HomeItem(json: $0) }
                .filter { itemIDs.insert($0.id).inserted }
                .prefix(10)

            if !items.isEmpty {
                shelfTitles.insert(title)
                shelves.append(HomeShelf(title: title, items: Array(items)))
            }
        }

        // Ask for every row at once, then add them in a fixed order
        async let songs = resources("/v1/me/recent/played/tracks?limit=30")
        async let recent = resources("/v1/me/recent/played?limit=10")
        async let station = resources("/v1/catalog/\(storefront)/stations?filter[identity]=personal&limit=10")
        async let radio = resources("/v1/catalog/\(storefront)/stations?filter[featured]=apple-music-live-radio&limit=10")
        async let rotation = resources("/v1/me/history/heavy-rotation?limit=10")
        async let recommendations = resources("/v1/me/recommendations?limit=10")

        // The last six different songs, for the grid at the top
        var songIDs: Set<String> = []
        let recentSongs = await songs
            .compactMap { HomeItem(json: $0) }
            .filter { songIDs.insert($0.id).inserted }
            .prefix(6)
        if !recentSongs.isEmpty {
            shelves.append(HomeShelf(title: "Recently Played Songs", items: Array(recentSongs), isGrid: true))
        }

        add("Recently Played", await recent)
        add("Your Station", await station)
        add("Radio", await radio)
        add("Heavy Rotation", await rotation)

        // "Made for you" style rows, each with Apple's own heading
        for recommendation in await recommendations {
            let attributes = recommendation["attributes"] as? [String: Any]
            let title = (attributes?["title"] as? [String: Any])?["stringForDisplay"] as? String
            let contents = (recommendation["relationships"] as? [String: Any])?["contents"] as? [String: Any]

            add(title ?? "For You", contents?["data"] as? [[String: Any]] ?? [])
        }

        return (shelves, failure)
    }
}
