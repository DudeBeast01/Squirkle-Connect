import SwiftUI
import UIKit

/// Search Apple Music's catalog and play the results on the paired Cider
struct SongSearchView: View {
    @ObservedObject var device: Device

    @AppStorage("recentSearches") private var recentSearchesRaw: String = ""

    @State private var query: String = ""
    @State private var kind: SearchKind = .songs
    @State private var results: [SearchResult] = []
    @State private var isSearching: Bool = false
    @State private var storefront: String = "us"
    @State private var playFailed: Bool = false

    private var recentSearches: [String] {
        recentSearchesRaw.split(separator: "\n").map(String.init)
    }

    private var searchKey: String {
        "\(kind.rawValue)-\(query)"
    }

    var body: some View {
        List {
            Section {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)

                    TextField("Search Apple Music", text: $query)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)

                    if !query.isEmpty {
                        Button {
                            query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }

                Picker("Type", selection: $kind) {
                    ForEach(SearchKind.allCases) { kind in
                        Text(kind.title).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
            }

            if !device.isActive {
                Text("Open Cider on your computer to search.")
                    .foregroundStyle(.secondary)
            } else if isSearching {
                ProgressView()
                    .frame(maxWidth: .infinity)
            } else if results.isEmpty {
                if query.isEmpty {
                    if recentSearches.isEmpty {
                        Text("Search for music to play it in Cider.")
                            .foregroundStyle(.secondary)
                    } else {
                        Section("Recent") {
                            ForEach(recentSearches, id: \.self) { term in
                                Button {
                                    query = term
                                } label: {
                                    Label(term, systemImage: "clock.arrow.circlepath")
                                }
                                .tint(.primary)
                            }

                            Button("Clear Recent Searches", role: .destructive) {
                                recentSearchesRaw = ""
                            }
                        }
                    }
                } else {
                    Text("No \(kind.title.lowercased()) found for \"\(query)\".")
                        .foregroundStyle(.secondary)
                }
            } else {
                Section(header: Text(kind.title)) {
                    ForEach(results) { result in
                        Button {
                            select(result)
                        } label: {
                            row(result)
                        }
                        .tint(.primary)
                        .modifier(MusicMenu(device: device, type: result.kind.rawValue, id: result.catalogID, shareURL: result.shareURL))
                        .contextMenu {
                            if let shareURL = result.shareURL {
                                Button {
                                    UIPasteboard.general.string = shareURL.absoluteString
                                } label: {
                                    Label("Copy Link", systemImage: "link")
                                }
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .task(id: searchKey) {
            await search()
        }
        .task {
            await loadStorefront()
        }
        .alert("Couldn't Play", isPresented: $playFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Cider on \(device.friendlyName) didn't accept that item.")
        }
    }

    private func row(_ result: SearchResult) -> some View {
        HStack(spacing: 12) {
            ArtworkImage(url: result.artworkURL, pointSize: 44) {
                Color.secondary.opacity(0.2)
            }
            .frame(width: 44, height: 44)
            .clipShape(RoundedRectangle(cornerRadius: result.kind == .artists ? 22 : 6))

            VStack(alignment: .leading, spacing: 2) {
                Text(result.title)
                    .font(.subheadline)
                    .lineLimit(1)
                if !result.subtitle.isEmpty {
                    Text(result.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }

    private func select(_ result: SearchResult) {
        if result.kind == .artists {
            // Artists have no playable href: search their songs instead
            kind = .songs
            query = result.title
        } else {
            Task { await play(result) }
        }
    }

    @MainActor
    private func loadStorefront() async {
        if let result = try? await device.runAppleMusicAPI(path: "/v1/me/storefront?limit=1"),
           let data = result as? [[String: Any]],
           let id = data.first?["id"] as? String {
            storefront = id
        }
    }

    @MainActor
    private func search() async {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else {
            results = []
            return
        }

        // Debounce while typing
        do {
            try await Task.sleep(for: .milliseconds(350))
        } catch {
            return
        }

        guard !Task.isCancelled, device.isActive,
              let encoded = term.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else { return }

        isSearching = true
        defer { isSearching = false }

        let response = try? await device.runAppleMusicAPI(path: "/v1/catalog/\(storefront)/search?term=\(encoded)&types=\(kind.rawValue)&limit=25")
        guard !Task.isCancelled else { return }

        let responseDict = response as? [String: Any]
        let resultsDict = responseDict?["results"] as? [String: Any]
            ?? (responseDict?["data"] as? [String: Any])?["results"] as? [String: Any]
        let items = (resultsDict?[kind.rawValue] as? [String: Any])?["data"] as? [[String: Any]] ?? []

        results = items.compactMap { SearchResult(json: $0, kind: kind) }

        if !results.isEmpty {
            remember(term)
        }
    }

    private func remember(_ term: String) {
        var terms = recentSearches.filter { $0.caseInsensitiveCompare(term) != .orderedSame }
        terms.insert(term, at: 0)
        recentSearchesRaw = terms.prefix(8).joined(separator: "\n")
    }

    @MainActor
    private func play(_ result: SearchResult) async {
        guard let href = result.href else { return }

        do {
            let path = device.useV2 ? "playback/play-href" : "playback/play-item-href"
            _ = try await device.sendRequest(endpoint: path, method: "POST", body: ["href": href])
        } catch {
            debugLog("Error playing \(href): \(error)")
            playFailed = true
        }
    }
}

enum SearchKind: String, CaseIterable, Identifiable {
    case songs
    case albums
    case artists
    case playlists

    var id: String { rawValue }

    var title: String {
        switch self {
            case .songs:
                return "Songs"
            case .albums:
                return "Albums"
            case .artists:
                return "Artists"
            case .playlists:
                return "Playlists"
        }
    }
}

/// A song, album, artist or playlist returned by catalog search
struct SearchResult: Identifiable {
    let id: String
    let kind: SearchKind
    let href: String?
    let title: String
    let subtitle: String
    let artworkURL: URL?
    let catalogID: String
    let shareURL: URL?

    init?(json: [String: Any], kind: SearchKind) {
        guard let id = json["id"] as? String,
              let attributes = json["attributes"] as? [String: Any],
              let title = attributes["name"] as? String else { return nil }

        self.id = "\(kind.rawValue)-\(id)"
        self.kind = kind
        self.catalogID = id
        self.shareURL = (attributes["url"] as? String).flatMap { URL(string: $0) }
        self.href = json["href"] as? String
        self.title = title
        self.subtitle = attributes["artistName"] as? String
            ?? attributes["curatorName"] as? String
            ?? attributes["albumName"] as? String
            ?? ""

        let template = (attributes["artwork"] as? [String: Any])?["url"] as? String
        self.artworkURL = template.flatMap {
            URL(string: $0
                .replacingOccurrences(of: "{w}", with: "100")
                .replacingOccurrences(of: "{h}", with: "100")
                .replacingOccurrences(of: "{f}", with: "jpg"))
        }
    }
}
