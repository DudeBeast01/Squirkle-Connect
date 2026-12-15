// Made by Lumaa

import SwiftUI
import LyricsStudioKit
import MusicKit

struct LyricsView: View {
    @Environment(\.dismiss) private var dismiss: DismissAction
    @Environment(\.colorScheme) var colorScheme: ColorScheme

    @ObservedObject private var userDevice: UserDevice = .shared

    var device: Device
    @Binding var currentTrack: Track?
    @Binding var currentTime: Double
    /// Lets the words keep filling in between the time updates Cider sends
    var isPlaying: Bool = false

    @State private var lyrics: [LyricLine] = []
    @State private var lyricsProvider: Parser.LyricProvider?
    @State private var activeLine: LyricLine?
    @State private var clock: LyricClock = LyricClock()

    @State private var isLoading: Bool = false

    private let lineSpacing: CGFloat = 18 // Increased spacing between lines
    public static let lyricAdvanceTime: Double = 0.2 // Advance lyrics 0.2 seconds early

    private var lyricProviderString: String? {
        guard let lyricsProvider else { return nil }

        switch lyricsProvider {
            case .mxm:
                return "Musixmatch"
            case .am:
                return "Apple Music"
			case .studio:
				return "User Submitted"
            case .cache:
                return "Squirkle Connect (Cache)"
        }
    }

