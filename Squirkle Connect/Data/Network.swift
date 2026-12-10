// Made by Lumaa

import Foundation

enum NetworkError: Error {
    case invalidURL
    case invalidResponse
    case decodingError
    case serverError(String)
}

enum Network {
    static let hostOverrideKey = "diagnosticsHostOverride"
    static let portOverrideKey = "diagnosticsPort"

    /// The port Cider is reached on. Cider uses 10767, and Diagnostics can point the app at a forwarded port instead.
    static var port: Int {
        let saved = UserDefaults.standard.integer(forKey: portOverrideKey)
        return (1...65535).contains(saved) ? saved : 10767
    }

    /// Diagnostics option: send "Host: 127.0.0.1:10767", as if the request came from the PC itself.
    /// This only changes the name the request is addressed to. It can't change where it comes from.
    static func applyHostOverride(_ request: inout URLRequest) {
        guard UserDefaults.standard.bool(forKey: hostOverrideKey) else { return }
        request.setValue("127.0.0.1:10767", forHTTPHeaderField: "Host")
    }

    /// One shared session for every Cider API call.
    ///
    /// Tuned for a LAN link, where the goal is the smallest possible delay:
    /// - connections are kept alive and reused, so there is no TCP handshake
    ///   before each request once the first one has gone through;
    /// - dynamic replies (now-playing, state, queue) are never cached, so the
    ///   app never shows a stale track;
    /// - the per-request timeout is short, so an unreachable host fails fast
    ///   instead of hanging for the default 30 seconds;
    /// - `.responsiveData` asks the system to treat these as latency-sensitive.
    static let apiSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 30
        config.httpMaximumConnectionsPerHost = 6
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.networkServiceType = .responsiveData
        config.waitsForConnectivity = false
        config.urlCache = nil
        return URLSession(configuration: config)
    }()

    /// Session for album and playlist artwork.
    ///
    /// The picture at an artwork address never changes, so a saved copy is always
    /// reused (the shared cache is sized in `Squirkle_ConnectApp`), unlike the API
    /// session above which must never serve stale data.
    static let artworkSession: URLSession = {
        let config = URLSessionConfiguration.default
        config.urlCache = URLCache.shared
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.httpMaximumConnectionsPerHost = 6
        config.timeoutIntervalForRequest = 20
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()
}