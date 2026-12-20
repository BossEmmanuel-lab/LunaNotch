import AppKit
import SwiftUI

/// Real native Apple Liquid Glass (`NSGlassEffectView` with `.clear` style on macOS 26+,
/// resolved dynamically so it compiles cleanly on macOS 15 SDK / GitHub Actions runners too),
/// with a lightweight translucent `NSVisualEffectView` fallback for macOS 14–15.
struct LiquidGlassCardBackdrop: NSViewRepresentable {
    var cornerRadius: CGFloat = 22
    var glassOpacity: CGFloat = 0.22

    func makeNSView(context: Context) -> NSView {
        if let glassClass = NSClassFromString("NSGlassEffectView") as? NSView.Type {
            let glass = glassClass.init()
            applyGlassProperties(to: glass)
            return glass
        }
        let view = NSVisualEffectView()
        view.material = .underWindowBackground
        view.blendingMode = .behindWindow
        view.state = .active
        view.alphaValue = glassOpacity * 0.85
        view.wantsLayer = true
        view.layer?.cornerRadius = cornerRadius
        view.layer?.cornerCurve = .continuous
        view.layer?.masksToBounds = true
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if let glassClass = NSClassFromString("NSGlassEffectView"), nsView.isKind(of: glassClass) {
            applyGlassProperties(to: nsView)
        } else if let view = nsView as? NSVisualEffectView {
            view.state = .active
            view.alphaValue = glassOpacity * 0.85
            view.layer?.cornerRadius = cornerRadius
            view.layer?.cornerCurve = .continuous
            view.layer?.masksToBounds = true
        }
    }

    private func applyGlassProperties(to glass: NSView) {
        // NSGlassEffectView.Style.clear == 1
        if glass.responds(to: Selector(("setStyle:"))) {
            glass.setValue(NSNumber(value: 1), forKey: "style")
        }
        if glass.responds(to: Selector(("setCornerRadius:"))) {
            glass.setValue(NSNumber(value: Double(cornerRadius)), forKey: "cornerRadius")
        }
        if glass.responds(to: Selector(("setTintColor:"))) {
            glass.setValue(nil, forKey: "tintColor")
        }
        glass.alphaValue = glassOpacity
    }
}

/// Shared observable state driving the single-window Apple-style hero morph on the lock screen.
/// Uses `ObservableObject` (no `@State` macro) for full CLT Swift compatibility.
final class LockScreenMorphState: ObservableObject {
    @Published var isExpanded: Bool = false
    @Published var isVisible: Bool = false
    @Published var isScrubbing: Bool = false
    @Published var scrubPosition: Double = 0
    @Published var showHUD: Bool = false
    @Published var layoutMode: AmbientLayoutMode = .centered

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
        guard isExpanded else { return }
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.isExpanded else { return }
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

/// Unified single-window Lock Screen view with LunaNotch's three-stage progression:
///
/// 1. **Compact Liquid-Glass Music Box** anchored in the lower-center over the normal macOS Lock Screen.
/// 2. **Centered Album Art Mode** (tap anywhere non-control on the music box):
///    - The liquid-glass control box stays anchored at the bottom-center while the album art
///      blooms **upward** out of the box into the large centered square cover above it.
///    - Background becomes the actual album art image, lightly blurred and darkened (preserving
///      macOS's native lock-screen clock at the top-center).
/// 3. **Split-Screen Synced Lyrics Mode** (tap the large centered album art):
///    - Background crossfades smoothly into LunaNotch's animated Metal ambient backdrop (`AmbientBackdropView`).
///    - Album art slides left above the liquid-glass control box while synced karaoke lyrics glide in on the right.
struct LockScreenMorphView: View {
    @ObservedObject var music: MusicController
    @ObservedObject var lyrics: LyricsService
    @ObservedObject var morph: LockScreenMorphState
    let topNotchInset: CGFloat
    let isPreview: Bool
    let onExpandChange: (Bool) -> Void
    let onLayoutChange: (AmbientLayoutMode) -> Void
    let onDismissPreview: () -> Void

