import AppKit
import AudioToolbox
import Combine
import CoreAudio
import Foundation

enum LunaNotchRepeatMode: Int {
    case off = 0
    case all = 1
    case one = 2

    var iconName: String {
        switch self {
        case .off, .all: return "repeat"
        case .one: return "repeat.1"
        }
    }
}

final class MusicController: ObservableObject {
    @Published private(set) var track: Track = .empty
    @Published private(set) var isPlaying: Bool = false
    @Published private(set) var position: Double = 0
    @Published var lyricsOffset: Double = 0
    @Published private(set) var isShuffled: Bool = false
    @Published private(set) var repeatMode: LunaNotchRepeatMode = .off
    @Published private(set) var isFavorite: Bool = false
    @Published var systemVolume: Float = 0.5
    @Published private(set) var artwork: NSImage?
    @Published private(set) var blurredBackdrop: NSImage?
    @Published private(set) var accentColor: NSColor = NSColor(calibratedRed: 0.72, green: 0.78, blue: 0.96, alpha: 1)

    private let workQueue = DispatchQueue(label: "com.lunanotch.media", qos: .userInitiated)
    private let artQueue = DispatchQueue(label: "com.lunanotch.artwork", qos: .utility)

    private var streamProcess: Process?
    private var streamBuffer = Data()
    private var interpolationTimer: Timer?
    private var tickMode: PositionTickMode = .idle

    private var lastPositionSyncDate: Date = Date()
    private var lastSyncedPosition: Double = 0
    private var postTrackChangeSyncWorkItem: DispatchWorkItem?
    private var perTrackOffsets: [String: Double] = [:]
    private var currentArtworkTask: URLSessionDataTask?
    private var isShuttingDown: Bool = false