    var body: some View {
        // The one place the clock is fed, so every line reads the same time
        let _ = clock.update(raw: currentTime, playing: isPlaying)

        GeometryReader { geometry in
            ZStack {
                VStack(spacing: 0) {
                    if !self.isLoading {
                        if lyrics.isEmpty {
                            ContentUnavailableView("No lyrics available", systemImage: "quote.bubble")
                                .frame(maxHeight: .infinity)
                        } else {
                            ZStack {
                                if userDevice.horizontalOrientation == .portrait || userDevice.isPad {
                                    LyricsScrollView(
                                        lyrics: lyrics,
                                        track: currentTrack,
                                        activeLine: $activeLine,
                                        currentTime: $currentTime,
                                        isPlaying: isPlaying,
                                        clock: clock,
                                        viewportHeight: geometry.size.height,
                                        lineSpacing: lineSpacing,
                                        changeTime: seekToTime
                                    )
                                    .environmentObject(device)
                                } else {
                                    ImmersiveLyricsView(
                                        lyrics: lyrics,
                                        activeLine: $activeLine,
                                        currentTime: $currentTime,
                                        isPlaying: isPlaying,
                                        clock: clock
                                    )
                                }
                            }
                            .overlay(alignment: UserDevice.shared.horizontalOrientation.isPortrait() ? .bottom : .top) {
                                if let lyricProviderString {
                                    Text(lyricProviderString)
                                        .font(.callout)
                                        .padding(.horizontal)
                                        .padding(.vertical, 7.5)
                                        .glassEffect(.regular, in: .capsule)
                                        .padding(.bottom, 22.5)
                                }
                            }
                        }
                    } else {
                        ProgressView()
                            .progressViewStyle(.circular)
                            .foregroundStyle(Color.primary)
                            .frame(maxHeight: .infinity)
                    }
                }
                .frame(width: geometry.size.width)
            }
        }
        .foregroundStyle(colorScheme == .dark ? .white : .black)
        .task(id: currentTrack?.lyricsKey) {
            await self.fetchAllLyrics()
        }
        .onChange(of: currentTime) { _, _ in
            updateCurrentLyric()
        }
        // Cider only sends the time now and then, so the line follows our own clock in between
        .task(id: isPlaying) {
            guard isPlaying else { return }
            while !Task.isCancelled {
                updateCurrentLyric()
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    // MARK: - Methods

    private func seekToTime(to newTime: Double) async {
        debugLog("Seeking to time: \(newTime)")
        do {
            _ = try await device.sendRequest(endpoint: "playback/seek", method: "POST", body: ["position": newTime])
        } catch {
            debugLog(error)
        }
    }

    private func updateCurrentLyric() {
        let time = clock.now() + Self.lyricAdvanceTime

        guard let currentLine = lyrics.last(where: { $0.timestamp <= time }) else {
            if activeLine != nil { activeLine = nil }
            return
        }
        guard currentLine.id != activeLine?.id else { return }

        withAnimation(.easeInOut.speed(0.85)) {
            activeLine = currentLine
        }
    }

    /// Puts finished lyrics on screen
    private func show(_ entry: LyricStore.Entry) {
        self.lyricsProvider = entry.provider
        self.lyrics = entry.lines
        self.activeLine = nil
        self.isLoading = false
        self.updateCurrentLyric()
    }

    private func fetchAllLyrics() async {
        guard let track = currentTrack else {
            self.lyrics = []
            self.activeLine = nil
            self.lyricsProvider = nil
            self.isLoading = false
            return
        }
        let key = track.lyricsKey

        // Songs we've already loaded show up straight away
        if let cached = LyricStore.shared.entry(for: key) {
            self.show(cached)
            return
        }

        // Clear the previous song's lyrics before loading the next
        self.lyrics = []
        self.activeLine = nil
        self.lyricsProvider = nil
        self.isLoading = true

        // A newer song cancels this load, and then the new load owns isLoading
        defer { if !Task.isCancelled { self.isLoading = false } }

        func finish(_ entry: LyricStore.Entry) {
            guard !Task.isCancelled else { return }
            LyricStore.shared.store(entry, for: key)
            self.show(entry)
        }

        // Prefer lyrics that know when every word is sung. Lines without word timing are the fallback.
        var fallback: LyricStore.Entry?

        if let studio = await self.fetchLyricsStudio(for: track) { // Cider Lyrics Studio (powered by LyricsStudioKit)
            if studio.hasWordTiming { return finish(studio) }
            fallback = studio
        }
        guard !Task.isCancelled else { return }

        if let syllable = await self.fetchLyricsAm(for: track, syllable: true) {
            if syllable.hasWordTiming { return finish(syllable) }
            if fallback == nil { fallback = syllable }
        }
        guard !Task.isCancelled else { return }

        if let fallback { return finish(fallback) }

        if let am = await self.fetchLyricsAm(for: track, syllable: false) { return finish(am) }
        guard !Task.isCancelled else { return }

        if let mxm = await self.fetchLyricsMxm(for: track) { return finish(mxm) }
    }

    private func parse(_ data: Data, provider: Parser.LyricProvider) -> LyricStore.Entry? {
        let xmlParser = XMLParser(data: data)
        let ttmlParser = Parser(provider: provider)
        xmlParser.delegate = ttmlParser
        xmlParser.parse()

        guard !ttmlParser.lyrics.isEmpty else { return nil }
        return LyricStore.Entry(provider: provider, lines: ttmlParser.lyrics)
    }

    private func fetchLyricsMxm(for track: Track) async -> LyricStore.Entry? {
        guard let lyricsUrl = URL(string: "https://rise.cider.sh/api/v1/lyrics/mxm") else { return nil }

        do {
            debugLog("Fetching lyrics ONLINE for track: \(track.id)")

            let lyricReq: Track.RequestLyrics = .init(track: track)
            let encoder: JSONEncoder = .init()
            let body: Data = try encoder.encode(lyricReq)

            var req = URLRequest(url: lyricsUrl, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 20)
            req.addValue("application/json", forHTTPHeaderField: "Content-Type")

            req.httpMethod = "POST"
            req.httpBody = body

            let (data, response) = try await URLSession.shared.data(for: req)
            guard !Task.isCancelled else { return nil }

            if let http = response as? HTTPURLResponse, http.statusCode == 200 {
                let decoder: JSONDecoder = .init()
                let mxm = try decoder.decode(Track.MxmLyrics.self, from: data)

                let lines = mxm.decodeHtml()
                debugLog("Parsed \(lines.count) lyric lines")
                if lines.count > 0 {
                    return LyricStore.Entry(provider: .mxm, lines: lines)
                }
            } else {
                throw NetworkError.serverError("Couldn't reach server")
            }
        } catch {
            debugLog(error)
        }
        return nil
    }

    /// Apple's own lyrics through Cider. `syllable` asks for the version with every word timed.
    private func fetchLyricsAm(for track: Track, syllable: Bool) async -> LyricStore.Entry? {
        do {
            guard let storefront = await self.getStorefront() else { return nil }

            debugLog("Fetching \(syllable ? "syllable " : "")lyrics FROM CLIENT for track: \(track.id)")
            let kind: String = syllable ? "syllable-lyrics" : "lyrics"
            let path: String = "/v1/catalog/\(storefront)/songs/\(track.catalogId)/\(kind)?l=en-US&platform=web&art[url]=f"
			let data = try await device.sendRequest(endpoint: "amapi/run-v3", method: "POST", body: ["path": path], version: "v1")
            guard !Task.isCancelled else { return nil }

			guard let items = (data as? [String: Any])?["data"] as? [[String: Any]],
                  let attributes = items.first?["attributes"] as? [String: Any],
                  let ttml = attributes["ttml"] as? String,
                  let xml = ttml.data(using: .utf8)
            else {
                return nil
            }

            return self.parse(xml, provider: .am)
        } catch {
            debugLog("Error fetching lyrics: \(error)")
        }
        return nil
    }

	private func fetchLyricsStudio(for track: Track) async -> LyricStore.Entry? {
		do {
			let result: StudioLyricResponse = try await LyricsStudio.fetchLyrics(for: MusicItemID(rawValue: track.catalogId))
			guard !Task.isCancelled, let data: Data = result.ttml.data(using: .utf8) else { return nil }

			return self.parse(data, provider: .studio)
		} catch {
			debugLog("Error fetching studio: \(error)")
		}

		return nil
	}

    private func getStorefront() async -> String? {
        if let known = LyricStore.shared.storefront(for: device.id) { return known }

        do {
			guard let data: [[String: Any]] = try await device.runAppleMusicAPI(path: "/v1/me/storefront?limit=1") as? [[String: Any]] else {
				return nil
			}

			if let storefrontId: String = data.first?["id"] as? String {
                LyricStore.shared.setStorefront(storefrontId, for: device.id)
                return storefrontId
            }

			return nil
        } catch {
            debugLog("Error fetching storefront: \(error)")
        }

        return nil
    }
}

// MARK: - Storage

/// Lyrics we've already loaded, so going back to a song doesn't ask the network again
final class LyricStore: @unchecked Sendable {
    static let shared = LyricStore()

    struct Entry {
        let provider: Parser.LyricProvider
        let lines: [LyricLine]

        /// If every word of the lyrics is timed, and not just each line
        var hasWordTiming: Bool { lines.contains { !$0.words.isEmpty } }
    }

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    private var order: [String] = []
    private var storefronts: [UUID: String] = [:]

    func entry(for key: String) -> Entry? {
        lock.lock(); defer { lock.unlock() }
        return entries[key]
    }

    func store(_ entry: Entry, for key: String) {
        lock.lock(); defer { lock.unlock() }
        if entries[key] == nil { order.append(key) }
        entries[key] = entry

        // Keep the newest songs only
        while order.count > 40 {
            entries[order.removeFirst()] = nil
        }
    }

    func storefront(for device: UUID) -> String? {
        lock.lock(); defer { lock.unlock() }
        return storefronts[device]
    }

    func setStorefront(_ storefront: String, for device: UUID) {
        lock.lock(); defer { lock.unlock() }
        storefronts[device] = storefront
    }
}

/// Follows the song between the time updates Cider sends, so the words fill in smoothly
/// instead of in steps. It's fed by ``LyricsView`` and read by the line being sung.
final class LyricClock {
    private var anchorTime: Double = 0
    private var anchorDate: Date = Date()
    private var lastRaw: Double = -1
    private var playing: Bool = false

    /// Takes Cider's latest time. Calling it again with the same values does nothing.
    func update(raw: Double, playing isPlaying: Bool) {
        guard raw != lastRaw || isPlaying != playing else { return }

        let date = Date()
        if playing && isPlaying && lastRaw >= 0 {
            // Nudge towards Cider's time instead of jumping, unless we're clearly off (a seek)
            let predicted = anchorTime + date.timeIntervalSince(anchorDate)
            let drift = raw - predicted
            anchorTime = abs(drift) < 0.5 ? predicted + drift * 0.3 : raw
        } else {
            anchorTime = raw
        }

        anchorDate = date
        lastRaw = raw
        playing = isPlaying
    }

    /// Where the song is right now, in seconds
    func now() -> Double {
        guard playing else { return anchorTime }
        return anchorTime + Date().timeIntervalSince(anchorDate)
    }
}

// MARK: - Views

struct LyricsScrollView: View {
    @EnvironmentObject private var device: Device

    let lyrics: [LyricLine]
    let track: Track?
    @Binding var activeLine: LyricLine?

    @Binding var currentTime: Double
    var isPlaying: Bool = false
    var clock: LyricClock? = nil

    let viewportHeight: CGFloat
    let lineSpacing: CGFloat

    let changeTime: (Double) async -> Void

    @State private var isDragging: Bool = false

    @State private var sharingLyric: LyricLine? = nil
    /// The line the instrumental break being played comes before
    @State private var currentBreak: UUID? = nil

    var body: some View {
        let breaks = LyricBreak.make(from: lyrics)

        GeometryReader { geometry in
            ScrollViewReader { scrollView in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: lineSpacing) {
                        Spacer(minLength: 180) // Space for one line above active lyric
                        ForEach(lyrics) { line in
                            // The last line steps back while the dots are playing, like Apple Music
                            let isActive: Bool = line.id == activeLine?.id && currentBreak == nil
                            if let gap = breaks[line.id] {
                                InstrumentalDots(
                                    start: gap.start,
                                    end: gap.end,
                                    isCurrent: currentBreak == line.id,
                                    isPlaying: isPlaying,
                                    clock: clock
                                )
                                .id("break-\(line.id)")
                            }
                            Button {
                                Task {
                                    defer {
                                        self.activeLine = line
                                        self.currentTime = line.timestamp + LyricsView.lyricAdvanceTime
                                    }
                                    await self.changeTime(line.timestamp + LyricsView.lyricAdvanceTime)
                                }
                            } label: {
                                LyricLineView(
                                    lyric: line,
                                    isActive: isActive,
                                    maxWidth: geometry.size.width - 20,
                                    tick: isActive ? currentTime : 0,
                                    isPlaying: isPlaying,
                                    clock: clock
                                )
                                .frame(maxWidth: .infinity, alignment: line.altVoice ? .trailing : .leading)
                                .padding(.horizontal, 20)
                                .scrollTransition { content, phase in
                                    content
                                        .offset(y: phase.isIdentity ? 0.0 : max(min(phase.value * 17.5, 17.5), -17.5))
                                        .opacity(phase.isIdentity ? 1.0 : 0.85)
                                        .blur(radius: phase.isIdentity ? 0.0 : 8.5)
                                }
                            }
                            .buttonStyle(LyricButton(line))
                            .id(line.id)
                            .contextMenu {
                                Button {
                                    self.sharingLyric = line
                                } label: {
                                    Label("Share lyric", systemImage: "square.and.arrow.up")
                                }
                                .disabled(self.track == nil)
							} preview: {
								LyricLineView(
									lyric: line,
									isActive: true,
									maxWidth: geometry.size.width - 20
								)
								.frame(maxWidth: .infinity, alignment: line.altVoice ? .trailing : .leading)
								.padding(EdgeInsets(top: 60, leading: 40, bottom: 60, trailing: 40))
								.background(Color.ciderBack)
								.clipShape(RoundedRectangle(cornerRadius: 15.0))
							}
                        }
                        Spacer(minLength: viewportHeight - 180) // Remaining space below lyrics
                    }
                }
                .fullScreenCover(item: $sharingLyric) {
                    self.sharingLyric = nil
                } content: { lyric in
                    if let track = self.track {
                        LyricShare(track: track, lyric: lyric)
                    } else {
                        ProgressView()
                            .onAppear {
                                self.sharingLyric = nil
                            }
                    }
                }
                .scrollClipDisabled()
                // Between lines there can be a long instrumental, which gets three dots
                .task(id: isPlaying) {
                    guard isPlaying, let clock, !breaks.isEmpty else { return }
                    while !Task.isCancelled {
                        let time = clock.now()
                        let inBreak = breaks.first { time >= $0.value.start && time < $0.value.end }?.key
                        if inBreak != currentBreak {
                            currentBreak = inBreak
                            if let inBreak, !isDragging {
                                withAnimation(.spring(response: 0.6, dampingFraction: 0.86)) {
                                    scrollView.scrollTo("break-\(inBreak)", anchor: UnitPoint(x: 0.5, y: 0.25))
                                }
                            }
                        }
                        try? await Task.sleep(for: .milliseconds(100))
                    }
                }
                .onChange(of: activeLine) { _, newActiveLine in
                    if let newActiveLine = newActiveLine, !isDragging {
                        withAnimation(.spring(response: 0.6, dampingFraction: 0.86)) {
                            if let index = lyrics.firstIndex(of: newActiveLine), index > 0 {
                                scrollView.scrollTo(lyrics[index - 1].id, anchor: .top)
                            }
                        }
                    }
                }
            }
        }
        .frame(height: viewportHeight)
    }
}

/// A stretch with no singing, shown as three dots that fill in
struct LyricBreak {
    let start: Double
    let end: Double

