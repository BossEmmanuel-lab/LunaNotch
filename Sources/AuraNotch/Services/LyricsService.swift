import Combine
import Foundation

final class LyricsService: ObservableObject {
    @Published private(set) var state: LyricsState = .idle

    private var cache: [String: LyricsState] = [:]
    private var currentTrackKey: String?
    private var fetchTask: Task<Void, Never>?

    private struct LRCLibRecord: Decodable {
        let trackName: String?
        let artistName: String?
        let duration: Double?
        let instrumental: Bool?
        let plainLyrics: String?
        let syncedLyrics: String?
    }

    func fetchLyrics(for track: Track) {
        guard track.source != .none, !track.title.isEmpty else {
            fetchTask?.cancel()
            currentTrackKey = nil
            state = .idle
            return
        }

        let key = "\(track.artist.lowercased())|\(track.title.lowercased())"
        if key == currentTrackKey && state != .idle {
            return
        }
        currentTrackKey = key

        if let cached = cache[key] {
            state = cached
            return
        }

        fetchTask?.cancel()
        state = .loading

        fetchTask = Task { [weak self] in
            guard let self else { return }
            let result = await self.queryLRCLib(track: track)
            guard !Task.isCancelled else { return }

            await MainActor.run {
                guard self.currentTrackKey == key else { return }
                self.cache[key] = result
                self.state = result
            }
        }
    }

    static func activeLineIndex(in lines: [LyricLine], at time: Double) -> Int? {
        guard !lines.isEmpty else { return nil }
        var low = 0
        var high = lines.count - 1
        var result: Int? = nil

        while low <= high {
            let mid = (low + high) / 2
            if lines[mid].startTime <= time {
                result = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return result
    }

    // MARK: - Network Queries

    private func queryLRCLib(track: Track) async -> LyricsState {
        // 1. Try exact endpoint first (only accept if synced lyrics exist and duration is within ±4s)
        if let record = await fetchExact(track: track),
           let synced = record.syncedLyrics, !synced.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           durationMatches(record.duration, target: track.duration, tolerance: 4.5),
           let parsed = parseRecord(record, trackDuration: track.duration) {
            return parsed
        }

        // 2. Fallback to cleaned search query with strict duration + version scoring
        let cleanTitle = cleanQueryPart(track.title)
        let primaryArtist = track.artist
            .components(separatedBy: CharacterSet(charactersIn: ",&"))
            .first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? track.artist

        if let record = await fetchSearch(
            query: "\(primaryArtist) \(cleanTitle)",
            trackTitle: track.title,
            targetDuration: track.duration
        ), let parsed = parseRecord(record, trackDuration: track.duration) {
            return parsed
        }

        return .unavailable
    }

    private func fetchExact(track: Track) async -> LRCLibRecord? {
        var comps = URLComponents(string: "https://lrclib.net/api/get")
        var items = [
            URLQueryItem(name: "artist_name", value: track.artist),
            URLQueryItem(name: "track_name", value: track.title)
        ]
        if !track.album.isEmpty {
            items.append(URLQueryItem(name: "album_name", value: track.album))
        }
        if track.duration > 0 {
            items.append(URLQueryItem(name: "duration", value: String(Int(round(track.duration)))))
        }
        comps?.queryItems = items

        guard let url = comps?.url else { return nil }
        var request = URLRequest(url: url)
        request.setValue("AuraNotch/1.0 (macOS)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 8

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return nil }
            return try JSONDecoder().decode(LRCLibRecord.self, from: data)
        } catch {
            return nil
        }
    }

    private func durationMatches(_ candidate: Double?, target: Double, tolerance: Double) -> Bool {
        guard target > 0, let candidate, candidate > 0 else { return true }
        return abs(candidate - target) <= tolerance
    }

    private func fetchSearch(query: String, trackTitle: String, targetDuration: Double) async -> LRCLibRecord? {
        var comps = URLComponents(string: "https://lrclib.net/api/search")
        comps?.queryItems = [URLQueryItem(name: "q", value: query)]

        guard let url = comps?.url else { return nil }
        var request = URLRequest(url: url)
        request.setValue("AuraNotch/1.0 (macOS)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 8

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return nil }
            let records = try JSONDecoder().decode([LRCLibRecord].self, from: data)
            guard !records.isEmpty else { return nil }

            let synced = records.filter { !($0.syncedLyrics ?? "").isEmpty }
            let pool = synced.isEmpty ? records : synced
            let lowerWanted = trackTitle.lowercased()
            let unwantedTags = ["sped up", "slowed", "nightcore", "remix", "live", "acoustic", "karaoke", "instrumental"]

            // Score candidates: strongly favor exact duration match and reject mismatched versions (sped up/slowed/live)
            return pool.min { a, b in
                scoreCandidate(a, lowerWanted: lowerWanted, unwantedTags: unwantedTags, targetDuration: targetDuration) <
                scoreCandidate(b, lowerWanted: lowerWanted, unwantedTags: unwantedTags, targetDuration: targetDuration)
            }
        } catch {
            return nil
        }
    }

