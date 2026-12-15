import Foundation

/// The last requests sent to Cider and how they went, for the Connection Diagnostics screen.
/// The token is a header and is never recorded.
@MainActor
final class RequestLog: ObservableObject {
    static let shared = RequestLog()

    struct Entry: Identifiable {
        let id = UUID()
        let date: Date
        let method: String
        let url: String
        /// nil when no reply came back at all
        let status: Int?
        let milliseconds: Int
        /// The start of the reply, or why the request failed
        let detail: String

        var succeeded: Bool { status.map { (200...299).contains($0) } ?? false }
    }

    @Published private(set) var entries: [Entry] = []

    func clear() { entries = [] }

    private func add(_ entry: Entry) {
        entries.insert(entry, at: 0)
        if entries.count > 100 { entries.removeLast(entries.count - 100) }
    }

    /// Can be called from anywhere
    nonisolated static func record(method: String, url: String, status: Int?, started: Date, detail: String) {
        let entry = Entry(
            date: Date(),
            method: method,
            url: url,
            status: status,
            milliseconds: Int(Date().timeIntervalSince(started) * 1000),
            detail: String(detail.prefix(240))
        )
        Task { @MainActor in shared.add(entry) }
    }

    /// "NSURLErrorDomain -1004: Could not connect to the server."
    nonisolated static func describe(_ error: Error) -> String {
        let ns = error as NSError
        return "\(ns.domain) \(ns.code): \(ns.localizedDescription)"
    }

    nonisolated static func snippet(_ data: Data) -> String {
        (String(data: data.prefix(240), encoding: .utf8) ?? "[\(data.count) bytes, not text]")
            .replacingOccurrences(of: "\n", with: " ")
    }
}