    /// Shorter gaps than this are just a breath
    static let minimum: Double = 5

    /// Breaks keyed by the line that comes after them, including one before the first line
    static func make(from lyrics: [LyricLine]) -> [UUID: LyricBreak] {
        var result: [UUID: LyricBreak] = [:]
        var previousEnd: Double = 0

        for line in lyrics {
            if line.timestamp - previousEnd >= minimum {
                result[line.id] = LyricBreak(start: previousEnd, end: line.timestamp)
            }
            // Without an end we can't tell how long it's sung for, so no break follows
            previousEnd = line.end ?? line.timestamp + minimum
        }
        return result
    }
}

struct InstrumentalDots: View {
    let start: Double
    let end: Double
    let isCurrent: Bool
    let isPlaying: Bool
    let clock: LyricClock?

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !(isCurrent && isPlaying))) { _ in
            let time = isCurrent ? (clock?.now() ?? start) : start
            let progress = min(max((time - start) / max(end - start, 0.1), 0), 1)
            // Slow breathing while it plays, and the dots shrink away just before the singing starts
            let breathing = isCurrent ? 1 + 0.07 * sin(time * 2.4) : 1
            let leaving = isCurrent ? min(max((end - time) / 0.5, 0), 1) : 1

            HStack(spacing: 10) {
                ForEach(0..<3) { index in
                    let fill = min(max(progress * 3 - Double(index), 0), 1)
                    Circle()
                        .fill(Color.white.opacity(0.3 + 0.7 * fill))
                        .frame(width: 14, height: 14)
                        .scaleEffect((isCurrent ? 1 + 0.25 * fill : 0.7) * breathing * (0.5 + 0.5 * leaving))
                }
            }
            .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
            .padding(.horizontal, 20)
            .opacity(isCurrent ? leaving : 0)
            .animation(.easeInOut(duration: 0.4), value: isCurrent)
        }
    }
}

