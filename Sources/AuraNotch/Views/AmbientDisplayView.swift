import AppKit
import SwiftUI

final class AmbientInteractionState: ObservableObject {
    @Published var showHUD: Bool = false
    @Published var isScrubbing: Bool = false
    @Published var scrubPosition: Double = 0
    private var hudHideWorkItem: DispatchWorkItem?
    private var cursorHidden: Bool = false

    func revealHUDTemporarily() {
        hudHideWorkItem?.cancel()
        if cursorHidden {
            NSCursor.unhide()
            cursorHidden = false
        }
        if !showHUD {
            showHUD = true
        }
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.showHUD = false
            if !self.cursorHidden {
                NSCursor.hide()
                self.cursorHidden = true
            }
        }
        hudHideWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6, execute: item)
    }

    func restoreCursor() {
        hudHideWorkItem?.cancel()
        if cursorHidden {
            NSCursor.unhide()
            cursorHidden = false
        }
    }
}

struct AmbientDisplayView: View {
    @ObservedObject var music: MusicController
    @ObservedObject var lyrics: LyricsService
    @Binding var layoutMode: AmbientLayoutMode
    let topNotchInset: CGFloat
    let requireTouchID: Bool
    var isSystemLockScreen: Bool = false
    let onUnlock: () -> Void

    @Namespace private var heroNamespace
    @StateObject private var uiState = AmbientInteractionState()