    private func scoreCandidate(
        _ record: LRCLibRecord,
        lowerWanted: String,
        unwantedTags: [String],
        targetDuration: Double
    ) -> Double {
        var penalty = 0.0
        if targetDuration > 0, let d = record.duration, d > 0 {
            penalty += abs(d - targetDuration)
        } else {
            penalty += 15.0
        }
        let recTitle = (record.trackName ?? "").lowercased()
        for tag in unwantedTags {
            if recTitle.contains(tag) && !lowerWanted.contains(tag) {
                penalty += 60.0
            }
        }
        return penalty
    }

    private func cleanQueryPart(_ text: String) -> String {
        var cleaned = text
        let patterns = [
            #"\s*\(feat\.[^)]*\)"#,
            #"\s*\[feat\.[^\]]*\]"#,
            #"\s*\(with[^)]*\)"#,
            #"\s*-\s*Remastered.*"#,
            #"\s*\(Remastered[^)]*\)"#
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) {
                let range = NSRange(cleaned.startIndex..., in: cleaned)
                cleaned = regex.stringByReplacingMatches(in: cleaned, range: range, withTemplate: "")
            }
        }
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - LRC Parsing & Progressive Word Timing

    private func parseRecord(_ record: LRCLibRecord, trackDuration: Double) -> LyricsState? {
        if let synced = record.syncedLyrics, !synced.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let lines = Self.parseLRC(synced, trackDuration: trackDuration)
            if !lines.isEmpty {
                return .synced(lines)
            }
        }
        if let plain = record.plainLyrics, !plain.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let lines = plain
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            if !lines.isEmpty {
                return .plain(lines)
            }
        }
        return nil
    }

    static func parseLRC(_ lrc: String, trackDuration: Double) -> [LyricLine] {
        let pattern = #"\[(\d{1,2}):(\d{2})(?:[\.:](\d{1,3}))?\]"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }

        var rawEntries: [(time: Double, text: String)] = []

        for rawLine in lrc.components(separatedBy: .newlines) {
            let nsLine = rawLine as NSString
            let matches = regex.matches(in: rawLine, range: NSRange(location: 0, length: nsLine.length))
            guard !matches.isEmpty else { continue }

            let lastEnd = matches.last!.range.location + matches.last!.range.length
            let text = nsLine.substring(from: lastEnd).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }

            for match in matches {
                let minStr = nsLine.substring(with: match.range(at: 1))
                let secStr = nsLine.substring(with: match.range(at: 2))
                var frac: Double = 0
                if match.range(at: 3).location != NSNotFound {
                    let fracStr = nsLine.substring(with: match.range(at: 3))
                    if fracStr.count == 2 {
                        frac = (Double(fracStr) ?? 0) / 100.0
                    } else if fracStr.count == 3 {
                        frac = (Double(fracStr) ?? 0) / 1000.0
                    } else {
                        frac = (Double(fracStr) ?? 0) / 10.0
                    }
                }
                let timestamp = (Double(minStr) ?? 0) * 60.0 + (Double(secStr) ?? 0) + frac
                rawEntries.append((time: timestamp, text: text))
            }
        }

        rawEntries.sort { $0.time < $1.time }

        var result: [LyricLine] = []
        for (idx, entry) in rawEntries.enumerated() {
            let nextTime: Double
            if idx + 1 < rawEntries.count {
                nextTime = rawEntries[idx + 1].time
            } else {
                nextTime = max(trackDuration, entry.time + 5.0)
            }
            // Cap a single lyric line's vocal sweep window so long instrumental breaks don't drag out one phrase
            let activeSpan = min(max(nextTime - entry.time, 0.8), 7.5)
            let endTime = entry.time + activeSpan
            let words = buildWordTimings(text: entry.text, start: entry.time, end: endTime)

            result.append(
                LyricLine(
                    id: idx,
                    startTime: entry.time,
                    endTime: nextTime,
                    text: entry.text,
                    words: words
                )
            )
        }

        return result
    }

    private static func buildWordTimings(text: String, start: Double, end: Double) -> [LyricWord] {
        let tokens = text.split(separator: " ").map(String.init)
        guard !tokens.isEmpty else { return [] }

        // Leave a slight breathing margin at the end of the line
        let usableDuration = max((end - start) * 0.90, 0.4)
        let weights = tokens.map { Double(max($0.count, 2)) }
        let totalWeight = weights.reduce(0, +)

        var cursor = start
        var words: [LyricWord] = []
        for (idx, token) in tokens.enumerated() {
            let slice = usableDuration * (weights[idx] / totalWeight)
            let wordEnd = cursor + slice
            words.append(LyricWord(id: idx, text: token, startTime: cursor, endTime: wordEnd))
            cursor = wordEnd
        }
        return words
    }
}
