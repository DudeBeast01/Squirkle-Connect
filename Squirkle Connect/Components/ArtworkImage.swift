// Cached, down-sampled artwork for lists and grids

import SwiftUI
import UIKit
import ImageIO

// MARK: - Cache

/// Decoded artwork kept in memory, so a row that scrolls back into view shows its
/// picture straight away instead of flashing a placeholder and decoding it again.
final class ArtworkCache {
    static let shared = ArtworkCache()

    private let cache = NSCache<NSString, UIImage>()

    private init() {
        cache.countLimit = 500
        // The cost of a picture is its decoded size in bytes, so a few big covers
        // can't use up the memory. The system also empties this under memory pressure.
        cache.totalCostLimit = 120_000_000
    }

    func image(for key: String) -> UIImage? {
        cache.object(forKey: key as NSString)
    }

    func store(_ image: UIImage, for key: String) {
        let pixels = Int(image.size.width * image.scale * image.size.height * image.scale)
        cache.setObject(image, forKey: key as NSString, cost: pixels * 4)
    }
}

// MARK: - Request

/// What a view wants to show: a picture's address, and the size it is drawn at
struct ArtworkRequest: Equatable {
    let url: URL?
    let maxPixel: Int

    var cacheKey: String? {
        url.map { "\($0.absoluteString)#\(maxPixel)" }
    }
}

extension URL {
    /// Apple Music artwork ends in `/<width>x<height><crop>.<format>`, and its server
    /// hands out any smaller size. Asking for the size a view needs, instead of the
    /// full-size original, keeps downloads small and decoding quick.
    func resizedArtwork(maxPixel: Int) -> URL {
        let string = absoluteString
        guard let slash = string.lastIndex(of: "/") else { return self }

        let file = string[string.index(after: slash)...]            // "1200x1200bb.jpg"
        guard let x = file.firstIndex(of: "x"),
              let width = Int(file[..<x]) else { return self }

        let afterX = file[file.index(after: x)...]                  // "1200bb.jpg"
        let digits = afterX.prefix(while: { $0.isNumber })
        // Only shrink square pictures that are bigger than needed
        guard Int(digits) == width, width > maxPixel else { return self }

        let rest = afterX.dropFirst(digits.count)                   // "bb.jpg"
        return URL(string: "\(string[...slash])\(maxPixel)x\(maxPixel)\(rest)") ?? self
    }
}

// MARK: - Loader

enum ArtworkLoader {
    /// Fetches a picture and shrinks it to `maxPixel`, using the memory cache first
    /// and the saved copy on disk after that.
    static func image(for url: URL, maxPixel: Int) async -> UIImage? {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }

        let key = ArtworkRequest(url: url, maxPixel: maxPixel).cacheKey ?? url.absoluteString
        if let cached = ArtworkCache.shared.image(for: key) { return cached }

        do {
            let (data, response) = try await Network.artworkSession.data(from: url)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) { return nil }

            // Shrinking is slow enough to stutter a scroll, so it never runs on the main thread
            let image = await Task.detached(priority: .userInitiated) {
                ArtworkLoader.downsample(data, maxPixel: maxPixel)
            }.value

            guard let image else { return nil }
            ArtworkCache.shared.store(image, for: key)
            return image
        } catch {
            // Cancelled because the row scrolled away, or the picture is not there
            return nil
        }
    }

    /// Decodes straight to the wanted size, without ever building the full-size bitmap
    static func downsample(_ data: Data, maxPixel: Int) -> UIImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else { return nil }

        // Never scale a small picture up
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = properties?[kCGImagePropertyPixelWidth] as? Int ?? maxPixel
        let height = properties?[kCGImagePropertyPixelHeight] as? Int ?? maxPixel
        let target = max(1, min(maxPixel, max(width, height)))

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: target
        ]

        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

// MARK: - View

/// Stand-in shown while a picture loads, or when there is none
struct ArtworkPlaceholder: View {
    var symbol: String = "music.note"

    var body: some View {
        Color.secondary.opacity(0.2)
            .overlay {
                Image(systemName: symbol)
                    .foregroundStyle(.secondary)
            }
    }
}

/// Drop-in for `AsyncImage` in lists and grids.
///
/// - Downloads the size the view is drawn at, not the full-size original.
/// - Keeps decoded pictures, so scrolling back never flashes a placeholder.
/// - Shows a still placeholder (no spinner per tile) when loading or when there is no picture.
///
/// Give it a frame like `AsyncImage`: `.frame(width:height:)`, then clip as needed.
struct ArtworkImage<Placeholder: View>: View {
    @Environment(\.displayScale) private var displayScale

    @State private var loaded: Loaded? = nil

    private struct Loaded {
        let request: ArtworkRequest
        let image: UIImage
    }

    private let url: URL?
    private let pointSize: CGFloat
    private let contentMode: ContentMode
    private let placeholder: Placeholder

    /// - Parameter pointSize: The longest side the picture is shown at, in points
    init(url: URL?, pointSize: CGFloat, contentMode: ContentMode = .fill, @ViewBuilder placeholder: () -> Placeholder) {
        self.url = url
        self.pointSize = pointSize
        self.contentMode = contentMode
        self.placeholder = placeholder()
    }

    /// Rounded up to a hundred pixels, so views of similar sizes share one download
    private var request: ArtworkRequest {
        let pixels = Int((pointSize * displayScale / 100).rounded(.up)) * 100
        let maxPixel = max(pixels, 100)
        return ArtworkRequest(url: url?.resizedArtwork(maxPixel: maxPixel), maxPixel: maxPixel)
    }

    var body: some View {
        let request = self.request

        Group {
            if let image = shownImage(for: request) {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else {
                placeholder
            }
        }
        .task(id: request) {
            await load(request)
        }
    }

    private func shownImage(for request: ArtworkRequest) -> UIImage? {
        if let loaded, loaded.request == request { return loaded.image }

        // A picture seen before is there on the first frame
        guard let key = request.cacheKey else { return nil }
        return ArtworkCache.shared.image(for: key)
    }

    @MainActor
    private func load(_ request: ArtworkRequest) async {
        guard let url = request.url, let key = request.cacheKey else {
            loaded = nil
            return
        }

        if let cached = ArtworkCache.shared.image(for: key) {
            loaded = Loaded(request: request, image: cached)
            return
        }

        guard let image = await ArtworkLoader.image(for: url, maxPixel: request.maxPixel),
              !Task.isCancelled else { return }

        withAnimation(.easeOut(duration: 0.15)) {
            loaded = Loaded(request: request, image: image)
        }
    }
}

extension ArtworkImage where Placeholder == ArtworkPlaceholder {
    init(url: URL?, pointSize: CGFloat, contentMode: ContentMode = .fill, symbol: String = "music.note") {
        self.init(url: url, pointSize: pointSize, contentMode: contentMode) {
            ArtworkPlaceholder(symbol: symbol)
        }
    }
}
