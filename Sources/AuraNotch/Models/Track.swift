import AppKit
import Foundation

enum MusicSource: String, Equatable {
    case youtubeMusic = "YouTube Music"
    case systemMedia = "Now Playing"
    case spotify = "Spotify"
    case appleMusic = "Apple Music"
    case none = "None"
}

enum AmbientLayoutMode: String, CaseIterable, Identifiable {
    case centered = "Centered"
    case splitLyrics = "Split Lyrics"

    var id: String { rawValue }
}

enum PositionTickMode: Equatable {
    case idle        // No timer (0 Hz)
    case coarse      // Scrubber only (4 Hz)
    case lyrics      // Smooth karaoke word highlight (15 Hz)
}

struct Track: Equatable {
    let id: String
    let title: String
    let artist: String
    let album: String
    let duration: Double
    let source: MusicSource
    let artworkURL: URL?

    static let empty = Track(
        id: "empty",
        title: "Not Playing",
        artist: "Play something in YouTube Music, Spotify, or Apple Music",
        album: "",
        duration: 0,
        source: .none,
        artworkURL: nil
    )
}

struct LyricWord: Identifiable, Equatable {
    let id: Int
    let text: String
    let startTime: Double
    let endTime: Double
}

struct LyricLine: Identifiable, Equatable {
    let id: Int
    let startTime: Double
    let endTime: Double
    let text: String
    let words: [LyricWord]
}

enum LyricsState: Equatable {
    case idle
    case loading
    case synced([LyricLine])
    case plain([String])
    case unavailable
}