struct ImmersiveLyricsView: View {
    let lyrics: [LyricLine]
    @Binding var activeLine: LyricLine?
    @Binding var currentTime: Double
    var isPlaying: Bool = false
    var clock: LyricClock? = nil

    var body: some View {
        GeometryReader { geometry in
            if let activeLine {
                LyricLineView(
                    lyric: activeLine,
                    isActive: true,
                    maxWidth: geometry.size.width - 40,
                    tick: currentTime,
                    isPlaying: isPlaying,
                    clock: clock,
                    fontSize: 52,
                    centered: true
                )
                .frame(width: geometry.size.width, height: geometry.size.height, alignment: .center)
                .id(activeLine.id)
                .transition(.opacity)
            }
        }
    }
}

enum LyricStyle {
    /// Words that haven't been sung yet, and lines that aren't playing
    static let dim: Color = Color.gray.opacity(0.4)
    /// Words light up this much early, to make up for the time the remote's updates take to arrive
    static let wordLead: Double = 0.08
}

struct LyricLineView: View {
    let lyric: LyricLine
    let isActive: Bool
    let maxWidth: CGFloat
    /// The playback time Cider last sent. Only here so the line redraws when it changes.
    var tick: Double = 0
    var isPlaying: Bool = false
    /// Without a clock, or without timed words, the whole line is simply shown at once
    var clock: LyricClock? = nil
    var fontSize: CGFloat = 34
    var centered: Bool = false