    private let artworkCache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 10
        return c
    }()

    private let backdropCache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 10
        return c
    }()

    private let accentCache: NSCache<NSString, NSColor> = {
        let c = NSCache<NSString, NSColor>()
        c.countLimit = 10
        return c
    }()

    private let mediaControlPath: String? = {
        let candidates = [
            "/opt/homebrew/bin/media-control",
            "/usr/local/bin/media-control",
            "/usr/bin/media-control"
        ]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }()

    private struct StreamEnvelope: Decodable {
        let type: String?
        let payload: MediaControlPayload?
    }

    private struct MediaControlPayload: Decodable {
        let title: String?
        let artist: String?
        let album: String?
        let duration: Double?
        let elapsedTime: Double?
        let timestamp: String?
        let playbackRate: Double?
        let playing: Bool?
        let bundleIdentifier: String?
        let artworkData: String?
    }

    private struct PlayerSnapshot {
        let track: Track
        let isPlaying: Bool
        let position: Double
        let bundleID: String?
        let embeddedArtwork: NSImage?
    }

    private static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private static let isoFormatterNoFrac: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    init() {
        setupDistributedNotifications()
        if mediaControlPath != nil {
            // Instant initial snapshot (prioritizing YouTube Music) + live push stream
            refreshDedicatedMusicNow()
            startMediaControlStream()
        } else {
            refreshAppleScriptFallback()
        }
        syncSystemVolume()
    }

    deinit {
        shutdown()
    }

    func shutdown() {
        isShuttingDown = true
        interpolationTimer?.invalidate()
        interpolationTimer = nil
        currentArtworkTask?.cancel()
        DistributedNotificationCenter.default().removeObserver(self)
        if let proc = streamProcess, proc.isRunning {
            proc.terminate()
        }
        streamProcess = nil
    }

    // MARK: - Adaptive Power Management

    func setTickMode(_ mode: PositionTickMode) {
        guard mode != tickMode else { return }
        tickMode = mode
        updateInterpolationTimer()
    }

    private func updateInterpolationTimer() {
        interpolationTimer?.invalidate()
        interpolationTimer = nil

        guard isPlaying, track.duration > 0 else { return }

        let interval: TimeInterval
        switch tickMode {
        case .idle:
            return // 0 Hz when collapsed / idle
        case .coarse:
            interval = 0.25 // 4 Hz for scrubber bar
        case .lyrics:
            interval = 1.0 / 15.0 // 15 Hz for smooth progressive lyrics
        }

        let timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            guard let self, self.isPlaying, self.track.duration > 0 else { return }
            let elapsed = Date().timeIntervalSince(self.lastPositionSyncDate)
            let nextPos = min(self.lastSyncedPosition + elapsed, self.track.duration)
            self.position = nextPos
            // Stop advancing if track hits the end (e.g. offline, unable to load next track)
            if nextPos >= self.track.duration {
                self.isPlaying = false
                self.updateInterpolationTimer()
                return
            }
            // Quietly re-verify playback every 4s while visibly open so offline stalls pause cleanly
            if elapsed >= 4.0 {
                self.lastSyncedPosition = nextPos
                self.lastPositionSyncDate = Date()
                self.resyncPositionQuietly()
            }
        }
        timer.tolerance = interval * 0.2
        interpolationTimer = timer
    }

    // MARK: - Live Push Stream (media-control stream --no-diff)

    private func startMediaControlStream() {
        guard !isShuttingDown, let mc = mediaControlPath else { return }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: mc)
        process.arguments = ["stream", "--no-diff"]

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        streamBuffer.removeAll(keepingCapacity: true)

        outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            self?.workQueue.async {
                self?.consumeStreamChunk(chunk)
            }
        }

        process.terminationHandler = { [weak self] _ in
            outPipe.fileHandleForReading.readabilityHandler = nil
            guard let self, !self.isShuttingDown else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
                self?.startMediaControlStream()
            }
        }

        do {
            try process.run()
            self.streamProcess = process
        } catch {
            self.streamProcess = nil
        }
    }

    private func consumeStreamChunk(_ chunk: Data) {
        streamBuffer.append(chunk)
        let newline = Data([0x0A])

        while let range = streamBuffer.range(of: newline) {
            let lineData = streamBuffer.subdata(in: 0..<range.lowerBound)
            streamBuffer.removeSubrange(0..<range.upperBound)
            guard !lineData.isEmpty else { continue }
            handleStreamLine(lineData)
        }
    }

    private func handleStreamLine(_ lineData: Data) {
        guard let envelope = try? JSONDecoder().decode(StreamEnvelope.self, from: lineData) else {
            return
        }

        guard let payload = envelope.payload else {
            // Stream emitted empty payload; check if YouTube Music is still active in background
            refreshDedicatedMusicNow()
            return
        }

        guard let snap = snapshot(from: payload, fallbackBundleID: nil) else {
            refreshDedicatedMusicNow()
            return
        }

        // If the streamed event is from a dedicated music app (YouTube Music, Spotify, Apple Music), apply IMMEDIATELY (~15ms)
        let isDedicated = snap.track.source == .youtubeMusic
            || snap.track.source == .spotify
            || snap.track.source == .appleMusic

        if isDedicated {
            DispatchQueue.main.async { [weak self] in
                self?.applySnapshot(snap)
            }
            return
        }

        // Generic browser/system media event: check if YouTube Music is actively playing so random browser tabs don't hijack
        if let mc = mediaControlPath,
           let dedicated = fetchDedicatedMusicSnapshot(executable: mc, includeArtwork: false),
           dedicated.isPlaying {
            let finalSnap: PlayerSnapshot
            if dedicated.track.id != track.id,
               let withArt = fetchMediaControlSnapshot(executable: mc, bundleID: dedicated.bundleID, includeArtwork: true) {
                finalSnap = withArt
            } else {
                finalSnap = dedicated
            }
            DispatchQueue.main.async { [weak self] in
                self?.applySnapshot(finalSnap)
            }
            return
        }

        DispatchQueue.main.async { [weak self] in
            self?.applySnapshot(snap)
        }
    }

    private func refreshDedicatedMusicNow() {
        guard let mc = mediaControlPath else { return }
        workQueue.async { [weak self] in
            guard let self else { return }
            if let dedicated = self.fetchDedicatedMusicSnapshot(executable: mc, includeArtwork: true) {
                DispatchQueue.main.async { self.applySnapshot(dedicated) }
            } else if let generic = self.fetchMediaControlSnapshot(executable: mc, bundleID: nil, includeArtwork: true) {
                DispatchQueue.main.async { self.applySnapshot(generic) }
            }
        }
    }

    func nudgeLyricsOffset(by delta: Double) {
        let updated = max(-10.0, min(10.0, (lyricsOffset + delta)))
        lyricsOffset = (updated * 10).rounded() / 10.0
        if track.source != .none {
            perTrackOffsets[track.id] = lyricsOffset
        }
    }

    // MARK: - Playback Controls

    func togglePlayPause() {
        isPlaying.toggle()
        lastSyncedPosition = position
        lastPositionSyncDate = Date()
        updateInterpolationTimer()

        if let mc = mediaControlPath {
            runProcessAsync(executable: mc, arguments: ["toggle-play-pause"]) { _ in }
            return
        }

        let script: String
        switch activeAppleScriptSource() {
        case .spotify: script = #"tell application "Spotify" to playpause"#
        case .appleMusic: script = #"tell application "Music" to playpause"#
        default: return
        }
        runAppleScriptAsync(script) { _ in }
    }

    func nextTrack() {
        if let mc = mediaControlPath {
            runProcessAsync(executable: mc, arguments: ["next-track"]) { _ in }
            return
        }

        let script: String
        switch activeAppleScriptSource() {
        case .spotify: script = #"tell application "Spotify" to next track"#
        case .appleMusic: script = #"tell application "Music" to next track"#
        default: return
        }
        runAppleScriptAsync(script) { _ in }
    }

    func previousTrack() {
        if let mc = mediaControlPath {
            runProcessAsync(executable: mc, arguments: ["previous-track"]) { _ in }
            return
        }

        let script: String
        switch activeAppleScriptSource() {
        case .spotify: script = #"tell application "Spotify" to previous track"#
        case .appleMusic: script = #"tell application "Music" to previous track"#
        default: return
        }
        runAppleScriptAsync(script) { _ in }
    }

    func seek(to seconds: Double) {
        let clamped = max(0, min(seconds, max(track.duration, 1)))
        position = clamped
        lastSyncedPosition = clamped
        lastPositionSyncDate = Date()

        if let mc = mediaControlPath {
            runProcessAsync(executable: mc, arguments: ["seek", String(format: "%.2f", clamped)]) { _ in }
            return
        }

        let script: String
        switch activeAppleScriptSource() {
        case .spotify:
            script = String(format: #"tell application "Spotify" to set player position to %.2f"#, clamped)
        case .appleMusic:
            script = String(format: #"tell application "Music" to set player position to %.2f"#, clamped)
        default:
            return
        }
        runAppleScriptAsync(script) { _ in }
    }

    func toggleShuffle() {
        isShuffled.toggle()
        let next = isShuffled
        let script: String
        switch activeAppleScriptSource() {
        case .spotify:
            script = #"tell application "Spotify" to set shuffling to \#(next ? "true" : "false")"#
        case .appleMusic:
            script = #"tell application "Music" to set shuffle enabled to \#(next ? "true" : "false")"#
        default:
            return
        }
        runAppleScriptAsync(script) { _ in }
    }

    func cycleRepeat() {
        let nextVal = (repeatMode.rawValue + 1) % 3
        repeatMode = LunaNotchRepeatMode(rawValue: nextVal) ?? .off
        let mode = repeatMode
        let script: String
        switch activeAppleScriptSource() {
        case .spotify:
            script = #"tell application "Spotify" to set repeating to \#(mode != .off ? "true" : "false")"#
        case .appleMusic:
            let appleVal = mode == .off ? "off" : (mode == .one ? "one" : "all")
            script = #"tell application "Music" to set song repeat to \#(appleVal)"#
        default:
            return
        }
        runAppleScriptAsync(script) { _ in }
    }

    func toggleFavorite() {
        isFavorite.toggle()
        let fav = isFavorite
        if activeAppleScriptSource() == .appleMusic {
            let script = #"tell application "Music" to set favorited of current track to \#(fav ? "true" : "false")"#
            runAppleScriptAsync(script) { _ in }
        }
    }

    func syncSystemVolume() {
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &deviceID) == noErr,
              deviceID != 0 else { return }

        var vol: Float32 = 0.5
        var vSize = UInt32(MemoryLayout<Float32>.size)
        var vAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectGetPropertyData(deviceID, &vAddr, 0, nil, &vSize, &vol) == noErr {
            DispatchQueue.main.async { self.systemVolume = vol }
        }
    }

    func setSystemVolume(_ value: Float) {
        let clamped = min(max(value, 0.0), 1.0)
        systemVolume = clamped
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &deviceID) == noErr,
              deviceID != 0 else { return }

        var mutableVol = clamped
        let vSize = UInt32(MemoryLayout<Float32>.size)
        var vAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectSetPropertyData(deviceID, &vAddr, 0, nil, vSize, &mutableVol)
    }

    // MARK: - Notifications (Fallback for Spotify/Apple Music)

    private func setupDistributedNotifications() {
        let center = DistributedNotificationCenter.default()
        center.addObserver(
            self,
            selector: #selector(handlePlayerNotification),
            name: NSNotification.Name("com.spotify.client.PlaybackStateChanged"),
            object: nil
        )
        center.addObserver(
            self,
            selector: #selector(handlePlayerNotification),
            name: NSNotification.Name("com.apple.Music.playerInfo"),
            object: nil
        )
    }

    @objc private func handlePlayerNotification() {
        if mediaControlPath == nil {
            refreshAppleScriptFallback()
        }
    }

    private func applySnapshot(_ snapshot: PlayerSnapshot?) {
        guard let snapshot else {
            if track != .empty {
                track = .empty
                isPlaying = false
                position = 0
                artwork = nil
                blurredBackdrop = nil
                updateInterpolationTimer()
            }
            return
        }

        let trackChanged = snapshot.track.id != track.id
        let playingChanged = snapshot.isPlaying != isPlaying

        if trackChanged {
            track = snapshot.track
            lyricsOffset = perTrackOffsets[snapshot.track.id] ?? 0
            position = snapshot.position
            lastSyncedPosition = snapshot.position
            lastPositionSyncDate = Date()
            applyArtworkForTrack(snapshot.track, embedded: snapshot.embeddedArtwork)

            // Re-sync exact position 1.2s after track start to absorb YouTube Music's initial buffer lag
            postTrackChangeSyncWorkItem?.cancel()
            let syncItem = DispatchWorkItem { [weak self] in
                self?.resyncPositionQuietly()
            }
            postTrackChangeSyncWorkItem = syncItem
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: syncItem)
        } else {
            if artwork == nil, let embedded = snapshot.embeddedArtwork {
                applyArtworkForTrack(snapshot.track, embedded: embedded)
            }

            let drift = abs(snapshot.position - position)
            if drift > 0.25 || playingChanged {
                position = snapshot.position
                lastSyncedPosition = snapshot.position
                lastPositionSyncDate = Date()
            }
        }

        if playingChanged || trackChanged {
            isPlaying = snapshot.isPlaying
            updateInterpolationTimer()
        }
    }

    private func resyncPositionQuietly() {
        guard let mc = mediaControlPath else { return }
        workQueue.async { [weak self] in
            guard let self else { return }
            if let snap = self.fetchDedicatedMusicSnapshot(executable: mc, includeArtwork: false)
                ?? self.fetchMediaControlSnapshot(executable: mc, bundleID: nil, includeArtwork: false) {
                DispatchQueue.main.async {
                    guard snap.track.id == self.track.id else { return }
                    let playingChanged = (snap.isPlaying != self.isPlaying)
                    self.position = snap.position
                    self.lastSyncedPosition = snap.position
                    self.lastPositionSyncDate = Date()
                    self.isPlaying = snap.isPlaying
                    if playingChanged {
                        self.updateInterpolationTimer()
                    }
                }
            }
        }
    }

    // MARK: - Dedicated Music Query Helpers

    private func fetchDedicatedMusicSnapshot(executable: String, includeArtwork: Bool) -> PlayerSnapshot? {
        let runningApps = NSWorkspace.shared.runningApplications
        var musicBundleIDs: [String] = []
        for app in runningApps {
            guard let bid = app.bundleIdentifier else { continue }
            let lowerBID = bid.lowercased()
            let lowerName = (app.localizedName ?? "").lowercased()
            if lowerBID.contains("cinhimbnkkaeohfgghhklpknlkffjgod")
                || lowerBID.contains("youtube-music")
                || lowerName == "youtube music" {
                musicBundleIDs.insert(bid, at: 0)
            } else if lowerBID == "com.spotify.client" || lowerBID == "com.apple.music" {
                musicBundleIDs.append(bid)
            }
        }

        var pausedFallback: PlayerSnapshot?
        for bid in musicBundleIDs {
            if let snap = fetchMediaControlSnapshot(executable: executable, bundleID: bid, includeArtwork: includeArtwork) {
                if snap.isPlaying { return snap }
                if pausedFallback == nil { pausedFallback = snap }
            }
        }
        return pausedFallback
    }

    private func fetchMediaControlSnapshot(executable: String, bundleID: String?, includeArtwork: Bool) -> PlayerSnapshot? {
        var args = ["get"]
        if let bundleID {
            args.append("--bundle-id=\(bundleID)")
        }
        if !includeArtwork {
            args.append("--no-artwork")
        }

        guard let data = runProcessSync(executable: executable, arguments: args),
              !data.isEmpty,
              let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              text != "null", text != "[]" else {
            return nil
        }

        let payload: MediaControlPayload
        if bundleID != nil {
            guard let list = try? JSONDecoder().decode([MediaControlPayload].self, from: data),
                  let first = list.first(where: { !($0.title ?? "").isEmpty }) else {
                return nil
            }
            payload = first
        } else {
            guard let single = try? JSONDecoder().decode(MediaControlPayload.self, from: data) else {
                return nil
            }
            payload = single
        }

        return snapshot(from: payload, fallbackBundleID: bundleID)
    }

    private func snapshot(from payload: MediaControlPayload, fallbackBundleID: String?) -> PlayerSnapshot? {
        let title = (payload.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }

        let artist = (payload.artist ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let album = (payload.album ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let duration = payload.duration ?? 0
        let rawPlaying = payload.playing ?? ((payload.playbackRate ?? 0) > 0)
        let rate = payload.playbackRate ?? (rawPlaying ? 1.0 : 0.0)
        // Treat playbackRate == 0 (e.g. offline buffering/stalled stream) as not playing
        let playing = rawPlaying && (rate > 0.001)

        var currentPos = payload.elapsedTime ?? 0
        if playing, rate > 0, let ts = payload.timestamp {
            let parsedDate = Self.isoFormatter.date(from: ts) ?? Self.isoFormatterNoFrac.date(from: ts)
            if let parsedDate {
                currentPos += max(0, Date().timeIntervalSince(parsedDate)) * rate
            }
        }
        if duration > 0 {
            currentPos = min(max(currentPos, 0), duration)
        }

        let effectiveBundle = payload.bundleIdentifier ?? fallbackBundleID
        let bundleLower = (effectiveBundle ?? "").lowercased()
        let source: MusicSource
        if bundleLower.contains("spotify") {
            source = .spotify
        } else if bundleLower == "com.apple.music" {
            source = .appleMusic
        } else if bundleLower.contains("cinhimbnkkaeohfgghhklpknlkffjgod") || bundleLower.contains("youtube") {
            source = .youtubeMusic
        } else {
            source = .systemMedia
        }

        var embeddedArt: NSImage?
        if let b64 = payload.artworkData, !b64.isEmpty,
           let imgData = Data(base64Encoded: b64, options: .ignoreUnknownCharacters),
           let img = NSImage(data: imgData) {
            embeddedArt = img
        }

        let trackID = "mc:\(title.lowercased())|\(artist.lowercased())|\(Int(duration))"
        let track = Track(
            id: trackID,
            title: title,
            artist: artist.isEmpty ? source.rawValue : artist,
            album: album,
            duration: duration,
            source: source,
            artworkURL: nil
        )
        return PlayerSnapshot(
            track: track,
            isPlaying: playing,
            position: currentPos,
            bundleID: effectiveBundle,
            embeddedArtwork: embeddedArt
        )
    }

    // MARK: - AppleScript Fallback (only when media-control isn't installed)

    private func activeAppleScriptSource() -> MusicSource {
        if track.source == .spotify || track.source == .appleMusic { return track.source }
        let running = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier })
        if running.contains("com.spotify.client") { return .spotify }
        if running.contains("com.apple.Music") { return .appleMusic }
        return .none
    }

    private func refreshAppleScriptFallback() {
        workQueue.async { [weak self] in
            guard let self else { return }
            let running = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier })
            var chosen: PlayerSnapshot?
            if running.contains("com.spotify.client") {
                chosen = self.fetchSpotifySnapshot()
            }
            if chosen == nil && running.contains("com.apple.Music") {
                chosen = self.fetchAppleMusicSnapshot()
            }
            DispatchQueue.main.async { self.applySnapshot(chosen) }
        }
    }

    private func fetchSpotifySnapshot() -> PlayerSnapshot? {
        let script = """
        tell application "Spotify"
            if player state is stopped then return "STOPPED"
            set pState to (player state as string)
            set pPos to (player position as string)
            set tId to (id of current track as string)
            set tName to (name of current track as string)
            set tArtist to (artist of current track as string)
            set tAlbum to (album of current track as string)
            set tDur to ((duration of current track) / 1000 as string)
            set tArt to (artwork url of current track as string)
            return pState & "|||" & pPos & "|||" & tId & "|||" & tName & "|||" & tArtist & "|||" & tAlbum & "|||" & tDur & "|||" & tArt
        end tell
        """
        guard let output = runAppleScriptSync(script), output != "STOPPED" else { return nil }
        let parts = output.components(separatedBy: "|||")
        guard parts.count >= 8 else { return nil }
        let track = Track(
            id: "spotify:\(parts[2])",
            title: parts[3],
            artist: parts[4],
            album: parts[5],
            duration: Double(parts[6].replacingOccurrences(of: ",", with: ".")) ?? 0,
            source: .spotify,
            artworkURL: URL(string: parts[7])
        )
        guard !track.title.isEmpty else { return nil }
        return PlayerSnapshot(
            track: track,
            isPlaying: parts[0].lowercased() == "playing",
            position: Double(parts[1].replacingOccurrences(of: ",", with: ".")) ?? 0,
            bundleID: "com.spotify.client",
            embeddedArtwork: nil
        )
    }

    private func fetchAppleMusicSnapshot() -> PlayerSnapshot? {
        let script = """
        tell application "Music"
            if player state is stopped then return "STOPPED"
            set pState to (player state as string)
            set pPos to (player position as string)
            set tId to (persistent ID of current track as string)
            set tName to (name of current track as string)
            set tArtist to (artist of current track as string)
            set tAlbum to (album of current track as string)
            set tDur to (duration of current track as string)
            return pState & "|||" & pPos & "|||" & tId & "|||" & tName & "|||" & tArtist & "|||" & tAlbum & "|||" & tDur
        end tell
        """
        guard let output = runAppleScriptSync(script), output != "STOPPED" else { return nil }
        let parts = output.components(separatedBy: "|||")
        guard parts.count >= 7 else { return nil }
        let track = Track(
            id: "music:\(parts[2])",
            title: parts[3],
            artist: parts[4],
            album: parts[5],
            duration: Double(parts[6].replacingOccurrences(of: ",", with: ".")) ?? 0,
            source: .appleMusic,
            artworkURL: nil
        )
        guard !track.title.isEmpty else { return nil }
        return PlayerSnapshot(
            track: track,
            isPlaying: parts[0].lowercased() == "playing",
            position: Double(parts[1].replacingOccurrences(of: ",", with: ".")) ?? 0,
            bundleID: "com.apple.Music",
            embeddedArtwork: nil
        )
    }

    // MARK: - Process Helpers

    private func runProcessSync(executable: String, arguments: [String]) -> Data? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe
        do {
            try process.run()
            let data = outPipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return nil }
            return data
        } catch {
            return nil
        }
    }

    private func runProcessAsync(executable: String, arguments: [String], completion: @escaping (Data?) -> Void) {
        workQueue.async { [weak self] in
            completion(self?.runProcessSync(executable: executable, arguments: arguments))
        }
    }

    private func runAppleScriptSync(_ source: String) -> String? {
        guard let data = runProcessSync(executable: "/usr/bin/osascript", arguments: ["-e", source]) else { return nil }
        return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func runAppleScriptAsync(_ source: String, completion: @escaping (String?) -> Void) {
        workQueue.async { [weak self] in
            completion(self?.runAppleScriptSync(source))
        }
    }

    // MARK: - Artwork & GPU Pre-Blur Pipeline

    private func applyArtworkForTrack(_ track: Track, embedded: NSImage?) {
        currentArtworkTask?.cancel()

        let key = track.id as NSString
        if let cachedArt = artworkCache.object(forKey: key),
           let cachedBackdrop = backdropCache.object(forKey: key) {
            self.artwork = cachedArt
            self.blurredBackdrop = cachedBackdrop
            if let cachedAccent = accentCache.object(forKey: key) {
                self.accentColor = cachedAccent
            }
            return
        }

        if let embedded {
            commitArtwork(embedded, for: track.id)
            let w = embedded.size.width
            let h = embedded.size.height
            let maxDim = max(w, h)
            let aspectRatio = min(w, h) / max(maxDim, 1)
            // Only try upgrading via iTunes when the embedded art is genuinely low-res OR a cropped widescreen
            // video frame, AND we have a real artist/title to validate against.
            let needsUpgrade = (maxDim < 500) || (aspectRatio < 0.85)
            if needsUpgrade && !track.title.isEmpty && track.artist != track.source.rawValue {
                fetchITunesArtwork(for: track, hasEmbeddedFallback: true)
            }
            return
        }

        if let url = track.artworkURL {
            downloadArtwork(from: url, cacheKey: track.id)
        } else {
            fetchITunesArtwork(for: track, hasEmbeddedFallback: false)
        }
    }

    private func commitArtwork(_ image: NSImage, for trackID: String) {
        let key = trackID as NSString
        artworkCache.setObject(image, forKey: key)

        if self.track.id == trackID {
            self.artwork = image
        }

        artQueue.async { [weak self] in
            guard let self else { return }
            let processed = ArtworkProcessor.process(image)
            self.backdropCache.setObject(processed.blurredBackdrop, forKey: key)
            self.accentCache.setObject(processed.accentColor, forKey: key)

            DispatchQueue.main.async {
                guard self.track.id == trackID else { return }
                self.blurredBackdrop = processed.blurredBackdrop
                self.accentColor = processed.accentColor
            }
        }
    }

    // MARK: - Strict Music-Video-Safe iTunes Artwork Matching

    private struct ITunesSearchResponse: Decodable {
        let results: [ITunesTrackResult]
    }

    private struct ITunesTrackResult: Decodable {
        let trackName: String?
        let artistName: String?
        let trackTimeMillis: Double?
        let artworkUrl100: String?
    }

    private func fetchITunesArtwork(for track: Track, hasEmbeddedFallback: Bool) {
        let (cleanArtist, cleanTitle) = cleanedArtistAndTitle(artist: track.artist, title: track.title)
        guard !cleanTitle.isEmpty else { return }

        let term = cleanArtist.isEmpty ? cleanTitle : "\(cleanArtist) \(cleanTitle)"
        guard let encoded = term.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: "https://itunes.apple.com/search?term=\(encoded)&entity=song&limit=6") else {
            return
        }

        let targetTitleNorm = normalizeForMatch(cleanTitle)
        let targetArtistNorm = normalizeForMatch(cleanArtist)
        let targetDuration = track.duration

        currentArtworkTask = URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let self, let data,
                  let decoded = try? JSONDecoder().decode(ITunesSearchResponse.self, from: data) else {
                return
            }

            var bestURL: URL?
            var bestScore: Double = 0

            for item in decoded.results {
                guard let rawTitle = item.trackName,
                      let rawArtist = item.artistName,
                      let art100 = item.artworkUrl100 else { continue }

                let candTitleNorm = self.normalizeForMatch(self.stripVideoNoise(rawTitle))
                let candArtistNorm = self.normalizeForMatch(rawArtist)

                let titleScore = self.tokenSimilarity(targetTitleNorm, candTitleNorm)
                guard titleScore >= 0.60 else { continue }

                let artistScore: Double
                if targetArtistNorm.isEmpty {
                    artistScore = 0.5
                } else if candArtistNorm.contains(targetArtistNorm) || targetArtistNorm.contains(candArtistNorm) {
                    artistScore = 1.0
                } else {
                    artistScore = self.tokenSimilarity(targetArtistNorm, candArtistNorm)
                }

                // When we already have real embedded artwork from YouTube/YouTube Music, require a strict
                // artist match too so we NEVER overwrite a music video with an unrelated cover/song.
                if hasEmbeddedFallback && artistScore < 0.50 {
                    continue
                }

                var durationBonus: Double = 0
                if targetDuration > 15, let ms = item.trackTimeMillis, ms > 0 {
                    let diff = abs((ms / 1000.0) - targetDuration)
                    if diff <= 8 {
                        durationBonus = 0.35
                    } else if diff <= 35 {
                        // Music videos often include 10–35s cinematic intros/outros
                        durationBonus = 0.15
                    } else if hasEmbeddedFallback && diff > 75 {
                        continue
                    }
                }

                let total = (titleScore * 1.4) + (artistScore * 1.2) + durationBonus
                if total > bestScore {
                    let highRes = art100.replacingOccurrences(of: "100x100bb", with: "1000x1000bb")
                    if let parsed = URL(string: highRes) {
                        bestScore = total
                        bestURL = parsed
                    }
                }
            }

            // Only commit if we found a confident match
            let minimumScore = hasEmbeddedFallback ? 1.85 : 1.15
            guard bestScore >= minimumScore, let chosenURL = bestURL else { return }
            self.downloadArtwork(from: chosenURL, cacheKey: track.id)
        }
        currentArtworkTask?.resume()
    }

    /// Cleans YouTube / music video titles & channel names into pure `(artist, title)`.
    private func cleanedArtistAndTitle(artist: String, title: String) -> (String, String) {
        var cleanedArtist = artist
            .replacingOccurrences(of: " - Topic", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: "VEVO", with: "", options: .caseInsensitive)
            .replacingOccurrences(of: " Official", with: "", options: .caseInsensitive)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        var cleanedTitle = stripVideoNoise(title)

        // Handle YouTube music videos formatted as "Artist - Song Title (Official Music Video)"
        if let dashRange = cleanedTitle.range(of: " - ") {
            let left = String(cleanedTitle[..<dashRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            let right = String(cleanedTitle[dashRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !left.isEmpty && !right.isEmpty {
                let leftNorm = normalizeForMatch(left)
                let artistNorm = normalizeForMatch(cleanedArtist)
                // If artist is empty, generic, or matches the left side, split into (artist, title)
                if artistNorm.isEmpty || leftNorm.contains(artistNorm) || artistNorm.contains(leftNorm) || cleanedArtist.lowercased().contains("music") {
                    cleanedArtist = left
                    cleanedTitle = right
                }
            }
        }

        // Keep primary artist if multiple artists are joined by comma, &, or x
        if let primary = cleanedArtist.components(separatedBy: CharacterSet(charactersIn: ",&")).first {
            cleanedArtist = primary.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        return (cleanedArtist, cleanedTitle)
    }

    private func stripVideoNoise(_ raw: String) -> String {
        var s = raw
        // Remove bracketed/parenthetical music-video suffixes like (Official Music Video), [4K], (Lyrics), (feat. ...)
        let patterns = [
            #"\s*[\(\[](?:official|music|lyric|lyrics|audio|video|visualizer|visualiser|hd|4k|uhd|remaster|remastered|live|explicit|clean|mv|m/v|feat\.?|ft\.?|prod\.?)[^\)\]]*[\)\]]"#,
            #"\s+(?:feat\.?|ft\.?)\s+.*$"#,
            #"\s*\|\s*.*$"#
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                let range = NSRange(s.startIndex..., in: s)
                s = regex.stringByReplacingMatches(in: s, options: [], range: range, withTemplate: "")
            }
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func normalizeForMatch(_ s: String) -> String {
        let folded = s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        let allowed = folded.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
        return String(allowed)
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }

    private func tokenSimilarity(_ a: String, _ b: String) -> Double {
        if a.isEmpty || b.isEmpty { return 0 }
        if a == b { return 1.0 }
        let setA = Set(a.split(separator: " "))
        let setB = Set(b.split(separator: " "))
        guard !setA.isEmpty && !setB.isEmpty else { return 0 }
        let intersection = Double(setA.intersection(setB).count)
        let denom = Double(min(setA.count, setB.count))
        let overlap = intersection / denom
        let jaccard = intersection / Double(setA.union(setB).count)
        return (overlap * 0.65) + (jaccard * 0.35)
    }

    private func downloadArtwork(from url: URL, cacheKey: String) {
        currentArtworkTask = URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let self, let data, let img = NSImage(data: data) else { return }
            DispatchQueue.main.async {
                self.commitArtwork(img, for: cacheKey)
            }
        }
        currentArtworkTask?.resume()
    }
}
