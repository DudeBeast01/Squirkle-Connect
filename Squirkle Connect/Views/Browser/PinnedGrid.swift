import SwiftUI

/// Each device's pins from the last time they loaded.
///
/// The pins sit at the top of a scrolling page. Showing them from the first frame when
/// coming back, instead of after a request, keeps the page below from being pushed down.
private final class PinnedCache {
    static let shared = PinnedCache()

    /// Pins change rarely, so a copy this recent is used without asking again
    private static let freshFor: TimeInterval = 60

    private struct Entry {
        let pins: [HomeItem]
        let date: Date
    }

    private var entries: [UUID: Entry] = [:]
    private let lock = NSLock()

    func pins(for deviceID: UUID) -> [HomeItem] {
        lock.lock()
        defer { lock.unlock() }
        return entries[deviceID]?.pins ?? []
    }

    func isFresh(for deviceID: UUID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = entries[deviceID] else { return false }
        return Date().timeIntervalSince(entry.date) < Self.freshFor
    }

    func store(_ pins: [HomeItem], for deviceID: UUID) {
        lock.lock()
        defer { lock.unlock() }
        entries[deviceID] = Entry(pins: pins, date: Date())
    }
}

/// The account's Apple Music pins, shown at the top of the Library.
///
/// Pins come from a private Apple Music request, sent through Cider like other requests.
struct PinnedGrid: View {
    @ObservedObject var device: Device

    @State private var pins: [HomeItem]
    @State private var failure: String? = nil
    @State private var playFailed: Bool = false

    private let columns = Array(
        repeating: GridItem(.flexible(), spacing: 12, alignment: .top),
        count: UserDevice.shared.isPad ? 6 : 3
    )

    init(device: Device) {
        _device = ObservedObject(wrappedValue: device)
        _pins = State(initialValue: PinnedCache.shared.pins(for: device.id))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !pins.isEmpty {
                LazyVGrid(columns: columns, spacing: 14) {
                    ForEach(pins) { pin in
                        tile(pin)
                            .modifier(MusicMenu(device: device, type: pin.type, id: pin.id, shareURL: pin.shareURL))
                    }
                }
            } else if let failure {
                Text("Couldn't load pins: \(failure)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, pins.isEmpty ? 0 : 8)
        // Runs again on return, which asks again once the saved pins are over a minute old
        .task(id: device.isActive) {
            await load()
        }
        .alert("Couldn't Play", isPresented: $playFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Cider on \(device.friendlyName) didn't accept that item.")
        }
    }

    @ViewBuilder
    private func tile(_ pin: HomeItem) -> some View {
        let artwork = pin.artworkURL?.absoluteString ?? ""

        switch pin.type {
            case "library-albums":
                NavigationLink {
                    LibraryAlbumView(LibraryAlbum(id: pin.id, title: pin.title, artist: pin.subtitle, artwork: artwork))
                        .environmentObject(device)
                } label: {
                    label(pin)
                }
                .buttonStyle(.plain)
            case "library-playlists":
                NavigationLink {
                    LibraryPlaylistView(LibraryPlaylist(id: pin.id, name: pin.title, artwork: artwork))
                        .environmentObject(device)
                } label: {
                    label(pin)
                }
                .buttonStyle(.plain)
            case "library-artists":
                NavigationLink {
                    LibraryArtistView(artist: LibraryArtist(data: ["id": pin.id, "attributes": ["name": pin.title, "artwork": ["url": artwork]]]))
                        .environmentObject(device)
                } label: {
                    label(pin)
                }
                .buttonStyle(.plain)
            default:
                Button {
                    Task { await play(pin) }
                } label: {
                    label(pin)
                }
                .buttonStyle(.plain)
        }
    }

    private func label(_ pin: HomeItem) -> some View {
        let isArtist = pin.type.hasSuffix("artists")

        return VStack(spacing: 4) {
            Color.secondary.opacity(0.2)
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    ArtworkImage(url: pin.artworkURL, pointSize: 130) {
                        Image(systemName: isArtist ? "person.fill" : "music.note")
                            .foregroundStyle(.secondary)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: isArtist ? 1000 : 8))

            Text(pin.title)
                .font(.caption)
                .lineLimit(1)
        }
    }

    @MainActor
    private func load() async {
        guard device.isActive else { return }
        guard !PinnedCache.shared.isFresh(for: device.id) else { return }

        do {
            let path = "/v1/me/library/pins?art[url]=f&include[library-artists]=catalog&fields[artists]=artwork,name&limit=25"
            let reply = try await device.runAppleMusicAPI(path: path, returnContent: false)

            // Cider wraps Apple's reply in a few different ways, so look for the list
            // wherever it is. The wrapper is {"data": ...}; when that payload is an
            // array it is the list of pins itself, otherwise it may hold "data"
            // (the entries), "resources" (details by type and ID) and "errors".
            let top = reply as? [String: Any]
            var body: [String: Any] = top ?? [:]
            var references: [[String: Any]]? = nil

            if let list = reply as? [[String: Any]] {
                // The v2 client already unwrapped Cider's wrapper, so the reply
                // is the list of entries itself.
                references = list
            } else if let list = top?["data"] as? [[String: Any]] {
                references = list
            } else if let payload = top?["data"] as? [String: Any] {
                body = payload
                references = payload["data"] as? [[String: Any]]
            }

            guard let references else {
                // Surface Apple's own explanation when there is one
                let errorLists = [top?["errors"], body["errors"]].compactMap { $0 as? [[String: Any]] }
                let detail = errorLists.first?.first?["detail"] as? String
                let keys = body.keys.isEmpty ? "none" : body.keys.sorted().joined(separator: ", ")
                failure = detail ?? "unexpected reply (\(keys))"
                return
            }

            // Details are either in each entry or listed separately by type and ID
            let resources = body["resources"] as? [String: Any]
            let found = references.compactMap { reference -> HomeItem? in
                var item = reference
                if item["attributes"] == nil,
                   let type = reference["type"] as? String,
                   let id = reference["id"] as? String,
                   let full = (resources?[type] as? [String: Any])?[id] as? [String: Any] {
                    item = full
                }
                // Library artists keep their picture on the catalog artist
                if var attributes = item["attributes"] as? [String: Any], attributes["artwork"] == nil,
                   let catalog = (item["relationships"] as? [String: Any])?["catalog"] as? [String: Any],
                   let first = (catalog["data"] as? [[String: Any]])?.first {
                    attributes["artwork"] = (first["attributes"] as? [String: Any])?["artwork"]
                    item["attributes"] = attributes
                }
                return HomeItem(json: item)
            }

            // Setting the same pins again would redraw the whole grid for nothing
            if found != pins {
                pins = found
            }
            if !(found.isEmpty && !references.isEmpty) {
                PinnedCache.shared.store(found, for: device.id)
            }
            failure = found.isEmpty && !references.isEmpty ? "unreadable entries" : nil
        } catch {
            if !Task.isCancelled {
                failure = error.localizedDescription
            }
        }
    }

    @MainActor
    private func play(_ pin: HomeItem) async {
        do {
            let path = device.useV2 ? "playback/play-href" : "playback/play-item-href"
            _ = try await device.sendRequest(endpoint: path, method: "POST", body: ["href": pin.href])
        } catch {
            playFailed = true
        }
    }
}
