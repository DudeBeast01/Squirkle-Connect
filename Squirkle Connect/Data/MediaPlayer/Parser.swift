// Made by Lumaa, ChatGPT & Grok

import Foundation

/// Parses the XML of the `rise.cider.sh` responses
///
/// Line-synced lyrics only have a `begin` on each `<p>`. Word-synced (syllable) lyrics also have
/// a `<span begin end>` for every word or syllable, which are kept in ``LyricLine/words``.
class Parser: NSObject, XMLParserDelegate {
    var lyrics: [LyricLine]
    var provider: Parser.LyricProvider

    private var inLine: Bool = false
    private var currentText: String
    private var currentBegin: String?
    private var currentAgent: String?
    private var currentEnd: String?
    private var currentWords: [LyricWord] = []

    /// The `<span>` elements currently open inside the line
    private var spans: [OpenSpan] = []
    /// How many translation/transliteration spans we're inside of (their text isn't sung)
    private var ignoredDepth: Int = 0

    private struct OpenSpan {
        var begin: Double?
        var end: Double?
        var text: String = ""
        var hasChildSpan: Bool = false
        var ignored: Bool = false
    }

    init(provider: Parser.LyricProvider, lyrics: [LyricLine] = []) {
        self.provider = provider
        self.lyrics = lyrics
        self.currentText = ""
        self.currentBegin = nil
        self.currentAgent = nil
    }

    // MARK: Time

    /// "HH:MM:SS.mmm", "MM:SS.mmm", "SS.mmm" and "12.5s" to seconds
    static func seconds(from string: String?) -> Double? {
        guard var text = string?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return nil }
        if text.hasSuffix("s"), !text.contains(":") { text.removeLast() }

        var total: Double = 0
        for part in text.split(separator: ":") {
            guard let value = Double(part) else { return nil }
            total = total * 60 + value
        }
        return total
    }

    // MARK: XMLParserDelegate

    func parser(_ parser: XMLParser,
                didStartElement elementName: String,
                namespaceURI: String?,
                qualifiedName qName: String?,
                attributes attributeDict: [String : String] = [:])
    {
        if elementName == "p" {
            // Save the 'begin' time and 'ttm:agent' (if present) when <p> starts, reset text.
            inLine = true
            currentBegin = attributeDict["begin"]
            currentAgent = attributeDict["ttm:agent"]
            currentEnd = attributeDict["end"]
            currentText = ""
            currentWords = []
            spans = []
            ignoredDepth = 0
        } else if elementName == "span", inLine {
            let role = attributeDict["ttm:role"] ?? ""
            let ignored = role == "x-translation" || role == "x-roman"

            if !spans.isEmpty { spans[spans.count - 1].hasChildSpan = true }
            if ignored { ignoredDepth += 1 }

            spans.append(OpenSpan(
                begin: Parser.seconds(from: attributeDict["begin"]),
                end: Parser.seconds(from: attributeDict["end"]),
                ignored: ignored
            ))
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard inLine, ignoredDepth == 0 else { return }

        // Accumulate text (including inside nested tags) for the current <p>.
        currentText += string

        if !spans.isEmpty {
            spans[spans.count - 1].text += string
        } else if !currentWords.isEmpty, string.contains(where: \.isWhitespace) {
            // A space between two <span>s, so the previous word is over
            currentWords[currentWords.count - 1].trailingSpace = true
        }
    }

    func parser(_ parser: XMLParser,
                didEndElement elementName: String,
                namespaceURI: String?,
                qualifiedName qName: String?)
    {
        if elementName == "span", inLine, let span = spans.popLast() {
            if span.ignored { ignoredDepth -= 1 }

            // Only the innermost spans hold words
            if !span.ignored, !span.hasChildSpan, let begin = span.begin {
                let text = span.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty {
                    if span.text.first?.isWhitespace == true, !currentWords.isEmpty {
                        currentWords[currentWords.count - 1].trailingSpace = true
                    }
                    currentWords.append(LyricWord(
                        text: text,
                        begin: begin,
                        end: max(span.end ?? begin, begin),
                        trailingSpace: span.text.last?.isWhitespace == true
                    ))
                }
            }
        } else if elementName == "p", inLine {
            // We reached </p>, so finalize this lyric line.
            let trimmedText = currentText
                .trimmingCharacters(in: .whitespacesAndNewlines)
            // Ignore empty lines
            let timestamp = Parser.seconds(from: currentBegin) ?? currentWords.first?.begin
            if !trimmedText.isEmpty, let timestamp {
                let isMain = trimmedText.hasPrefix("(") && trimmedText.hasSuffix(")")

                // Set altVoice based on ttm:agent value: "v1" -> false, "v2" -> true, default to false if not specified
                let altVoice = currentAgent == "v2"

                let lyricLine = LyricLine(text: trimmedText,
                                          timestamp: timestamp,
                                          isMainLyric: isMain,
                                          altVoice: altVoice,
                                          words: currentWords,
                                          end: Parser.seconds(from: currentEnd) ?? currentWords.last?.end)
                lyrics.append(lyricLine)
            }
            // Reset for next <p>
            inLine = false
            currentBegin = nil
            currentAgent = nil
            currentEnd = nil
            currentText = ""
            currentWords = []
            spans = []
            ignoredDepth = 0
        }
    }

    enum LyricProvider {
        case mxm
        case am
		case studio
        case cache
    }
}
