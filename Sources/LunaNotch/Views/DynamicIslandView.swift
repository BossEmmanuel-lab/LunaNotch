import AppKit
import SwiftUI

/// LunaNotch's Dynamic Island shape: concave top shoulders hugging the top bezel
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
    @Published var selectedTab: NotchTab = .home
    @Published var showCameraMirror: Bool = false
    @Published var showFocusTimer: Bool = false
    @Published var showScratchpad: Bool = false
    @Published var showQuickSharePicker: Bool = false
    @Published var pendingQuickShareFiles: [URL] = []
    private var collapseWorkItem: DispatchWorkItem?
    var onExpandedChange: ((Bool) -> Void)?
    var onAirDropStateChange: (() -> Void)?

    func setHovering(_ hovering: Bool) {
        collapseWorkItem?.cancel()
        if hovering {
            if !isExpanded {
                withAnimation(.spring(response: 0.42, dampingFraction: 0.8, blendDuration: 0)) {
                    isExpanded = true
                }
                onExpandedChange?(true)
            }
        } else {
            let item = DispatchWorkItem { [weak self] in
                guard let self, !self.isScrubbing, !self.isDraggingFile else { return }
                withAnimation(.spring(response: 0.45, dampingFraction: 1.0, blendDuration: 0)) {
                    self.isExpanded = false
                    self.showCameraMirror = false
                    self.showQuickSharePicker = false
                }
                self.onExpandedChange?(false)
            }
            collapseWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.30, execute: item)
        }
    }

    func setFileDragging(_ dragging: Bool) {
        guard dragging != isDraggingFile else { return }
        isDraggingFile = dragging
        if dragging {
            selectedTab = .shelf
            setHovering(true)
        }
        onAirDropStateChange?()
    }
}

struct DynamicIslandView: View {
    @ObservedObject var music: MusicController
    @ObservedObject var systemHUD: SystemHUDMonitor
    @ObservedObject var interaction: IslandInteractionState
    @ObservedObject var settings: LunaNotchSettings
    @ObservedObject var shelf: ShelfManager
    @ObservedObject var calendar: CalendarService
    @ObservedObject var hudController: HardwareHUDController
    @ObservedObject var cameraMirror: CameraMirrorService
    @ObservedObject var quickShare: QuickShareService
    @ObservedObject var clipboard: ClipboardManager
    @ObservedObject var scratchpad: ScratchpadManager
    @ObservedObject var focusTimer: FocusTimerService
    let notchWidth: CGFloat
    let notchHeight: CGFloat
    let hasHardwareNotch: Bool
    let onOpenSettings: () -> Void

    @Namespace private var tabNamespace

    private var hasTrack: Bool { music.track.source != .none }
    private var hasTimerEar: Bool { focusTimer.isRunning || focusTimer.isCompleted }
    private var hasCompactActivity: Bool { hasTrack || hasTimerEar }
    private var hasAlert: Bool {
        systemHUD.activeAlert != nil
            || hudController.activeHUD != nil
            || quickShare.activeTransfer != nil
            || calendar.imminentMeeting != nil
    }

    private var availableTabs: [NotchTab] {
        var tabs: [NotchTab] = [.home]
        if settings.enableShelf { tabs.append(.shelf) }
        if settings.enableClipboard { tabs.append(.clipboard) }
        return tabs
    }

    // Exact boring.notch corner radii: opened (top: 19, bottom: 24), closed (top: 6, bottom: 14)
    private var topRadius: CGFloat {
        (interaction.isExpanded || hasAlert) ? 19 : 6
    }

    private var bottomRadius: CGFloat {
        (interaction.isExpanded || hasAlert) ? 24 : 14
    }

    // Exact boring.notch dimensions: open = 640 x 190
    private var targetWidth: CGFloat {
        if interaction.isExpanded {
            return 640
        }
        if quickShare.activeTransfer != nil {
            return 420
        }
        if hasAlert {
            return 348
        }
        if hasCompactActivity {
            return max(notchWidth + 104, 286)
        }
        return hasHardwareNotch ? max(notchWidth, 180) : 148
    }

