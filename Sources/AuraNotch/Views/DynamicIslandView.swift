import AppKit
import SwiftUI

/// AuraNotch's Dynamic Island shape: concave top shoulders hugging the top bezel
/// and smooth rounded bottom corners.
struct NotchShape: Shape {
    var topCornerRadius: CGFloat
    var bottomCornerRadius: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(topCornerRadius, bottomCornerRadius) }
        set {
            topCornerRadius = newValue.first
            bottomCornerRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let topR = min(topCornerRadius, rect.width * 0.25, rect.height * 0.45)
        let botR = min(bottomCornerRadius, (rect.width - topR * 2) * 0.5, rect.height * 0.85)

        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + topR, y: rect.minY + topR),
            control: CGPoint(x: rect.minX + topR, y: rect.minY)
        )
        path.addLine(to: CGPoint(x: rect.minX + topR, y: rect.maxY - botR))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + topR + botR, y: rect.maxY),
            control: CGPoint(x: rect.minX + topR, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.maxX - topR - botR, y: rect.maxY))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX - topR, y: rect.maxY - botR),
            control: CGPoint(x: rect.maxX - topR, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.maxX - topR, y: rect.minY + topR))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY),
            control: CGPoint(x: rect.maxX - topR, y: rect.minY)
        )
        path.closeSubpath()
        return path
    }
}

final class IslandInteractionState: ObservableObject {
    @Published var isExpanded: Bool = false
    @Published var isScrubbing: Bool = false
    @Published var scrubPosition: Double = 0
    @Published var isDraggingFile: Bool = false
    @Published var airDropSentCount: Int? = nil
    private var collapseWorkItem: DispatchWorkItem?
    private var airDropDismissWorkItem: DispatchWorkItem?
    var onExpandedChange: ((Bool) -> Void)?
    var onAirDropStateChange: (() -> Void)?

    func setHovering(_ hovering: Bool) {
        collapseWorkItem?.cancel()
        if hovering {
            if !isExpanded {
                withAnimation(.spring(response: 0.34, dampingFraction: 0.78)) {
                    isExpanded = true
                }
                onExpandedChange?(true)
            }
        } else {
            let item = DispatchWorkItem { [weak self] in
                guard let self, !self.isScrubbing, !self.isDraggingFile else { return }
                withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) {
                    self.isExpanded = false
                }
                self.onExpandedChange?(false)
            }
            collapseWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.30, execute: item)
        }
    }

    func setFileDragging(_ dragging: Bool) {
        guard dragging != isDraggingFile else { return }
        withAnimation(.spring(response: 0.34, dampingFraction: 0.78)) {
            isDraggingFile = dragging
        }
        onAirDropStateChange?()
    }

    func flashAirDropSent(fileCount: Int) {
        airDropDismissWorkItem?.cancel()
        withAnimation(.spring(response: 0.34, dampingFraction: 0.78)) {
            isDraggingFile = false
            airDropSentCount = fileCount
        }
        onAirDropStateChange?()

        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            withAnimation(.spring(response: 0.34, dampingFraction: 0.82)) {
                self.airDropSentCount = nil
            }
            self.onAirDropStateChange?()
        }
        airDropDismissWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2, execute: item)
    }
}

struct DynamicIslandView: View {
    @ObservedObject var music: MusicController
    @ObservedObject var systemHUD: SystemHUDMonitor
    @ObservedObject var interaction: IslandInteractionState
    let notchWidth: CGFloat
    let notchHeight: CGFloat
    let hasHardwareNotch: Bool

    private var hasTrack: Bool { music.track.source != .none }
    private var hasAlert: Bool { systemHUD.activeAlert != nil }
    private var isAirDropActive: Bool { interaction.isDraggingFile || interaction.airDropSentCount != nil }

    private var targetWidth: CGFloat {
        if isAirDropActive {
            return 356
        }
        if interaction.isExpanded {
            return 424
        }
        if hasAlert {
            return 348
        }
        if hasTrack {
            return max(notchWidth + 84, 266)
        }
        return hasHardwareNotch ? max(notchWidth, 180) : 148
    }