    var body: some View {
        GeometryReader { geo in
            let isCompactHeight = geo.size.height < 820
            let safeTop = max(topNotchInset, 22)

            ZStack {
                AmbientBackdropView(
                    blurredBackdrop: music.blurredBackdrop,
                    trackID: music.track.id
                )

                VStack(spacing: 0) {
                    // Persistent top futuristic geometric time header
                    SerifClockView(compact: isCompactHeight)
                        .padding(.top, safeTop + (isCompactHeight ? 32 : 44))
                        .padding(.bottom, isCompactHeight ? 22 : 34)

                    // Main content area
                    Group {
                        switch layoutMode {
                        case .centered:
                            centeredLayout(in: geo.size, isCompactHeight: isCompactHeight)
                        case .splitLyrics:
                            splitLyricsLayout(in: geo.size, isCompactHeight: isCompactHeight)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                if isSystemLockScreen {
                    // Top-left collapse (×) button
                    VStack {
                        HStack {
                            Button(action: onUnlock) {
                                Image(systemName: "xmark")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(.white.opacity(uiState.showHUD ? 0.92 : 0.45))
                                    .frame(width: 32, height: 32)
                                    .background(
                                        Circle()
                                            .fill(Color.black.opacity(uiState.showHUD ? 0.36 : 0.16))
                                            .background(.ultraThinMaterial, in: Circle())
                                    )
                                    .overlay(
                                        Circle()
                                            .stroke(.white.opacity(uiState.showHUD ? 0.24 : 0.10), lineWidth: 0.75)
                                    )
                            }
                            .buttonStyle(.plain)
                            .help("Collapse to Lock Screen")

                            Spacer()
                        }
                        .padding(.top, safeTop + 14)
                        .padding(.leading, 24)
                        .animation(.easeInOut(duration: 0.22), value: uiState.showHUD)

                        Spacer()
                    }
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                switch phase {
                case .active:
                    uiState.revealHUDTemporarily()
                case .ended:
                    break
                }
            }
        }
        .ignoresSafeArea()
        .onAppear {
            lyrics.fetchLyrics(for: music.track)
            uiState.revealHUDTemporarily()
        }
        .onDisappear {
            uiState.restoreCursor()
        }
        .onChange(of: music.track) { _, newTrack in
            lyrics.fetchLyrics(for: newTrack)
        }
    }

    // MARK: - Centered Minimal Mode

    private func centeredLayout(in size: CGSize, isCompactHeight: Bool) -> some View {
        let artSize = min(
            max(min(size.width * 0.30, size.height * 0.44), 240),
            440
        )

        return VStack(spacing: isCompactHeight ? 22 : 30) {
            Spacer(minLength: 4)

            albumArtworkView(size: artSize, cornerRadius: 20)
                .matchedGeometryEffect(id: "albumArt", in: heroNamespace)

            VStack(spacing: 18) {
                // Track Title & Artist
                VStack(spacing: 5) {
                    Text(music.track.title)
                        .font(.system(size: isCompactHeight ? 21 : 24, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.95))
                        .lineLimit(1)

                    Text(music.track.artist)
                        .font(.system(size: isCompactHeight ? 15 : 17, weight: .regular))
                        .foregroundStyle(.white.opacity(0.65))
                        .lineLimit(1)
                }
                .matchedGeometryEffect(id: "trackMeta", in: heroNamespace)

                // Scrubber bar
                scrubberSection(width: artSize, showTimestamps: true)
                    .matchedGeometryEffect(id: "scrubber", in: heroNamespace)

                // Transport Controls
                HStack(spacing: 34) {
                    transportButton(systemName: "backward.fill", size: 22) {
                        music.previousTrack()
                    }
                    transportButton(
                        systemName: music.isPlaying ? "pause.fill" : "play.fill",
                        size: 30
                    ) {
                        music.togglePlayPause()
                    }
                    transportButton(systemName: "forward.fill", size: 22) {
                        music.nextTrack()
                    }
                }
                .matchedGeometryEffect(id: "controls", in: heroNamespace)
            }
            .frame(width: artSize)

            Spacer(minLength: isCompactHeight ? 24 : 44)
        }
    }

    // MARK: - Split-Screen Synced Lyrics Mode

    private func splitLyricsLayout(in size: CGSize, isCompactHeight: Bool) -> some View {
        let artSize = min(
            max(min(size.width * 0.27, size.height * 0.43), 230),
            410
        )
        let horizontalPadding = max(size.width * 0.065, 48)
        let columnGap = max(size.width * 0.055, 42)

        return HStack(alignment: .center, spacing: columnGap) {
            // Left column: Album art + Frosted glass player card
            VStack(spacing: 18) {
                albumArtworkView(size: artSize, cornerRadius: 18)
                    .matchedGeometryEffect(id: "albumArt", in: heroNamespace)

                // Ultra-transparent Liquid Glass player card
                ZStack {
                    LiquidGlassCardBackdrop(cornerRadius: 20, glassOpacity: 0.22)

                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(Color.white.opacity(0.03))

                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(0.42),
                                    Color.white.opacity(0.08),
                                    Color.white.opacity(0.24)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 0.85
                        )

                    VStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(music.track.title)
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.95))
                                .shadow(color: .black.opacity(0.35), radius: 3, x: 0, y: 1)
                                .lineLimit(1)

                            Text(music.track.artist)
                                .font(.system(size: 14, weight: .regular))
                                .foregroundStyle(.white.opacity(0.76))
                                .shadow(color: .black.opacity(0.28), radius: 2, x: 0, y: 1)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .matchedGeometryEffect(id: "trackMeta", in: heroNamespace)

                        scrubberSection(width: artSize - 32, showTimestamps: true)
                            .matchedGeometryEffect(id: "scrubber", in: heroNamespace)

                        HStack(spacing: 32) {
                            transportButton(systemName: "backward.fill", size: 19) {
                                music.previousTrack()
                            }
                            transportButton(
                                systemName: music.isPlaying ? "pause.fill" : "play.fill",
                                size: 25
                            ) {
                                music.togglePlayPause()
                            }
                            transportButton(systemName: "forward.fill", size: 19) {
                                music.nextTrack()
                            }
                        }
                        .padding(.top, 2)
                        .shadow(color: .black.opacity(0.30), radius: 3, x: 0, y: 1)
                        .matchedGeometryEffect(id: "controls", in: heroNamespace)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 16)
                }
                .frame(width: artSize)
                .fixedSize(horizontal: false, vertical: true)
                .shadow(color: Color.black.opacity(0.26), radius: 18, x: 0, y: 9)
            }
            .padding(.bottom, isCompactHeight ? 24 : 42)

            // Right column: Live scrolling synced lyrics
            SyncedLyricsView(
                state: lyrics.state,
                currentTime: (uiState.isScrubbing ? uiState.scrubPosition : music.position) + music.lyricsOffset,
                onSeek: { time in
                    music.seek(to: time)
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.bottom, isCompactHeight ? 20 : 34)
        }
        .padding(.horizontal, horizontalPadding)
    }

    // MARK: - Reusable Components

    private func albumArtworkView(size: CGFloat, cornerRadius: CGFloat) -> some View {
        ZStack {
            if let img = music.artwork {
                Image(nsImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            } else {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(.white.opacity(0.08))
                    .frame(width: size, height: size)
                    .overlay {
                        Image(systemName: "music.note")
                            .font(.system(size: size * 0.24, weight: .light))
                            .foregroundStyle(.white.opacity(0.35))
                    }
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(.white.opacity(0.12), lineWidth: 0.75)
        )
        .shadow(color: .black.opacity(0.42), radius: 34, x: 0, y: 18)
        .scaleEffect(music.isPlaying || music.track.source == .none ? 1.0 : 0.94)
        .animation(.spring(response: 0.5, dampingFraction: 0.78), value: music.isPlaying)
        .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .onTapGesture {
            withAnimation(.spring(response: 0.55, dampingFraction: 0.84)) {
                layoutMode = (layoutMode == .centered) ? .splitLyrics : .centered
            }
        }
    }

    private func scrubberSection(width: CGFloat, showTimestamps: Bool) -> some View {
        let duration = max(music.track.duration, 1)
        let displayedPos = uiState.isScrubbing ? uiState.scrubPosition : music.position
        let progress = min(max(displayedPos / duration, 0), 1)
        let remaining = max(duration - displayedPos, 0)

        return VStack(spacing: 6) {
            GeometryReader { barGeo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(.white.opacity(0.22))
                        .frame(height: uiState.isScrubbing ? 6 : 4)

                    Capsule()
                        .fill(.white.opacity(0.88))
                        .frame(width: max(barGeo.size.width * progress, 0), height: uiState.isScrubbing ? 6 : 4)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            uiState.isScrubbing = true
                            let ratio = min(max(value.location.x / max(barGeo.size.width, 1), 0), 1)
                            uiState.scrubPosition = ratio * duration
                        }
                        .onEnded { value in
                            let ratio = min(max(value.location.x / max(barGeo.size.width, 1), 0), 1)
                            let target = ratio * duration
                            uiState.isScrubbing = false
                            music.seek(to: target)
                        }
                )
            }
            .frame(width: width, height: 14)

            if showTimestamps && music.track.duration > 0 {
                HStack {
                    Text(formatTime(displayedPos))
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

    private func transportButton(systemName: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92))
                .frame(width: 42, height: 42)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func formatTime(_ seconds: Double) -> String {
        let total = max(Int(seconds.rounded(.down)), 0)
        let mins = total / 60
        let secs = total % 60
        return String(format: "%d:%02d", mins, secs)
    }
}