    /// User-chosen text size, set in Settings
    @AppStorage("lyricsFontScale") private var fontScale: Double = 1.0

    @Environment(\.colorScheme) var colorScheme

    private var scaledFontSize: CGFloat { fontSize * fontScale }

    private var alignment: Alignment {
        centered ? .center : (lyric.altVoice ? .trailing : .leading)
    }

    private var anchor: UnitPoint {
        centered ? .center : (lyric.altVoice ? .trailing : .leading)
    }

    var body: some View {
        content
            .frame(maxWidth: maxWidth, alignment: alignment)
            .scaleEffect(isActive ? 1.0 : 0.7, anchor: anchor)
            .animation(.spring(duration: 0.3), value: isActive)
    }

    @ViewBuilder
    private var content: some View {
        if !lyric.words.isEmpty, let clock {
            // Only the line being sung redraws every frame
            TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !(isActive && isPlaying))) { _ in
                LyricWordFlow(
                    line: lyric,
                    time: isActive ? clock.now() + LyricStyle.wordLead : nil,
                    fontSize: scaledFontSize,
                    centered: centered
                )
            }
        } else {
            Text(lyric.text)
                .font(.system(size: scaledFontSize, weight: .bold))
                .foregroundStyle(textColor)
                .fixedSize(horizontal: false, vertical: true)
                .lineLimit(nil)
                .multilineTextAlignment(centered ? .center : (lyric.altVoice ? .trailing : .leading))
        }
    }

    private var textColor: Color {
        if (isActive) {
            return .white
        } else {
            return LyricStyle.dim
        }
    }
}