    private var targetHeight: CGFloat {
        if isAirDropActive {
            return hasHardwareNotch ? max(notchHeight + 92, 124) : 108
        }
        if interaction.isExpanded {
            return hasHardwareNotch ? max(notchHeight + 126, 160) : 142
        }
        if hasAlert {
            return hasHardwareNotch ? max(notchHeight + 66, 98) : 82
        }
        return hasHardwareNotch ? max(notchHeight, 32) : 30
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.clear

            ZStack(alignment: .top) {
                NotchShape(
                    topCornerRadius: (interaction.isExpanded || hasAlert || isAirDropActive) ? 14 : 9,
                    bottomCornerRadius: (interaction.isExpanded || isAirDropActive) ? 24 : (hasAlert ? 22 : 13)
                )
                .fill(Color.black)
                .shadow(
                    color: .black.opacity((interaction.isExpanded || hasAlert || isAirDropActive) ? 0.54 : (hasTrack ? 0.35 : 0.0)),
                    radius: (interaction.isExpanded || hasAlert || isAirDropActive) ? 20 : 8,
                    x: 0,
                    y: (interaction.isExpanded || hasAlert || isAirDropActive) ? 9 : 3
                )

                if isAirDropActive {
                    airDropBanner
                        .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .top)))
                } else if interaction.isExpanded {
                    expandedContent
                        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
                } else if let alert = systemHUD.activeAlert {
                    appleAlertBanner(alert)
                        .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .top)))
                } else if hasTrack {
                    compactMusicContent
                        .transition(.opacity)
                }
            }
            .frame(width: targetWidth, height: targetHeight)
            .contentShape(
                NotchShape(
                    topCornerRadius: (interaction.isExpanded || hasAlert || isAirDropActive) ? 14 : 9,
                    bottomCornerRadius: (interaction.isExpanded || isAirDropActive) ? 24 : (hasAlert ? 22 : 13)
                )
            )
            .onHover { hovering in
                interaction.setHovering(hovering)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.spring(response: 0.36, dampingFraction: 0.80), value: hasTrack)
        .animation(.spring(response: 0.38, dampingFraction: 0.78), value: systemHUD.activeAlert)
        .animation(.spring(response: 0.34, dampingFraction: 0.82), value: interaction.isExpanded)
        .animation(.spring(response: 0.34, dampingFraction: 0.78), value: isAirDropActive)
    }

    // MARK: - Apple-Style AirDrop Drop Zone & Sonar Animation

    private var airDropBanner: some View {
        let topPad: CGFloat = hasHardwareNotch ? max(notchHeight + 6, 36) : 14
        return AppleAirDropBanner(
            isDragging: interaction.isDraggingFile,
            sentFileCount: interaction.airDropSentCount
        )
        .padding(.top, topPad)
        .padding(.horizontal, 22)
        .padding(.bottom, 14)
    }

    // MARK: - Apple-Style Transient Banners (Charging, Bluetooth, Wi-Fi)

    private func appleAlertBanner(_ alert: IslandAlert) -> some View {
        let topPad: CGFloat = hasHardwareNotch ? max(notchHeight + 4, 34) : 12

        return Group {
            switch alert {
            case .charging(let percent, let isPluggedIn):
                AppleChargingBanner(percent: percent, isPluggedIn: isPluggedIn)
            case .bluetoothConnected(let name, let iconName, _):
                AppleBluetoothBanner(name: name, iconName: iconName)
            case .wifi(let connected, let networkName):
                AppleWifiBanner(connected: connected, networkName: networkName)
            }
        }
        .padding(.top, topPad)
        .padding(.horizontal, 24)
        .padding(.bottom, 12)
    }

    // MARK: - Compact Pill: Music Ears

    private var compactMusicContent: some View {
        HStack(spacing: 0) {
            Group {
                if let art = music.artwork {
                    Image(nsImage: art)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 20, height: 20)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                } else {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(.white.opacity(0.14))
                        .frame(width: 20, height: 20)
                        .overlay {
                            Image(systemName: "music.note")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.75))
                        }
                }
            }
            .padding(.leading, 18)

            Spacer(minLength: hasHardwareNotch ? notchWidth : 24)

            MiniEqualizerView(
                isPlaying: music.isPlaying,
                color: Color(nsColor: music.accentColor)
            )
            .padding(.trailing, 18)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Expanded Dynamic Island (Pure Minimal Music Player — No Bottom Status Bar)

    private var expandedContent: some View {
        let topPad: CGFloat = hasHardwareNotch ? max(notchHeight + 6, 36) : 16

        return Group {
            if hasTrack {
                HStack(spacing: 15) {
                    ZStack {
                        if let art = music.artwork {
                            Image(nsImage: art)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                                .frame(width: 88, height: 88)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        } else {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(.white.opacity(0.1))
                                .frame(width: 88, height: 88)
                                .overlay {
                                    Image(systemName: "music.note")
                                        .font(.system(size: 24, weight: .light))
                                        .foregroundStyle(.white.opacity(0.45))
                                }
                        }
                    }
                    .scaleEffect(music.isPlaying ? 1.0 : 0.93)
                    .animation(.spring(response: 0.35, dampingFraction: 0.78), value: music.isPlaying)

                    VStack(alignment: .leading, spacing: 7) {
                        HStack(alignment: .top, spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(music.track.title)
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.95))
                                    .lineLimit(1)

                                Text(music.track.artist)
                                    .font(.system(size: 12, weight: .regular))
                                    .foregroundStyle(.white.opacity(0.55))
                                    .lineLimit(1)
                            }

                            Spacer(minLength: 4)
                        }

                        islandScrubber

                        HStack(spacing: 18) {
                            Button { music.previousTrack() } label: {
                                Image(systemName: "backward.fill")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.88))
                                    .frame(width: 26, height: 22)
                            }
                            .buttonStyle(.plain)

                            Button { music.togglePlayPause() } label: {
                                Image(systemName: music.isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 28, height: 22)
                            }
                            .buttonStyle(.plain)

                            Button { music.nextTrack() } label: {
                                Image(systemName: "forward.fill")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.88))
                                    .frame(width: 26, height: 22)
                            }
                            .buttonStyle(.plain)

                            Spacer()
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .padding(.top, topPad)
                .padding(.horizontal, 24)
                .padding(.bottom, 16)
            } else {
                HStack(spacing: 12) {
                    Image(systemName: "music.note")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(.white.opacity(0.45))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Not Playing")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.88))
                        Text("Play music in YouTube Music, Spotify, or Apple Music")
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.45))
                            .lineLimit(1)
                    }
                    Spacer()
                }
                .padding(.top, topPad + 10)
                .padding(.horizontal, 24)
                .padding(.bottom, 16)
            }
        }
    }

    // MARK: - Scrubber

    private var islandScrubber: some View {
        let duration = max(music.track.duration, 1)
        let displayedPos = interaction.isScrubbing ? interaction.scrubPosition : music.position
        let progress = min(max(displayedPos / duration, 0), 1)
        let remaining = max(duration - displayedPos, 0)

        return VStack(spacing: 3) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(.white.opacity(0.20))
                        .frame(height: 3.5)

                    Capsule()
                        .fill(.white.opacity(0.90))
                        .frame(width: max(geo.size.width * progress, 0), height: 3.5)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            interaction.isScrubbing = true
                            let ratio = min(max(value.location.x / max(geo.size.width, 1), 0), 1)
                            interaction.scrubPosition = ratio * duration
                        }
                        .onEnded { value in
                            let ratio = min(max(value.location.x / max(geo.size.width, 1), 0), 1)
                            interaction.isScrubbing = false
                            music.seek(to: ratio * duration)
                        }
                )
            }
            .frame(height: 10)

            HStack {
                Text(formatTime(displayedPos))
                Spacer()
                Text("-\(formatTime(remaining))")
            }
            .font(.system(size: 10, weight: .medium, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(.white.opacity(0.45))
        }
    }

    private func formatTime(_ seconds: Double) -> String {
        let total = max(Int(seconds.rounded(.down)), 0)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

// MARK: - Apple System Colors & Shared Self-Drawing Completion Ring

private enum ApplePalette {
    static let green = Color(red: 0.188, green: 0.820, blue: 0.345)  // #30D158
    static let blue  = Color(red: 0.039, green: 0.518, blue: 1.000)  // #0A84FF
}

private struct AppleCompletionRing: View {
    let progress: Double // 0 -> 1 single pass
    let color: Color
    let showCheck: Bool

    var body: some View {
        ZStack {
            Circle()
                .stroke(.white.opacity(0.12), lineWidth: 2.2)

            Circle()
                .trim(from: 0, to: CGFloat(min(max(progress, 0), 1)))
                .stroke(color, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                .rotationEffect(.degrees(-90))

            if showCheck {
                Image(systemName: "checkmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(.white)
                    .scaleEffect(progress >= 0.92 ? 1.0 : 0.4)
                    .opacity(progress >= 0.85 ? 1.0 : 0.0)
            }
        }
        .frame(width: 24, height: 24)
    }
}

// MARK: - 1. Authentic Apple Dynamic Island Charging Animation

private struct AppleChargingBanner: View {
    let percent: Int
    let isPluggedIn: Bool
    private let startDate = Date()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { context in
            let t = max(0, context.date.timeIntervalSince(startDate))
            // Smooth cubic ease-out fill over 0.65s, then completely still
            let p = min(t / 0.65, 1.0)
            let eased = 1.0 - pow(1.0 - p, 3.0)
            let fillRatio = (Double(max(percent, 4)) / 100.0) * eased
            let boltScale = t < 0.25 ? (0.5 + 0.62 * (t / 0.25)) : (t < 0.45 ? (1.12 - 0.12 * ((t - 0.25) / 0.20)) : 1.0)
            let accent = isPluggedIn ? ApplePalette.green : Color.white.opacity(0.65)

            HStack(spacing: 12) {
                Text(isPluggedIn ? "Charging" : "Not Charging")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white.opacity(isPluggedIn ? 0.94 : 0.68))

                Spacer()

                Text("\(percent)%")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(accent)

                // Authentic Apple horizontal battery glyph with spring-filled core
                HStack(spacing: 1.8) {
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                            .stroke(.white.opacity(0.32), lineWidth: 1.3)
                            .frame(width: 34, height: 17)

                        RoundedRectangle(cornerRadius: 2.6, style: .continuous)
                            .fill(accent)
                            .frame(width: max(29.0 * fillRatio, 3.0), height: 12.4)
                            .padding(.leading, 2.5)

                        if isPluggedIn {
                            Image(systemName: "bolt.fill")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(.black.opacity(0.88))
                                .frame(width: 34, height: 17)
                                .scaleEffect(boltScale)
                        }
                    }

                    // Battery positive terminal nub
                    Capsule()
                        .fill(.white.opacity(0.35))
                        .frame(width: 2.0, height: 6.0)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: - 2. Authentic Apple Bluetooth Connection Animation (3D Y-Axis Settle + Ring)

private struct AppleBluetoothBanner: View {
    let name: String
    let iconName: String
    private let startDate = Date()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { context in
            let t = max(0, context.date.timeIntervalSince(startDate))

            // Single smooth iOS AirPods-style 3D Y-axis rotation (360° -> 0°) over 0.72s, then completely still
            let spinP = min(t / 0.72, 1.0)
            let spinEased = 1.0 - pow(1.0 - spinP, 3.0)
            let angle = (1.0 - spinEased) * 360.0
            let iconScale = 0.76 + 0.24 * spinEased

            // Completion ring draws smoothly from 0.12s -> 0.68s
            let ringP = min(max((t - 0.12) / 0.56, 0.0), 1.0)
            let ringEased = 1.0 - pow(1.0 - ringP, 3.0)

            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(.white.opacity(0.08))
                        .frame(width: 36, height: 36)

                    Image(systemName: iconName)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(.white.opacity(0.95))
                        .scaleEffect(iconScale)
                        .rotation3DEffect(.degrees(angle), axis: (x: 0, y: 1, z: 0), perspective: 0.45)
                }

                VStack(alignment: .leading, spacing: 1.5) {
                    Text("Connected")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.48))

                    Text(name)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.96))
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                AppleCompletionRing(progress: ringEased, color: ApplePalette.green, showCheck: true)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: - 3. Authentic Apple Wi-Fi Connection Animation (Sequential Arc Sweep + Ring)

private struct AppleWifiBanner: View {
    let connected: Bool
    let networkName: String
    private let startDate = Date()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { context in
            let t = max(0, context.date.timeIntervalSince(startDate))
            let ringP = min(max((t - 0.14) / 0.54, 0.0), 1.0)
            let ringEased = 1.0 - pow(1.0 - ringP, 3.0)

            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(.white.opacity(0.08))
                        .frame(width: 36, height: 36)

                    if connected {
                        SequentialWifiGlyph(elapsed: t, activeColor: ApplePalette.blue)
                    } else {
                        Image(systemName: "wifi.slash")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(.white.opacity(0.50))
                    }
                }

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(connected ? "Wi-Fi" : "Offline")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.48))

                    Text(connected ? networkName : "Wi-Fi Disconnected")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white.opacity(connected ? 0.96 : 0.68))
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                if connected {
                    AppleCompletionRing(progress: ringEased, color: ApplePalette.blue, showCheck: true)
                } else {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white.opacity(0.45))
                        .frame(width: 24, height: 24)
                        .background(.white.opacity(0.08), in: Circle())
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Draws Apple's 3-arc Wi-Fi signal illuminating smoothly from dot -> inner -> middle -> outer arc once.
private struct SequentialWifiGlyph: View {
    let elapsed: Double
    let activeColor: Color

    var body: some View {
        let dotOn   = elapsed >= 0.05
        let arc1On  = elapsed >= 0.16
        let arc2On  = elapsed >= 0.28
        let arc3On  = elapsed >= 0.40

        ZStack {
            // Outer arc
            WifiArc(radius: 10.5)
                .stroke(arc3On ? activeColor : .white.opacity(0.18), style: StrokeStyle(lineWidth: 2.0, lineCap: .round))
            // Middle arc
            WifiArc(radius: 7.0)
                .stroke(arc2On ? activeColor : .white.opacity(0.18), style: StrokeStyle(lineWidth: 2.0, lineCap: .round))
            // Inner arc
            WifiArc(radius: 3.6)
                .stroke(arc1On ? activeColor : .white.opacity(0.18), style: StrokeStyle(lineWidth: 2.0, lineCap: .round))
            // Base dot
            Circle()
                .fill(dotOn ? activeColor : .white.opacity(0.18))
                .frame(width: 2.6, height: 2.6)
                .offset(y: 6.0)
        }
        .frame(width: 20, height: 18)
        .offset(y: -1.5)
    }
}

private struct WifiArc: Shape {
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let center = CGPoint(x: rect.midX, y: rect.midY + 6.0)
        path.addArc(
            center: center,
            radius: radius,
            startAngle: .degrees(-135),
            endAngle: .degrees(-45),
            clockwise: false
        )
        return path
    }
}

