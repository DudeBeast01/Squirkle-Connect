// Made by Lumaa

import Foundation

struct LibraryTrack: Identifiable, Hashable {
    let id: String

    let name: String
    let artist: String
    let album: LibraryAlbum?
    let artwork: String

    let discNumber: Int
    let trackNumber: Int

    let catalogId: String

    var href: String {
        "/v1/me/library/songs/\(self.id)"
    }

    init(
        id: String,
        name: String,
        artist: String,
        artwork: String,
        album: LibraryAlbum? = nil,
        discNumber: Int = 1,
        trackNumber: Int,
        catalogId: String
    ) {
        self.id = id
        self.name = name
        self.artist = artist
        self.artwork = artwork
        self.album = album
        self.discNumber = discNumber
        self.trackNumber = trackNumber
        self.catalogId = catalogId
    }

    init(data: [String: Any], from album: LibraryAlbum? = nil) {
        let attributes: [String: Any] = data["attributes"] as? [String: Any] ?? [:]
        let playParams: [String: Any]? = attributes["playParams"] as? [String: Any]

        self.album = album

        self.id = data["id"] as? String ?? UUID().uuidString
        self.name = attributes["name"] as? String ?? "Unknown Song"
        self.artist = attributes["artistName"] as? String ?? "Unknown Artist"

        // Uploaded and local files often come without disc or track numbers
        self.discNumber = attributes["discNumber"] as? Int ?? 1
        self.trackNumber = attributes["trackNumber"] as? Int ?? 0

        if let playParams {
            self.catalogId = (playParams["catalogId"] as? String) ?? "[LOCAL]"
        } else {
            self.catalogId = "[UNKNOWN]"
        }

        self.artwork = LibraryArtwork.url(from: attributes, missing: "[NONE]")
    }
}