/// A line made of timed words that wrap like text and fill in as they're sung
struct LyricWordFlow: View {
    let line: LyricLine
    /// The song's time, or nil when the line isn't being sung
    let time: Double?
    let fontSize: CGFloat
    let centered: Bool

    var body: some View {
        let gap: CGFloat = LyricFlowLayout.spaceWidth(fontSize: fontSize)

        LyricFlowLayout(
            lineSpacing: fontSize * 0.06,
            alignment: centered ? .center : (line.altVoice ? .trailing : .leading)
        ) {
            ForEach(line.groups) { group in
                LyricWordGroupView(group: group, time: time, fontSize: fontSize)
                    .lyricGap(group.spaceAfter ? gap : 0)
            }
        }
        .animation(.easeOut(duration: 0.3), value: time == nil)
    }
}

/// One whole word, which can be made of several timed syllables
struct LyricWordGroupView: View {
    let group: LyricWordGroup
    let time: Double?
    let fontSize: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            ForEach(group.words.indices, id: \.self) { index in
                LyricSyllableView(word: group.words[index], time: time, fontSize: fontSize)
            }
        }
        .offset(y: lift)
    }

    /// Words rise a little as they start being sung
    private var lift: CGFloat {
        guard let time else { return 0 }
        let rise = min(max((time - group.begin) / 0.35, 0), 1)
        let eased = 1 - (1 - rise) * (1 - rise)
        return -fontSize * 0.07 * CGFloat(eased)
    }
}

struct LyricSyllableView: View {
    let word: LyricWord
    let time: Double?
    let fontSize: CGFloat

    /// 0 before it's sung, 1 once it has been, nil when the line isn't playing
    private var progress: Double? {
        guard let time else { return nil }
        if time >= word.end { return 1 }
        if time <= word.begin { return 0 }
        return (time - word.begin) / (word.end - word.begin)
    }

    var body: some View {
        Text(word.text)
            .font(.system(size: fontSize, weight: .bold))
            .foregroundStyle(LyricStyle.dim)
            .overlay(alignment: .leading) {
                if let progress, progress > 0 {
                    highlighted(progress)
                }
            }
    }

    @ViewBuilder
    private func highlighted(_ progress: Double) -> some View {
        let text = Text(word.text)
            .font(.system(size: fontSize, weight: .bold))
            .foregroundStyle(.white)

        if progress >= 1 {
            text
        } else {
            text.mask { wipe(progress) }
        }
    }

    /// A soft edge that moves across the word
    private func wipe(_ progress: Double) -> some View {
        let feather: Double = 0.3
        let edge: Double = progress * (1 + feather)
        let start = CGFloat(min(max(edge - feather, 0), 1))
        let end = CGFloat(min(max(edge, 0), 1))

        return LinearGradient(
            stops: [
                Gradient.Stop(color: .black, location: start),
                Gradient.Stop(color: .clear, location: end)
            ],
            startPoint: .leading,
            endPoint: .trailing
        )
    }
}

// MARK: Layout

private struct LyricGapKey: LayoutValueKey {
    static let defaultValue: CGFloat = 0
}