// MARK: - 4. Apple-Style AirDrop Drop Zone & Concentric Sonar Animation

private struct AppleAirDropBanner: View {
    let isDragging: Bool
    let sentFileCount: Int?
    private let startDate = Date()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0)) { context in
            let t = max(0, context.date.timeIntervalSince(startDate))
            let sonar1 = (t * 0.75).truncatingRemainder(dividingBy: 1.0)
            let sonar2 = ((t * 0.75) + 0.5).truncatingRemainder(dividingBy: 1.0)
            let ringP = min(t / 0.52, 1.0)
            let ringEased = 1.0 - pow(1.0 - ringP, 3.0)

            HStack(spacing: 14) {
                // Concentric Apple AirDrop sonar glyph
                ZStack {
                    if isDragging {
                        Circle()
                            .stroke(ApplePalette.blue.opacity((1.0 - sonar1) * 0.55), lineWidth: 1.6)
                            .frame(width: 24 + sonar1 * 28, height: 24 + sonar1 * 28)

                        Circle()
                            .stroke(ApplePalette.blue.opacity((1.0 - sonar2) * 0.38), lineWidth: 1.3)
                            .frame(width: 24 + sonar2 * 28, height: 24 + sonar2 * 28)
                    }

                    Circle()
                        .fill(ApplePalette.blue.opacity(isDragging ? 0.16 : 0.12))
                        .frame(width: 38, height: 38)

                    AirDropConcentricGlyph(color: ApplePalette.blue)
                        .frame(width: 20, height: 20)
                }
                .frame(width: 48, height: 48)

                VStack(alignment: .leading, spacing: 2) {
                    Text("AirDrop")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.96))

                    if let count = sentFileCount {
                        Text(count == 1 ? "Sharing 1 item…" : "Sharing \(count) items…")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.55))
                    } else {
                        Text("Drop files to share via AirDrop")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                }

                Spacer(minLength: 6)

                if sentFileCount != nil {
                    AppleCompletionRing(progress: ringEased, color: ApplePalette.blue, showCheck: true)
                } else {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(ApplePalette.blue.opacity(0.9))
                        .offset(y: CGFloat(sin(t * 4.5) * 2.5))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(.white.opacity(isDragging ? 0.05 : 0.02))
                    .overlay(
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .strokeBorder(
                                isDragging ? ApplePalette.blue.opacity(0.55) : .white.opacity(0.10),
                                style: StrokeStyle(lineWidth: 1.2, dash: isDragging ? [5, 4] : [])
                            )
                    )
            )
        }
    }
}