    private var targetHeight: CGFloat {
        if interaction.isExpanded {
            return 190
        }
        if quickShare.activeTransfer != nil {
            return hasHardwareNotch ? max(notchHeight + 68, 100) : 86
        }
        if hasAlert {
            return hasHardwareNotch ? max(notchHeight + 56, 88) : 76
        }
        return hasHardwareNotch ? max(notchHeight, 32) : 30
    }

    var body: some View {
        let openAnim = Animation.spring(response: 0.42, dampingFraction: 0.8, blendDuration: 0)
        let closeAnim = Animation.spring(response: 0.45, dampingFraction: 1.0, blendDuration: 0)

        ZStack(alignment: .top) {
            Color.clear

            ZStack(alignment: .top) {
                NotchShape(topCornerRadius: topRadius, bottomCornerRadius: bottomRadius)
                    .fill(Color.black)
                    .overlay(alignment: .top) {
                        Rectangle()
                            .fill(Color.black)
                            .frame(height: 1)
                            .padding(.horizontal, topRadius)
                    }
                    .shadow(
                        color: (interaction.isExpanded || hasAlert) ? .black.opacity(0.7) : .clear,
                        radius: 6,
                        x: 0,
                        y: 4
                    )

                if let transfer = quickShare.activeTransfer {
                    quickShareBanner(transfer)
                        .transition(.opacity)
                } else if interaction.isExpanded {
                    expandedContent
                        .frame(width: targetWidth, height: targetHeight)
                        .transition(.opacity)
                } else if let metric = hudController.activeHUD {
                    hardwareHUDBanner(metric)
                        .transition(.opacity)
                } else if let meeting = calendar.imminentMeeting {
                    meetingBanner(meeting)
                        .transition(.opacity)
                } else if let alert = systemHUD.activeAlert {
                    appleAlertBanner(alert)
                        .transition(.opacity)
                } else if hasCompactActivity {
                    compactMusicContent
                        .transition(.opacity)
                }
            }
            .frame(width: targetWidth, height: targetHeight)
            .clipShape(NotchShape(topCornerRadius: topRadius, bottomCornerRadius: bottomRadius))
            .contentShape(NotchShape(topCornerRadius: topRadius, bottomCornerRadius: bottomRadius))
            .onHover { hovering in
                interaction.setHovering(hovering)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(interaction.isExpanded ? openAnim : closeAnim, value: interaction.isExpanded)
        .animation(openAnim, value: hasCompactActivity)
        .animation(openAnim, value: systemHUD.activeAlert)
        .animation(.smooth(duration: 0.22), value: hudController.activeHUD)
        .animation(openAnim, value: quickShare.activeTransfer)
        .animation(openAnim, value: calendar.imminentMeeting)
    }

    private func meetingBanner(_ event: LunaNotchCalendarEvent) -> some View {
        let topPad: CGFloat = hasHardwareNotch ? max(notchHeight + 6, 36) : 14
        return ImminentMeetingBanner(event: event, onDismiss: { calendar.dismissImminentMeeting() })
            .padding(.top, topPad)
            .padding(.horizontal, 28)
            .padding(.bottom, 12)
    }

    private func quickShareBanner(_ transfer: QuickShareTransfer) -> some View {
        let topPad: CGFloat = hasHardwareNotch ? max(notchHeight + 6, 36) : 14
        return QuickShareTransferBanner(
            transfer: transfer,
            onAccept: { quickShare.acceptTransfer(transfer) },
            onDecline: { quickShare.declineTransfer(transfer) }
        )
        .padding(.top, topPad)
        .padding(.horizontal, 28)
        .padding(.bottom, 12)
    }

    private func hardwareHUDBanner(_ metric: SystemHUDMetric) -> some View {
        let topPad: CGFloat = hasHardwareNotch ? max(notchHeight + 6, 36) : 14
        return HardwareHUDBanner(metric: metric)
            .padding(.top, topPad)
            .padding(.horizontal, 28)
            .padding(.bottom, 12)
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

    // MARK: - Compact Pill: Music / Focus Timer Ears

    private var compactMusicContent: some View {
        HStack(spacing: 0) {
            Group {
                if hasTrack {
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
                } else {
                    Image(systemName: "timer")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: 20, height: 20)
                }
            }
            .padding(.leading, 24)

            Spacer(minLength: hasHardwareNotch ? notchWidth : 24)

            if hasTimerEar {
                Text(focusTimer.isCompleted ? "Done" : focusTimer.formattedRemaining)
                    .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.92))
                    .padding(.trailing, 20)
            } else {
                MiniEqualizerView(
                    isPlaying: music.isPlaying,
                    color: Color(nsColor: music.accentColor)
                )
                .frame(width: 18, height: 14)
                .padding(.trailing, 24)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Expanded Notch (boring.notch 1-to-1 Header + Body)

    private var expandedContent: some View {
        VStack(spacing: 14) {
            // BoringHeader: Left = TabSelectionView, Center = hardware notch spacer, Right = Mirror + Settings icons
            HStack(spacing: 0) {
                HStack(spacing: 2) {
                    ForEach(availableTabs) { tab in
                        let isSelected = interaction.selectedTab == tab
                        Button {
                            withAnimation(.smooth) {
                                interaction.selectedTab = tab
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: tab.icon)
                                    .font(.system(size: 10.5, weight: .medium))
                                Text(tab.rawValue)
                                    .font(.system(size: 11, weight: .medium, design: .rounded))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(isSelected ? .white : .gray)
                            .padding(.horizontal, 8)
                            .frame(height: 24)
                            .background {
                                if isSelected {
                                    Capsule()
                                        .fill(Color(nsColor: .secondarySystemFill))
                                        .matchedGeometryEffect(id: "capsule", in: tabNamespace)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .fixedSize(horizontal: true, vertical: false)

                Spacer(minLength: hasHardwareNotch ? max(notchWidth - 40, 80) : 16)

                HStack(spacing: 4) {
                    Button {
                        withAnimation(.smooth) {
                            interaction.showFocusTimer.toggle()
                            if interaction.showFocusTimer {
                                interaction.showCameraMirror = false
                                interaction.selectedTab = .home
                            }
                        }
                    } label: {
                        Image(systemName: "timer")
                            .font(.system(size: 12.5))
                            .foregroundStyle((interaction.showFocusTimer || focusTimer.isRunning) ? .white : .gray)
                            .frame(width: 26, height: 26)
                    }
                    .buttonStyle(.plain)
                    .help("Focus Timer")

                    Menu {
                        ForEach(systemHUD.outputDevices) { dev in
                            Button {
                                systemHUD.selectOutputDevice(dev)
                            } label: {
                                if systemHUD.activeAudioDevice?.id == dev.id {
                                    Text("✓ \(dev.name)")
                                } else {
                                    Text(dev.name)
                                }
                            }
                        }
                    } label: {
                        Image(systemName: systemHUD.activeAudioDevice?.iconName ?? "speaker.wave.2")
                            .font(.system(size: 12))
                            .foregroundStyle(.gray)
                            .frame(width: 26, height: 26)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .frame(width: 26, height: 26)
                    .help("Audio Output")

                    Button {
                        systemHUD.toggleMicMute()
                    } label: {
                        Image(systemName: systemHUD.isMicMuted ? "mic.slash.fill" : "mic.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(systemHUD.isMicMuted ? .white : .gray)
                            .frame(width: 26, height: 26)
                    }
                    .buttonStyle(.plain)
                    .help(systemHUD.isMicMuted ? "Unmute Microphone" : "Mute Microphone")

                    if settings.enableCameraMirror {
                        Button {
                            withAnimation(.smooth) {
                                interaction.showCameraMirror.toggle()
                                if interaction.showCameraMirror {
                                    interaction.showFocusTimer = false
                                    interaction.selectedTab = .home
                                }
                            }
                        } label: {
                            Image(systemName: "web.camera")
                                .font(.system(size: 12.5))
                                .foregroundStyle(interaction.showCameraMirror ? .white : .gray)
                                .frame(width: 26, height: 26)
                        }
                        .buttonStyle(.plain)
                        .help("Camera Mirror")
                    }

                    Button(action: onOpenSettings) {
                        Image(systemName: "gear")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.gray)
                            .frame(width: 26, height: 26)
                    }
                    .buttonStyle(.plain)
                    .help("LunaNotch Settings")
                }
            }
            .frame(height: 28)

            Group {
                switch interaction.selectedTab {
                case .home:
                    HStack(spacing: 16) {
                        homeMusicContent
                            .frame(maxWidth: .infinity)

                        if interaction.showFocusTimer {
                            NotchFocusTimerView(timer: focusTimer)
                                .frame(width: 175)
                        } else if interaction.showCameraMirror && settings.enableCameraMirror {
                            NotchMirrorTabView(camera: cameraMirror)
                                .frame(width: 145)
                        } else if settings.enableCalendarInNotch {
                            NotchCalendarColumnView(calendar: calendar)
                                .frame(width: 165)
                        }
                    }
                case .shelf:
                    NotchShelfTabView(
                        shelf: shelf,
                        quickShare: quickShare,
                        enableQuickShare: settings.enableQuickShare,
                        showQuickSharePicker: interaction.showQuickSharePicker,
                        pendingQuickShareFiles: interaction.pendingQuickShareFiles,
                        onOpenQuickShare: { urls in
                            interaction.pendingQuickShareFiles = urls
                            withAnimation(.smooth) {
                                interaction.showQuickSharePicker = true
                            }
                        },
                        onCloseQuickShare: {
                            interaction.pendingQuickShareFiles = []
                            withAnimation(.smooth) {
                                interaction.showQuickSharePicker = false
                            }
                        }
                    )
                case .clipboard:
                    NotchClipboardTabView(
                        clipboard: clipboard,
                        scratchpad: scratchpad,
                        showNotes: interaction.showScratchpad,
                        onToggleNotes: { show in
                            withAnimation(.smooth) {
                                interaction.showScratchpad = show
                            }
                        }
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.top, 8)
        .padding(.horizontal, 36)
        .padding(.bottom, 22)
    }

    private var homeMusicContent: some View {
        Group {
            if hasTrack {
                HStack(spacing: 12) {
                    ZStack {
                        if let art = music.artwork {
                            Image(nsImage: art)
                                .resizable()
                                .aspectRatio(contentMode: .fill)
                                .frame(width: 82, height: 82)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        } else {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(.white.opacity(0.1))
                                .frame(width: 82, height: 82)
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

                        HStack(spacing: 8) {
                            Button { music.toggleShuffle() } label: {
                                Image(systemName: "shuffle")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(music.isShuffled ? Color(nsColor: music.accentColor) : .white.opacity(0.45))
                                    .frame(width: 18, height: 20)
                            }
                            .buttonStyle(.plain)
                            .help("Shuffle")

                            Button { music.previousTrack() } label: {
                                Image(systemName: "backward.fill")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.88))
                                    .frame(width: 22, height: 22)
                            }
                            .buttonStyle(.plain)

                            Button { music.togglePlayPause() } label: {
                                Image(systemName: music.isPlaying ? "pause.fill" : "play.fill")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 24, height: 22)
                            }
                            .buttonStyle(.plain)

                            Button { music.nextTrack() } label: {
                                Image(systemName: "forward.fill")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.88))
                                    .frame(width: 22, height: 22)
                            }
                            .buttonStyle(.plain)

                            Button { music.cycleRepeat() } label: {
                                Image(systemName: music.repeatMode.iconName)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(music.repeatMode != .off ? Color(nsColor: music.accentColor) : .white.opacity(0.45))
                                    .frame(width: 18, height: 20)
                            }
                            .buttonStyle(.plain)
                            .help("Repeat")

                            Button { music.toggleFavorite() } label: {
                                Image(systemName: music.isFavorite ? "heart.fill" : "heart")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(music.isFavorite ? .pink : .white.opacity(0.45))
                                    .frame(width: 18, height: 20)
                            }
                            .buttonStyle(.plain)
                            .help("Favorite")

                            Spacer(minLength: 4)

                            HStack(spacing: 4) {
                                Image(systemName: music.systemVolume <= 0.01 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                    .font(.system(size: 9))
                                    .foregroundStyle(.white.opacity(0.55))
                                Slider(
                                    value: Binding(
                                        get: { Double(music.systemVolume) },
                                        set: { music.setSystemVolume(Float($0)) }
                                    ),
                                    in: 0...1
                                )
                                .controlSize(.mini)
                                .frame(width: 48)
                                .tint(.white.opacity(0.85))
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .padding(.vertical, 6)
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
                .padding(.vertical, 6)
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

/// Zero-CPU 4-bar waveform visualizer powered purely by CoreAnimation `CALayer` GPU transforms.
/// Eliminates SwiftUI `TimelineView` main-thread wakeups completely (0.0% app CPU while playing).
private struct MiniEqualizerView: NSViewRepresentable {
    let isPlaying: Bool
    let color: Color

    func makeNSView(context: Context) -> EqualizerHostView {
        EqualizerHostView(frame: NSRect(x: 0, y: 0, width: 18, height: 14))
    }

    func updateNSView(_ nsView: EqualizerHostView, context: Context) {
        nsView.configure(isPlaying: isPlaying, color: NSColor(color))
    }
}

private final class EqualizerHostView: NSView {
    private var barLayers: [CALayer] = []
    private var currentlyPlaying: Bool = false
    private var lastColor: CGColor?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        setupBars()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
        setupBars()
    }

    override var intrinsicContentSize: NSSize { NSSize(width: 18, height: 14) }

    override func layout() {
        super.layout()
        let barW: CGFloat = 2.6
        let gap: CGFloat = 2.2
        let fullH: CGFloat = 14.0
        let totalW = CGFloat(barLayers.count) * barW + CGFloat(max(barLayers.count - 1, 0)) * gap
        let startX = (bounds.width - totalW) / 2.0
        let midY = bounds.midY

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, bar) in barLayers.enumerated() {
            let x = startX + CGFloat(i) * (barW + gap)
            bar.bounds = CGRect(x: 0, y: 0, width: barW, height: fullH)
            bar.position = CGPoint(x: x + barW / 2.0, y: midY)
        }
        CATransaction.commit()
    }

    private func setupBars() {
        let barW: CGFloat = 2.6
        let fullH: CGFloat = 14.0
        for _ in 0..<4 {
            let bar = CALayer()
            bar.bounds = CGRect(x: 0, y: 0, width: barW, height: fullH)
            bar.cornerRadius = barW / 2.0
            bar.transform = CATransform3DMakeScale(1.0, 0.25, 1.0)
            layer?.addSublayer(bar)
            barLayers.append(bar)
        }
        needsLayout = true
    }

    func configure(isPlaying: Bool, color: NSColor) {
        let cg = color.cgColor
        if lastColor != cg {
            lastColor = cg
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for bar in barLayers { bar.backgroundColor = cg }
            CATransaction.commit()
        }

        guard isPlaying != currentlyPlaying else { return }
        currentlyPlaying = isPlaying

        let durations: [CFTimeInterval] = [0.58, 0.44, 0.52, 0.64]
        let offsets: [CFTimeInterval] = [0.0, 0.18, 0.31, 0.11]
        let minScales: [CGFloat] = [0.26, 0.30, 0.24, 0.28]
        let maxScales: [CGFloat] = [0.92, 1.00, 0.86, 0.96]

        for (i, bar) in barLayers.enumerated() {
            bar.removeAnimation(forKey: "eqPulse")
            if isPlaying {
                let anim = CABasicAnimation(keyPath: "transform.scale.y")
                anim.fromValue = minScales[i]
                anim.toValue = maxScales[i]
                anim.duration = durations[i]
                anim.beginTime = CACurrentMediaTime() - offsets[i]
                anim.autoreverses = true
                anim.repeatCount = .infinity
                anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                anim.isRemovedOnCompletion = false
                bar.add(anim, forKey: "eqPulse")
            } else {
                bar.transform = CATransform3DMakeScale(1.0, 0.25, 1.0)
            }
        }
    }
}