private extension View {
    /// The space between this word and the next one
    func lyricGap(_ gap: CGFloat) -> some View {
        layoutValue(key: LyricGapKey.self, value: gap)
    }
}

/// Lays words out left to right and wraps them onto new rows
struct LyricFlowLayout: Layout {
    enum RowAlignment {
        case leading, center, trailing
    }

    var lineSpacing: CGFloat = 0
    var alignment: RowAlignment = .leading

    private struct Row {
        var items: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    /// The width of a space in the lyrics font
    static func spaceWidth(fontSize: CGFloat) -> CGFloat {
        let font = UIFont.systemFont(ofSize: fontSize, weight: .bold)
        return (" " as NSString).size(withAttributes: [.font: font]).width
    }

    private func makeRows(maxWidth: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        var previousGap: CGFloat = 0

        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)

            if row.items.isEmpty {
                row = Row(items: [index], width: size.width, height: size.height)
            } else if row.width + previousGap + size.width <= maxWidth + 0.5 {
                row.items.append(index)
                row.width += previousGap + size.width
                row.height = max(row.height, size.height)
            } else {
                rows.append(row)
                row = Row(items: [index], width: size.width, height: size.height)
            }

            previousGap = subviews[index][LyricGapKey.self]
        }

        if !row.items.isEmpty { rows.append(row) }
        return rows
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = makeRows(maxWidth: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.reduce(CGFloat(0)) { $0 + $1.height } + lineSpacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY

        for row in makeRows(maxWidth: bounds.width, subviews: subviews) {
            var x: CGFloat
            switch alignment {
                case .leading:
                    x = bounds.minX
                case .center:
                    x = bounds.minX + (bounds.width - row.width) / 2
                case .trailing:
                    x = bounds.maxX - row.width
            }

            for index in row.items {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(
                    at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(size)
                )
                x += size.width + subviews[index][LyricGapKey.self]
            }

            y += row.height + lineSpacing
        }
    }
}

// MARK: Lyric Data

extension Track {
    /// Identifies a song for lyrics. Title and artist are included as some tracks have no ID.
    var lyricsKey: String { "\(id)|\(title)|\(artist)" }
}

/// A word, or part of one, with the moment it's sung
struct LyricWord {
    let text: String
    let begin: Double
    let end: Double
    /// If a space follows it. Syllables of the same word have none.
    var trailingSpace: Bool
}

/// The syllables that make up a whole word. Words wrap onto a new row as one.
struct LyricWordGroup: Identifiable {
    let id: Int
    let words: [LyricWord]
    /// Whether a space goes before the next word
    let spaceAfter: Bool

    var begin: Double { words.first?.begin ?? 0 }
    var end: Double { words.last?.end ?? 0 }

    static func make(from words: [LyricWord]) -> [LyricWordGroup] {
        guard !words.isEmpty else { return [] }

        // Without any spaces (Japanese or Chinese, for example) every piece can wrap by itself
        let hasSpaces = words.dropLast().contains { $0.trailingSpace }

        var groups: [LyricWordGroup] = []
        var current: [LyricWord] = []

        for word in words {
            current.append(word)
            if !hasSpaces || word.trailingSpace {
                groups.append(LyricWordGroup(id: groups.count, words: current, spaceAfter: hasSpaces))
                current = []
            }
        }
        if !current.isEmpty {
            groups.append(LyricWordGroup(id: groups.count, words: current, spaceAfter: false))
        }

        return groups
    }
}

struct LyricLine: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let timestamp: Double
    let isMainLyric: Bool
    let altVoice: Bool
    /// Every word with its own time. Empty when the lyrics are only timed line by line.
    let words: [LyricWord]
    let groups: [LyricWordGroup]
    /// When the line stops being sung, if the lyrics say
    let end: Double?

    init(text: String, timestamp: Double, isMainLyric: Bool = false, altVoice: Bool = false, words: [LyricWord] = [], end: Double? = nil) {
        self.end = end
        self.text = text
        self.timestamp = timestamp
        self.isMainLyric = isMainLyric
        self.altVoice = altVoice
        self.words = words
        self.groups = LyricWordGroup.make(from: words)
    }

    static func == (lhs: LyricLine, rhs: LyricLine) -> Bool {
        lhs.id == rhs.id
    }
}
