import AppKit
import Combine
import Foundation
import ScreenSaver
import SwiftUI

private struct SharedExportedLyricLine: Decodable {
    let startTime: Double
    let endTime: Double
    let text: String
}

private struct SharedExportedState: Decodable {
    let trackID: String
    let title: String
    let artist: String
    let duration: Double
    let position: Double
    let positionTimestamp: Double
    let isPlaying: Bool
    let lyricsOffset: Double
    let lyrics: [SharedExportedLyricLine]
}

final class SaverLiveModel: ObservableObject {
    @Published var trackID: String = "empty"
    @Published var title: String = ""
    @Published var artist: String = ""
    @Published var duration: Double = 0
    @Published var position: Double = 0
    @Published var isPlaying: Bool = false
    @Published var lyricsOffset: Double = 0
    @Published var lyricsState: LyricsState = .idle
    @Published var artwork: NSImage?
    @Published var blurredBackdrop: NSImage?

    private let sharedDir = URL(fileURLWithPath: "/Users/Shared/AuraNotch", isDirectory: true)
    private var lastStateModDate: Date?
    private var lastArtModDate: Date?
    private var lastBgModDate: Date?
    private var basePosition: Double = 0
    private var baseTimestamp: TimeInterval = Date().timeIntervalSince1970

    private var fileTimer: Timer?
    private var tickTimer: Timer?

    var hasTrack: Bool { !title.isEmpty && trackID != "empty" }

    func start() {
        reloadFromDisk(force: true)

        fileTimer?.invalidate()
        let ft = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.reloadFromDisk(force: false)
        }
        ft.tolerance = 0.25
        fileTimer = ft

        updateTickTimer()
    }

    func stop() {
        fileTimer?.invalidate()
        fileTimer = nil
        tickTimer?.invalidate()
        tickTimer = nil
    }

    private func updateTickTimer() {
        tickTimer?.invalidate()
        tickTimer = nil
        guard isPlaying, duration > 0 else { return }

        let tt = Timer.scheduledTimer(withTimeInterval: 1.0 / 15.0, repeats: true) { [weak self] _ in
            guard let self, self.isPlaying, self.duration > 0 else { return }
            let elapsed = max(0, Date().timeIntervalSince1970 - self.baseTimestamp)
            self.position = min(self.basePosition + elapsed, self.duration)
        }
        tt.tolerance = 0.02
        tickTimer = tt
    }

    private func reloadFromDisk(force: Bool) {
        let stateURL = sharedDir.appendingPathComponent("state.json")
        let artURL = sharedDir.appendingPathComponent("artwork.png")
        let bgURL = sharedDir.appendingPathComponent("backdrop.png")

        let fm = FileManager.default

        if let attrs = try? fm.attributesOfItem(atPath: stateURL.path),
           let modDate = attrs[.modificationDate] as? Date,
           force || modDate != lastStateModDate {
            lastStateModDate = modDate
            if let data = try? Data(contentsOf: stateURL),
               let decoded = try? JSONDecoder().decode(SharedExportedState.self, from: data) {
                apply(decoded)
            }
        }

        if let attrs = try? fm.attributesOfItem(atPath: artURL.path),
           let modDate = attrs[.modificationDate] as? Date,
           force || modDate != lastArtModDate {
            lastArtModDate = modDate
            if let img = NSImage(contentsOf: artURL) {
                artwork = img
            }
        }

        if let attrs = try? fm.attributesOfItem(atPath: bgURL.path),
           let modDate = attrs[.modificationDate] as? Date,
           force || modDate != lastBgModDate {
            lastBgModDate = modDate
            if let img = NSImage(contentsOf: bgURL) {
                blurredBackdrop = img
            }
        }
    }

    private func apply(_ s: SharedExportedState) {
        trackID = s.trackID
        title = s.title
        artist = s.artist
        duration = s.duration
        lyricsOffset = s.lyricsOffset
        basePosition = s.position
        baseTimestamp = s.positionTimestamp

        let now = Date().timeIntervalSince1970
        if s.isPlaying && s.duration > 0 {
            position = min(s.position + max(0, now - s.positionTimestamp), s.duration)
        } else {
            position = s.position
        }

        if !s.lyrics.isEmpty {
            let built: [LyricLine] = s.lyrics.enumerated().map { idx, item in
                let activeSpan = min(max(item.endTime - item.startTime, 0.8), 7.5)
                let words = Self.buildWords(text: item.text, start: item.startTime, end: item.startTime + activeSpan)
                return LyricLine(id: idx, startTime: item.startTime, endTime: item.endTime, text: item.text, words: words)
            }
            lyricsState = .synced(built)
        } else {
            lyricsState = .unavailable
        }

        let playingChanged = (isPlaying != s.isPlaying)
        isPlaying = s.isPlaying
        if playingChanged || tickTimer == nil {
            updateTickTimer()
        }
    }

    private static func buildWords(text: String, start: Double, end: Double) -> [LyricWord] {
        let tokens = text.split(separator: " ").map(String.init)
        guard !tokens.isEmpty else { return [] }
        let usable = max((end - start) * 0.90, 0.4)
        let weights = tokens.map { Double(max($0.count, 2)) }
        let total = weights.reduce(0, +)
        var cursor = start
        return tokens.enumerated().map { idx, tok in
            let slice = usable * (weights[idx] / total)
            let w = LyricWord(id: idx, text: tok, startTime: cursor, endTime: cursor + slice)
            cursor += slice
            return w
        }
    }
}

private struct AuraNotchScreenSaverRootView: View {
    @ObservedObject var model: SaverLiveModel
    let isPreview: Bool