    @Namespace private var heroNS

    private var hasTrack: Bool { music.track.source != .none }
    private var displayPosition: Double { morph.isScrubbing ? morph.scrubPosition : music.position }

    /// Fluid spring tuned for LunaNotch's upward bloom & tuck-back morph.
    private static let morphSpring = Animation.spring(response: 0.54, dampingFraction: 0.85, blendDuration: 0.12)
    private static let layoutSpring = Animation.spring(response: 0.52, dampingFraction: 0.85)

    static let compactBoxWidth: CGFloat = 316
    static let compactBoxHeight: CGFloat = 126
    /// Vertical center ratio from the bottom of the screen (~33% from bottom).
    static let compactBoxCenterYFromBottomRatio: CGFloat = 0.33

    var body: some View {
        GeometryReader { geo in
            let isCompactHeight = geo.size.height < 820
            let safeTop = max(topNotchInset, 22)
            let boxCenterY = geo.size.height * (1.0 - Self.compactBoxCenterYFromBottomRatio)

            ZStack {
                // 1. Full-Bleed Background + macOS Lock-Screen Glass Clock
                if morph.isExpanded {
                    ZStack {
                        if morph.layoutMode == .splitLyrics {
                            // Lyrics Mode: LunaNotch's animated Metal ambient backdrop
                            AmbientBackdropView(
                                blurredBackdrop: music.blurredBackdrop,
                                trackID: music.track.id
                            )
                            .transition(.opacity)
                        } else {
                            // Centered Image Mode: Full-bleed album art, lightly blurred & slightly darkened
                            blurredAlbumWallpaper(in: geo.size)
                                .transition(.opacity)
                        }

                        nativeClockOverlay(safeTop: safeTop, isCompactHeight: isCompactHeight)
                    }
                    .animation(.easeInOut(duration: 0.55), value: morph.layoutMode)
                    .transition(.opacity)
                    .ignoresSafeArea()
                }

                // 2. Active Stage Content
                if morph.isExpanded {
                    expandedLayer(in: geo.size, safeTop: safeTop, isCompactHeight: isCompactHeight, boxCenterY: boxCenterY)
                        .contentShape(Rectangle())
                        .onContinuousHover { phase in
                            if case .active = phase {
                                morph.revealHUDTemporarily()
                            }
                        }
                } else {
                    compactMusicBox
                        .position(x: geo.size.width * 0.5, y: boxCenterY)
                        .opacity(morph.isVisible ? 1.0 : 0.0)
                        .scaleEffect(morph.isVisible ? 1.0 : 0.94)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .ignoresSafeArea()
        .onDisappear {
            morph.restoreCursor()
        }
        .onChange(of: music.track) { _, newTrack in
            if morph.isExpanded {
                lyrics.fetchLyrics(for: newTrack)
            }
        }
    }

    // MARK: - Stage 1 Background: Lightly Blurred & Darkened Album Art Wallpaper

    private func blurredAlbumWallpaper(in size: CGSize) -> some View {
        ZStack {
            if let art = music.artwork, hasTrack {
                Image(nsImage: art)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: size.width, height: size.height)
                    .scaleEffect(1.04)
                    .blur(radius: 6, opaque: true)
                    .clipped()
                    .overlay(Color.black.opacity(0.24))
            } else {
                Color.black.opacity(0.55)
            }
        }
        .frame(width: size.width, height: size.height)
        .ignoresSafeArea()
    }

    private func nativeClockOverlay(safeTop: CGFloat, isCompactHeight: Bool) -> some View {
        VStack(spacing: 0) {
            SerifClockView(compact: isCompactHeight)
                .padding(.top, safeTop + (isCompactHeight ? 24 : 36))
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
    }

    // MARK: - Ultra-Transparent Liquid Glass Surface Helper

    private func liquidGlassSurface(cornerRadius: CGFloat) -> some View {
        ZStack {
            LiquidGlassCardBackdrop(cornerRadius: cornerRadius, glassOpacity: 0.22)

            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(Color.white.opacity(0.03))

            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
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
        }
    }

    // MARK: - Stage 1: Compact Liquid-Glass Music Box

    private var compactMusicBox: some View {
        let cornerRadius: CGFloat = 22

        return ZStack {
            liquidGlassSurface(cornerRadius: cornerRadius)
                .matchedGeometryEffect(id: "heroGlassBox", in: heroNS)

            VStack(spacing: 10) {
                HStack(spacing: 11) {
                    heroArtworkView(size: 40, cornerRadius: 9, isCompact: true)
                        .matchedGeometryEffect(id: "heroArt", in: heroNS)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(hasTrack ? music.track.title : "Not Playing")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.38), radius: 3, x: 0, y: 1)
                            .lineLimit(1)

                        Text(hasTrack ? music.track.artist : "Play music to see controls")
                            .font(.system(size: 11, weight: .regular))
                            .foregroundStyle(Color.white.opacity(0.80))
                            .shadow(color: .black.opacity(0.32), radius: 2, x: 0, y: 1)
                            .lineLimit(1)
                    }
                    .matchedGeometryEffect(id: "heroMeta", in: heroNS)

                    Spacer(minLength: 4)

                    if isPreview {
                        Button(action: onDismissPreview) {
                            Image(systemName: "xmark")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(.white.opacity(0.88))
                                .frame(width: 22, height: 22)
                                .background(Color.white.opacity(0.14), in: Circle())
                        }
                        .buttonStyle(MorphPressButtonStyle())
                        .help("Close Lock Screen Preview")
                    } else if hasTrack {
                        MorphWaveformBadge(isPlaying: music.isPlaying)
                    }
                }

                scrubberView(
                    width: Self.compactBoxWidth - 32,
                    barHeight: 3.5,
                    activeBarHeight: 5.5,
                    fontSize: 9.5
                )
                .matchedGeometryEffect(id: "heroScrubber", in: heroNS)

                transportControlsView(sideSize: 14, playSize: 17, spacing: 28)
                    .shadow(color: .black.opacity(0.32), radius: 3, x: 0, y: 1)
                    .matchedGeometryEffect(id: "heroControls", in: heroNS)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
        }
        .frame(width: Self.compactBoxWidth, height: Self.compactBoxHeight)
        .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .onTapGesture {
            expandToAmbient()
        }
        .shadow(color: Color.black.opacity(0.24), radius: 16, x: 0, y: 8)
    }

    // MARK: - Stage 2 & 3: Expanded Centered Album Art & Split-Screen Synced Lyrics

    private func expandedLayer(in size: CGSize, safeTop: CGFloat, isCompactHeight: Bool, boxCenterY: CGFloat) -> some View {
        ZStack {
            Group {
                switch morph.layoutMode {
                case .centered:
                    centeredLockLayout(in: size, safeTop: safeTop, isCompactHeight: isCompactHeight, boxCenterY: boxCenterY)
                case .splitLyrics:
                    splitLyricsAmbientLayout(in: size, safeTop: safeTop, isCompactHeight: isCompactHeight)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Single top-left collapse (×) button in native Liquid Glass
            VStack {
                HStack {
                    Button(action: collapseToMusicBox) {
                        ZStack {
                            liquidGlassSurface(cornerRadius: 16)
                                .frame(width: 32, height: 32)
                            Image(systemName: "xmark")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.white.opacity(morph.showHUD ? 0.94 : 0.58))
                        }
                        .frame(width: 32, height: 32)
                    }
                    .buttonStyle(MorphPressButtonStyle())
                    .help("Collapse to Lock Screen")

                    Spacer()
                }
                .padding(.top, safeTop + 14)
                .padding(.leading, 24)
                .animation(.easeInOut(duration: 0.22), value: morph.showHUD)

                Spacer()
            }
            .transition(.opacity)
        }
    }

    /// Stage 1: The liquid-glass music box stays anchored at the bottom-center (`boxCenterY`),
    /// while the large square album art blooms UPWARD right above it!
    private func centeredLockLayout(in size: CGSize, safeTop: CGFloat, isCompactHeight: Bool, boxCenterY: CGFloat) -> some View {
        let clockBottom = safeTop + (isCompactHeight ? 128 : 168)
        let boxTop = boxCenterY - (Self.compactBoxHeight * 0.5)
        let availableForArt = max(boxTop - clockBottom - 40, 180)
        let artSize = min(max(availableForArt, 200), 380)
        let artCenterY = clockBottom + (boxTop - clockBottom) * 0.50

        return ZStack {
            // Large album cover blooming UPWARD out of the bottom music box
            heroArtworkView(size: artSize, cornerRadius: 20, isCompact: false)
                .matchedGeometryEffect(id: "heroArt", in: heroNS)
                .position(x: size.width * 0.5, y: artCenterY)
                .onTapGesture {
                    withAnimation(Self.layoutSpring) {
                        morph.layoutMode = .splitLyrics
                    }
                    onLayoutChange(.splitLyrics)
                }

            // Ultra-transparent liquid-glass control box anchored in place at the bottom-center
            ZStack {
                liquidGlassSurface(cornerRadius: 22)
                    .matchedGeometryEffect(id: "heroGlassBox", in: heroNS)

                VStack(spacing: 9) {
                    HStack(spacing: 8) {
                        Spacer(minLength: 16)
                        VStack(spacing: 2) {
                            Text(hasTrack ? music.track.title : "Not Playing")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(.white)
                                .shadow(color: .black.opacity(0.38), radius: 3, x: 0, y: 1)
                                .lineLimit(1)

                            Text(hasTrack ? music.track.artist : "")
                                .font(.system(size: 11.5, weight: .regular))
                                .foregroundStyle(Color.white.opacity(0.78))
                                .shadow(color: .black.opacity(0.32), radius: 2, x: 0, y: 1)
                                .lineLimit(1)
                        }
                        .matchedGeometryEffect(id: "heroMeta", in: heroNS)
                        Spacer(minLength: 8)
                        if hasTrack {
                            MorphWaveformBadge(isPlaying: music.isPlaying)
                        }
                    }

                    scrubberView(
                        width: Self.compactBoxWidth - 32,
                        barHeight: 3.5,
                        activeBarHeight: 5.5,
                        fontSize: 9.5
                    )
                    .matchedGeometryEffect(id: "heroScrubber", in: heroNS)

                    transportControlsView(sideSize: 15, playSize: 18, spacing: 30)
                        .shadow(color: .black.opacity(0.32), radius: 3, x: 0, y: 1)
                        .matchedGeometryEffect(id: "heroControls", in: heroNS)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .frame(width: Self.compactBoxWidth, height: Self.compactBoxHeight)
            .shadow(color: Color.black.opacity(0.26), radius: 18, x: 0, y: 9)
            .position(x: size.width * 0.5, y: boxCenterY)
        }
        .frame(width: size.width, height: size.height)
    }

    /// Stage 2 (Lyrics Mode): Album art + Liquid Glass control box on the left, live synced lyrics on the right,
    /// over LunaNotch's animated Metal ambient backdrop.
    private func splitLyricsAmbientLayout(in size: CGSize, safeTop: CGFloat, isCompactHeight: Bool) -> some View {
        let artSize = min(
            max(min(size.width * 0.27, size.height * 0.42), 230),
            400
        )
        let horizontalPadding = max(size.width * 0.065, 48)
        let columnGap = max(size.width * 0.055, 42)
        let topClearance = safeTop + (isCompactHeight ? 128 : 168)

        return HStack(alignment: .center, spacing: columnGap) {
            VStack(spacing: 18) {
                heroArtworkView(size: artSize, cornerRadius: 18, isCompact: false)
                    .matchedGeometryEffect(id: "heroArt", in: heroNS)
                    .onTapGesture {
                        withAnimation(Self.layoutSpring) {
                            morph.layoutMode = .centered
                        }
                        onLayoutChange(.centered)
                    }

                // Liquid Glass player control box in Lyrics mode!
                ZStack {
                    liquidGlassSurface(cornerRadius: 20)
                        .matchedGeometryEffect(id: "heroGlassBox", in: heroNS)

                    VStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(music.track.title)
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.96))
                                .shadow(color: .black.opacity(0.35), radius: 3, x: 0, y: 1)
                                .lineLimit(1)

                            Text(music.track.artist)
                                .font(.system(size: 14, weight: .regular))
                                .foregroundStyle(.white.opacity(0.76))
                                .shadow(color: .black.opacity(0.28), radius: 2, x: 0, y: 1)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .matchedGeometryEffect(id: "heroMeta", in: heroNS)

                        scrubberView(width: artSize - 32, barHeight: 4, activeBarHeight: 6, fontSize: 11)
                            .matchedGeometryEffect(id: "heroScrubber", in: heroNS)

                        transportControlsView(sideSize: 19, playSize: 25, spacing: 32)
                            .padding(.top, 2)
                            .shadow(color: .black.opacity(0.30), radius: 3, x: 0, y: 1)
                            .matchedGeometryEffect(id: "heroControls", in: heroNS)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 16)
                }
                .frame(width: artSize)
                .fixedSize(horizontal: false, vertical: true)
                .shadow(color: Color.black.opacity(0.26), radius: 18, x: 0, y: 9)
            }
            .padding(.bottom, isCompactHeight ? 20 : 36)

            SyncedLyricsView(
                state: lyrics.state,
                currentTime: displayPosition + music.lyricsOffset,
                onSeek: { time in
                    music.seek(to: time)
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.bottom, isCompactHeight ? 18 : 30)
            .transition(.opacity.combined(with: .move(edge: .trailing)))
        }
        .padding(.top, topClearance)
        .padding(.horizontal, horizontalPadding)
    }

    // MARK: - Actions

    private func expandToAmbient() {
        morph.layoutMode = .centered
        lyrics.fetchLyrics(for: music.track)
        withAnimation(Self.morphSpring) {
            morph.isExpanded = true
        }
        morph.revealHUDTemporarily()
        onExpandChange(true)
    }

    private func collapseToMusicBox() {
        morph.restoreCursor()
        withAnimation(Self.morphSpring) {
            morph.isExpanded = false
        }
        onExpandChange(false)
    }

    // MARK: - Shared Hero Subviews

    private func heroArtworkView(size: CGFloat, cornerRadius: CGFloat, isCompact: Bool) -> some View {
        ZStack {
            if let img = music.artwork, hasTrack {
                Image(nsImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            } else {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(.white.opacity(0.10))
                    .frame(width: size, height: size)
                    .overlay {
                        Image(systemName: "music.note")
                            .font(.system(size: isCompact ? 16 : size * 0.24, weight: isCompact ? .semibold : .light))
                            .foregroundStyle(.white.opacity(isCompact ? 0.85 : 0.35))
                    }
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(.white.opacity(isCompact ? 0.28 : 0.14), lineWidth: 0.75)
        )
        .shadow(
            color: .black.opacity(isCompact ? 0.22 : 0.44),
            radius: isCompact ? 6 : 34,
            x: 0,
            y: isCompact ? 3 : 18
        )
        .scaleEffect((!isCompact && !music.isPlaying && hasTrack) ? 0.94 : 1.0)
        .animation(.spring(response: 0.5, dampingFraction: 0.78), value: music.isPlaying)
        .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    private func scrubberView(width: CGFloat, barHeight: CGFloat, activeBarHeight: CGFloat, fontSize: CGFloat) -> some View {
        let duration = max(music.track.duration, 1)
        let progress = hasTrack ? min(max(displayPosition / duration, 0), 1) : 0
        let remaining = max(duration - displayPosition, 0)

        return VStack(spacing: fontSize < 10 ? 3 : 6) {
            GeometryReader { geo in
                let barW = max(geo.size.width, 1)
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.24))
                        .frame(height: morph.isScrubbing ? activeBarHeight : barHeight)

                    Capsule()
                        .fill(Color.white.opacity(hasTrack ? 0.94 : 0.35))
                        .frame(width: barW * progress, height: morph.isScrubbing ? activeBarHeight : barHeight)
                }
                .frame(maxHeight: .infinity, alignment: .center)
                .contentShape(Rectangle())
                .highPriorityGesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard hasTrack, music.track.duration > 0 else { return }
                            morph.isScrubbing = true
                            let ratio = min(max(value.location.x / barW, 0), 1)
                            morph.scrubPosition = ratio * music.track.duration
                        }
                        .onEnded { value in
                            guard hasTrack, music.track.duration > 0 else {
                                morph.isScrubbing = false
                                return
                            }
                            let ratio = min(max(value.location.x / barW, 0), 1)
                            music.seek(to: ratio * music.track.duration)
                            morph.isScrubbing = false
                        }
                )
            }
            .frame(width: width, height: 12)

            HStack {
                Text(formatTime(hasTrack ? displayPosition : 0))
                Spacer()
                Text(hasTrack && music.track.duration > 0 ? "-\(formatTime(remaining))" : "--:--")
            }
            .font(.system(size: fontSize, weight: .medium, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(Color.white.opacity(0.72))
            .shadow(color: .black.opacity(0.32), radius: 2, x: 0, y: 1)
            .frame(width: width)
        }
    }

    private func transportControlsView(sideSize: CGFloat, playSize: CGFloat, spacing: CGFloat) -> some View {
        HStack(spacing: spacing) {
            Button(action: { music.previousTrack() }) {
                Image(systemName: "backward.fill")
                    .font(.system(size: sideSize, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.94))
                    .frame(width: sideSize + 16, height: sideSize + 12)
                    .contentShape(Circle())
            }
            .buttonStyle(MorphPressButtonStyle())

            Button(action: { music.togglePlayPause() }) {
                Image(systemName: music.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: playSize, weight: .bold))
                    .foregroundStyle(.white)
                    .offset(x: music.isPlaying ? 0 : 1.5)
                    .frame(width: playSize + 18, height: playSize + 12)
                    .contentShape(Circle())
            }
            .buttonStyle(MorphPressButtonStyle())

            Button(action: { music.nextTrack() }) {
                Image(systemName: "forward.fill")
                    .font(.system(size: sideSize, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.94))
                    .frame(width: sideSize + 16, height: sideSize + 12)
                    .contentShape(Circle())
            }
            .buttonStyle(MorphPressButtonStyle())
        }
        .frame(maxWidth: .infinity)
    }

    private func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        let mins = total / 60
        let secs = total % 60
        return String(format: "%d:%02d", mins, secs)
    }
}

private struct MorphPressButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.86 : 1.0)
            .opacity(configuration.isPressed ? 0.70 : 1.0)
            .animation(.spring(response: 0.18, dampingFraction: 0.75), value: configuration.isPressed)
    }
}

private struct MorphWaveformBadge: View {
    let isPlaying: Bool

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<3, id: \.self) { idx in
                Capsule()
                    .fill(isPlaying ? Color.white.opacity(0.90) : Color.white.opacity(0.32))
                    .frame(width: 2.2, height: barHeight(for: idx))
            }
        }
        .frame(width: 14, height: 14)
    }

    private func barHeight(for index: Int) -> CGFloat {
        guard isPlaying else { return 4 }
        switch index {
        case 0: return 8
        case 1: return 13
        default: return 6
        }
    }
}