/// Crisp Apple AirDrop concentric open-bottom arcs glyph.
private struct AirDropConcentricGlyph: View {
    let color: Color

    var body: some View {
        ZStack {
            ForEach([9.5, 6.2, 3.0], id: \.self) { radius in
                AirDropArc(radius: radius)
                    .stroke(color, style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
            }
            Circle()
                .fill(color)
                .frame(width: 2.6, height: 2.6)
        }
    }
}

private struct AirDropArc: Shape {
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let center = CGPoint(x: rect.midX, y: rect.midY)
        path.addArc(
            center: center,
            radius: radius,
            startAngle: .degrees(135),
            endAngle: .degrees(405),
            clockwise: false
        )
        return path
    }
}

/// Low-power 4-bar waveform visualizer (pauses at 0 Hz when music is paused).
private struct MiniEqualizerView: View {
    let isPlaying: Bool
    let color: Color

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 10.0, paused: !isPlaying)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 2.2) {
                ForEach(0..<4, id: \.self) { idx in
                    let h: CGFloat = isPlaying ? barHeight(index: idx, time: t) : 3.5
                    Capsule()
                        .fill(color)
                        .frame(width: 2.6, height: h)
                }
            }
            .frame(width: 18, height: 14)
        }
    }

    private func barHeight(index: Int, time: Double) -> CGFloat {
        let speeds: [Double] = [5.4, 7.1, 6.2, 4.8]
        let phases: [Double] = [0.0, 1.3, 2.7, 4.1]
        let wave = (sin(time * speeds[index] + phases[index]) + 1.0) * 0.5
        return 3.5 + CGFloat(wave) * 10.5
    }
}