    var body: some View {
        GeometryReader { geo in
            let isCompact = isPreview || geo.size.height < 780
            let hasSyncedLyrics: Bool = {
                if case .synced(let lines) = model.lyricsState, !lines.isEmpty { return true }
                return false
            }()

            ZStack {
                AmbientBackdropView(
                    blurredBackdrop: model.blurredBackdrop,
                    trackID: model.trackID
                )

                if isPreview {
                    // Clean scaled preview inside System Settings thumbnail
                    VStack(spacing: 8) {
                        SerifClockView(compact: true)
                            .scaleEffect(0.52)
                        if model.hasTrack, let art = model.artwork {
                            Image(nsImage: art)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                                .frame(width: 54, height: 54)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .shadow(color: .black.opacity(0.4), radius: 10, y: 4)
                        }
                    }
                } else {
                    VStack(spacing: 0) {
                        SerifClockView(compact: isCompact)
                            .padding(.top, isCompact ? 56 : 74)
                            .padding(.bottom, isCompact ? 22 : 34)

                        if model.hasTrack {
                            if hasSyncedLyrics {
                                splitLyricsBody(in: geo.size, isCompact: isCompact)
                            } else {
                                centeredMusicBody(in: geo.size, isCompact: isCompact)
                            }
                        } else {
                            Spacer()
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea()
    }

    private func splitLyricsBody(in size: CGSize, isCompact: Bool) -> some View {
        let artSize = min(max(min(size.width * 0.27, size.height * 0.43), 230), 410)
        let hPad = max(size.width * 0.065, 48)
        let gap = max(size.width * 0.055, 42)

        return HStack(alignment: .center, spacing: gap) {
            VStack(spacing: 18) {
                artworkCard(size: artSize, cornerRadius: 18)
                frostedMetaCard(width: artSize)
            }
            .padding(.bottom, isCompact ? 24 : 42)

            SyncedLyricsView(
                state: model.lyricsState,
                currentTime: model.position + model.lyricsOffset,
                onSeek: { _ in }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.bottom, isCompact ? 20 : 34)
        }
        .padding(.horizontal, hPad)
    }

    private func centeredMusicBody(in size: CGSize, isCompact: Bool) -> some View {
        let artSize = min(max(min(size.width * 0.30, size.height * 0.44), 240), 440)

        return VStack(spacing: isCompact ? 22 : 28) {
            Spacer(minLength: 4)
            artworkCard(size: artSize, cornerRadius: 20)
            VStack(spacing: 14) {
                VStack(spacing: 5) {
                    Text(model.title)
                        .font(.system(size: isCompact ? 21 : 24, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.95))
                        .lineLimit(1)
                    Text(model.artist)
                        .font(.system(size: isCompact ? 15 : 17, weight: .regular))
                        .foregroundStyle(.white.opacity(0.65))
                        .lineLimit(1)
                }
                progressBar(width: artSize)
            }
            .frame(width: artSize)
            Spacer(minLength: isCompact ? 24 : 44)
        }
    }

    private func artworkCard(size: CGFloat, cornerRadius: CGFloat) -> some View {
        ZStack {
            if let img = model.artwork {
                Image(nsImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            } else {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(.white.opacity(0.08))
                    .frame(width: size, height: size)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(.white.opacity(0.12), lineWidth: 0.75)
        )
        .shadow(color: .black.opacity(0.42), radius: 34, x: 0, y: 18)
    }

    private func frostedMetaCard(width: CGFloat) -> some View {
        VStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(model.title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.95))
                    .lineLimit(1)
                Text(model.artist)
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(.white.opacity(0.64))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            progressBar(width: width - 32)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 16)
        .frame(width: width)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.black.opacity(0.30))
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(.white.opacity(0.12), lineWidth: 1)
        )
    }

    private func progressBar(width: CGFloat) -> some View {
        let dur = max(model.duration, 1)
        let progress = min(max(model.position / dur, 0), 1)
        let remaining = max(dur - model.position, 0)

        return VStack(spacing: 6) {
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(.white.opacity(0.22))
                    .frame(width: width, height: 4)
                Capsule()
                    .fill(.white.opacity(0.88))
                    .frame(width: max(width * progress, 0), height: 4)
            }

            if model.duration > 0 {
                HStack {
                    Text(formatTime(model.position))
                    Spacer()
                    Text("-\(formatTime(remaining))")
                }
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.55))
                .frame(width: width)
            }
        }
    }

    private func formatTime(_ seconds: Double) -> String {
        let total = max(Int(seconds.rounded(.down)), 0)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

@objc(AuraNotchScreenSaverView)
final class AuraNotchScreenSaverView: ScreenSaverView {
    private let model = SaverLiveModel()
    private var hostingView: NSHostingView<AuraNotchScreenSaverRootView>?

    override init?(frame: NSRect, isPreview: Bool) {
        super.init(frame: frame, isPreview: isPreview)
        animationTimeInterval = 1.0 / 30.0
        setupHosting(isPreview: isPreview)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        animationTimeInterval = 1.0 / 30.0
        setupHosting(isPreview: false)
    }

    private func setupHosting(isPreview: Bool) {
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor

        let root = AuraNotchScreenSaverRootView(model: model, isPreview: isPreview)
        let hosting = NSHostingView(rootView: root)
        hosting.frame = bounds
        hosting.autoresizingMask = [.width, .height]
        addSubview(hosting)
        self.hostingView = hosting
    }

    override func startAnimation() {
        super.startAnimation()
        model.start()
    }

    override func stopAnimation() {
        model.stop()
        super.stopAnimation()
    }

    override var hasConfigureSheet: Bool { false }
    override var configureSheet: NSWindow? { nil }
}
