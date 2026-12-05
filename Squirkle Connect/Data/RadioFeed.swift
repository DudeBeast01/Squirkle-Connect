import Foundation

/// Apple Music radio stations, requested through the paired Cider so they use that account
enum RadioFeed {
    struct Result {
        var live: [HomeItem] = []
        var shelves: [HomeShelf] = []
        var failure: String? = nil

        var isEmpty: Bool { live.isEmpty && shelves.isEmpty }
    }

    @MainActor
    static func load(from device: Device) async -> Result {
        var result = Result()

        /// A failed request only hides its own row, and is remembered in case nothing loads
        func resources(_ path: String) async -> [[String: Any]] {
            do {
                guard let json = try await device.runAppleMusicAPI(path: path) as? [[String: Any]] else {
                    result.failure = "Unexpected reply for \(path)"
                    return []
                }
                return json
            } catch {
                result.failure = "\(path): \(error.localizedDescription)"
                return []
            }
        }

        func items(_ json: [[String: Any]]) -> [HomeItem] {
            var seen: Set<String> = []
            return json.compactMap { HomeItem(json: $0) }.filter { seen.insert($0.id).inserted }
        }

        let storefront = await resources("/v1/me/storefront?limit=1").first?["id"] as? String ?? "us"
        let catalog = "/v1/catalog/\(storefront)"

        async let live = resources("\(catalog)/stations?filter[featured]=apple-music-live-radio")
        async let personal = resources("\(catalog)/stations?filter[identity]=personal")
        async let recent = resources("/v1/me/recent/radio-stations?limit=10")
        async let genres = resources("\(catalog)/station-genres")

        result.live = items(await live)

        func add(_ title: String, _ stations: [HomeItem]) {
            if !stations.isEmpty {
                result.shelves.append(HomeShelf(title: title, items: stations))
            }
        }

        add("Your Station", items(await personal))
        add("Recently Played", items(await recent))

        // One row per station genre, loaded together and kept in Apple's order
        let genreList: [(id: String, name: String)] = await genres.compactMap { genre in
            guard let id = genre["id"] as? String,
                  let name = (genre["attributes"] as? [String: Any])?["name"] as? String else { return nil }
            return (id, name)
        }
        let tasks = genreList.map { genre in
            Task { @MainActor in
                items(await resources("\(catalog)/station-genres/\(genre.id)/stations"))
            }
        }
        for (genre, task) in zip(genreList, tasks) {
            add(genre.name, await task.value)
        }

        return result
    }
}
