// Made by Lumaa

import Foundation

enum LibraryArtwork {
    /// The address of an item's picture, with the size filled in.
    ///
    /// Apple leaves some items without artwork, or without part of its details, so this
    /// never assumes they are there: a missing picture gives `missing`, not a crash.
    static func url(from attributes: [String: Any]?, missing: String) -> String {
        guard let artwork = attributes?["artwork"] as? [String: Any],
              let template = artwork["url"] as? String else { return missing }

        let width: Int = artwork["width"] as? Int ?? 700
        return template.replacing(/\{(w|h)\}/, with: "\(width)")
    }
}

enum LibraryElement: Identifiable, Hashable {
    case tab(_ tab: BrowserTab)
    case album(_ album: LibraryAlbum)
    case playlist(_ playlist: LibraryPlaylist)
    case song(_ track: LibraryTrack)
    case artist(_ artist: LibraryArtist)

    var id: String {
        switch self {
            case .tab(let t):
                return "tab-\(t.id)"
            case .album(let a):
                return "album-\(a.id)"
            case .playlist(let p):
                return "playlist-\(p.id)"
            case .song(let s):
                return "song-\(s.id)"
            case .artist(let a):
                return "artist-\(a.id)"
        }
    }

    /// Name used when the library is sorted alphabetically
    var sortTitle: String {
        switch self {
            case .tab(let t):
                return t.localized
            case .album(let a):
                return a.title
            case .playlist(let p):
                return p.name
            case .song(let s):
                return s.name
            case .artist(let a):
                return a.name
        }
    }
}
