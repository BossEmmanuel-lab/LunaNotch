import AppKit
import Combine
import IOKit.pwr_mgt
import QuartzCore
import SwiftUI

/// Non-activating borderless full-screen panel that hosts the unified Lock Screen
/// hero-morph canvas directly above macOS's `loginwindow` password screen.
final class LockScreenOverlayPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

/// Container view that restricts hit-testing to the compact music box rect while collapsed
/// so clicks anywhere else on the normal macOS Lock Screen pass cleanly to `loginwindow`.
private final class PassThroughLockHostView: NSView {
    var isExpandedProvider: () -> Bool = { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        if !isExpandedProvider() {
            let boxW = LockScreenMorphView.compactBoxWidth
            let boxH = LockScreenMorphView.compactBoxHeight
            let centerX = bounds.midX
            let centerY = bounds.height * LockScreenMorphView.compactBoxCenterYFromBottomRatio
            let boxRect = NSRect(
                x: centerX - boxW * 0.5,
                y: centerY - boxH * 0.5,
                width: boxW,
                height: boxH
            )
            guard boxRect.contains(point) else { return nil }
        }
        return super.hitTest(point)
    }
}

/// Manages LunaNotch's single-window Apple-style hero morph Lock Screen experience via private
/// SkyLight WindowServer space injection:
///
/// - One persistent full-screen transparent `NSPanel` on the primary display stays injected in
///   SkyLight's level-400 lock-screen space for the entire lock session.
/// - Because both the compact liquid-glass Music Box and the full-screen Ambient Display live in
///   the same SwiftUI view hierarchy with a shared `@Namespace`, expanding and collapsing run as
///   a continuous, interruptible 120fps `matchedGeometryEffect` spring morph with zero window swaps.
final class LockScreenOverlayController: NSObject, ObservableObject {
    private static let enabledKey = "lunanotch.lockScreenControlsEnabled"

    enum Stage {
        case hidden
        case compactBox
        case expandedAmbient
    }

    @Published var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey)
            if !isEnabled {
                hideAllPanels(ejectFromSkyLight: true)
            }
        }
    }

    @Published private(set) var isScreenLocked: Bool = false
    @Published private(set) var isDisplayAsleep: Bool = false
    @Published private(set) var isShowingPreview: Bool = false
    @Published private(set) var stage: Stage = .hidden

    /// Called whenever lock-screen overlay visibility, layout, or display sleep state changes so AppDelegate can adjust tick rate.
    var onActiveStateChange: (() -> Void)?

    var isOverlayVisible: Bool { stage != .hidden && !isDisplayAsleep }
    var isExpandedAmbient: Bool { stage == .expandedAmbient && !isDisplayAsleep }
    var layoutMode: AmbientLayoutMode { morphState.layoutMode }
    var isSkyLightAvailable: Bool { SkyLightSpaceInjector.shared.isAvailable }

    private let music: MusicController
    private let lyrics: LyricsService
    private let morphState = LockScreenMorphState()

    private var primaryPanel: LockScreenOverlayPanel?
    private var secondaryPanels: [LockScreenOverlayPanel] = []
    private var reassertWorkItem: DispatchWorkItem?
    private var secondaryFadeCleanup: DispatchWorkItem?
    private var isInjectedInSkyLight: Bool = false
    private var isLockSession: Bool = false
    private var displaySleepAssertionID: IOPMAssertionID = 0
    private var cancellables = Set<AnyCancellable>()

    init(music: MusicController, lyrics: LyricsService) {
        self.music = music
        self.lyrics = lyrics
        self.isEnabled = UserDefaults.standard.object(forKey: Self.enabledKey) as? Bool ?? true
        super.init()
        registerObservers()
        music.$isPlaying
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.syncDisplaySleepAssertion()
            }
            .store(in: &cancellables)
    }

    deinit {
        shutdown()
    }

    // MARK: - Public Controls

    func togglePreview() {
        if isShowingPreview {
            hideAllPanels(ejectFromSkyLight: false)
        } else {
            showUnifiedLockOverlay(forLockScreen: false)
        }
    }

    func shutdown() {
        releaseDisplaySleepAssertion()
        reassertWorkItem?.cancel()
        secondaryFadeCleanup?.cancel()
        DistributedNotificationCenter.default().removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        hideAllPanels(ejectFromSkyLight: true)
        SkyLightSpaceInjector.shared.teardown()
    }

    // MARK: - System Lock / Unlock / Wake Observers

    private func registerObservers() {
        let dist = DistributedNotificationCenter.default()
        dist.addObserver(
            self,
            selector: #selector(handleScreenLocked),
            name: NSNotification.Name("com.apple.screenIsLocked"),
            object: nil
        )
        dist.addObserver(
            self,
            selector: #selector(handleScreenUnlocked),
            name: NSNotification.Name("com.apple.screenIsUnlocked"),
            object: nil
        )

        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(
            self,
            selector: #selector(handleScreensDidSleep),
            name: NSWorkspace.screensDidSleepNotification,
            object: nil
        )
        ws.addObserver(
            self,
            selector: #selector(handleScreensDidWake),
            name: NSWorkspace.screensDidWakeNotification,
            object: nil
        )
    }

    @objc private func handleScreenLocked() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isScreenLocked = true
            self.isDisplayAsleep = false
            guard self.isEnabled else { return }
            self.showUnifiedLockOverlay(forLockScreen: true)
        }
    }

    @objc private func handleScreenUnlocked() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isScreenLocked = false
            self.isDisplayAsleep = false
            self.hideAllPanels(ejectFromSkyLight: true)
        }
    }

    @objc private func handleScreensDidSleep() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isDisplayAsleep = true
            self.onActiveStateChange?()
        }
    }

    @objc private func handleScreensDidWake() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isDisplayAsleep = false
            self.onActiveStateChange?()
            guard self.isScreenLocked, self.isEnabled else { return }
            if let primary = self.primaryPanel {
                SkyLightSpaceInjector.shared.refreshLockScreenSpace()
                primary.orderFrontRegardless()
                for sec in self.secondaryPanels {
                    sec.orderFrontRegardless()
                }
            } else {
                self.showUnifiedLockOverlay(forLockScreen: true)
            }
        }
    }

    // MARK: - Single Persistent Full-Screen Morph Canvas

    private func showUnifiedLockOverlay(forLockScreen: Bool) {
        reassertWorkItem?.cancel()
        secondaryFadeCleanup?.cancel()
        hideAllPanels(ejectFromSkyLight: true)

        guard let screen = targetScreen() else { return }
        let frame = screen.frame

        morphState.isExpanded = false
        morphState.isVisible = false
        morphState.isScrubbing = false
        morphState.showHUD = false

        let shieldingLevel = max(
            Int(CGWindowLevelForKey(.screenSaverWindow)),
            Int(CGShieldingWindowLevel())
        )
        let targetLevel = forLockScreen
            ? NSWindow.Level(rawValue: shieldingLevel)
            : NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.maximumWindow)))

        let p = LockScreenOverlayPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false,
            screen: screen
        )
        p.level = targetLevel
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        p.animationBehavior = .none
        p.hidesOnDeactivate = false
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.ignoresMouseEvents = false
        p.acceptsMouseMovedEvents = true
        p.isMovableByWindowBackground = false
        p.isReleasedWhenClosed = false
        p.setFrame(frame, display: true)

        let rootView = LockScreenMorphView(
            music: music,
            lyrics: lyrics,
            morph: morphState,
            topNotchInset: screen.safeAreaInsets.top,
            isPreview: !forLockScreen,
            onExpandChange: { [weak self] expanded in
                self?.handleExpandStateChanged(expanded)
            },
            onLayoutChange: { [weak self] _ in
                self?.onActiveStateChange?()
            },
            onDismissPreview: { [weak self] in
                self?.hideAllPanels(ejectFromSkyLight: false)
            }
        )

        let hosting = NSHostingView(rootView: rootView)
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        hosting.frame = NSRect(origin: .zero, size: frame.size)
        hosting.autoresizingMask = [.width, .height]

        let container = PassThroughLockHostView(frame: NSRect(origin: .zero, size: frame.size))
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.clear.cgColor
        container.isExpandedProvider = { [weak self] in
            self?.morphState.isExpanded ?? false
        }
        container.addSubview(hosting)

        p.contentView = container

        self.primaryPanel = p
        self.isLockSession = forLockScreen
        self.isShowingPreview = !forLockScreen
        self.stage = .compactBox

        p.orderFrontRegardless()

        if forLockScreen {
            isInjectedInSkyLight = SkyLightSpaceInjector.shared.inject(p)
            p.orderFrontRegardless()

            let work = DispatchWorkItem { [weak self, weak p] in
                guard let self, let p, self.isScreenLocked, self.primaryPanel === p else { return }
                if !self.isInjectedInSkyLight {
                    self.isInjectedInSkyLight = SkyLightSpaceInjector.shared.inject(p)
                } else {
                    SkyLightSpaceInjector.shared.refreshLockScreenSpace()
                }
                p.orderFrontRegardless()
            }
            reassertWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
        } else {
            isInjectedInSkyLight = false
        }

        // Gentle spring entrance for the compact music box
        DispatchQueue.main.async { [weak self] in
            withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) {
                self?.morphState.isVisible = true
            }
        }

        onActiveStateChange?()
    }

    // MARK: - Expand / Collapse Synchronization (Secondary Displays + Power Mode)

    private func handleExpandStateChanged(_ expanded: Bool) {
        stage = expanded ? .expandedAmbient : .compactBox
        syncDisplaySleepAssertion()
        onActiveStateChange?()

        if expanded {
            showSecondaryDisplayPanels()
        } else {
            hideSecondaryDisplayPanels()
        }
    }

    /// Prevents macOS `loginwindow` from turning off the display ONLY while the user
    /// has expanded the full-screen Lock Screen Ambient Player AND music is actively playing.
    /// Immediately releases the assertion when music pauses, collapses, unlocks, or shuts down.
    private func syncDisplaySleepAssertion() {
        let shouldKeepAwake = (stage == .expandedAmbient) && music.isPlaying
        if shouldKeepAwake {
            guard displaySleepAssertionID == 0 else { return }
            var assertionID: IOPMAssertionID = 0
            let result = IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                "LunaNotch Lock Screen Ambient Music Display" as CFString,
                &assertionID
            )
            if result == kIOReturnSuccess {
                displaySleepAssertionID = assertionID
            }
        } else {
            releaseDisplaySleepAssertion()
        }
    }

    private func releaseDisplaySleepAssertion() {
        guard displaySleepAssertionID != 0 else { return }
        IOPMAssertionRelease(displaySleepAssertionID)
        displaySleepAssertionID = 0
    }

    private func showSecondaryDisplayPanels() {
        secondaryFadeCleanup?.cancel()
        tearDownSecondaryPanels(ejectFromSkyLight: isLockSession)

        guard let primaryScreen = primaryPanel?.screen ?? targetScreen() else { return }
        let extraScreens = NSScreen.screens.filter { $0 != primaryScreen }
        guard !extraScreens.isEmpty else { return }

        let shieldingLevel = max(
            Int(CGWindowLevelForKey(.screenSaverWindow)),
            Int(CGShieldingWindowLevel())
        )
        let targetLevel = isLockSession
            ? NSWindow.Level(rawValue: shieldingLevel)
            : NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.maximumWindow)))

        var created: [LockScreenOverlayPanel] = []
        for screen in extraScreens {
            let frame = screen.frame
            let p = LockScreenOverlayPanel(
                contentRect: frame,
                styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                backing: .buffered,
                defer: false,
                screen: screen
            )
            p.level = targetLevel
            p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            p.animationBehavior = .none
            p.hidesOnDeactivate = false
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = false
            p.ignoresMouseEvents = false
            p.acceptsMouseMovedEvents = true
            p.isReleasedWhenClosed = false
            p.alphaValue = 0.0
            p.setFrame(frame, display: true)

            let view = SecondaryLockAmbientView(
                morph: morphState,
                music: music,
                lyrics: lyrics,
                topNotchInset: screen.safeAreaInsets.top,
                onCollapse: { [weak self] in
                    guard let self else { return }
                    self.morphState.restoreCursor()
                    withAnimation(.spring(response: 0.56, dampingFraction: 0.84, blendDuration: 0.15)) {
                        self.morphState.isExpanded = false
                    }
                    self.handleExpandStateChanged(false)
                }
            )
            p.contentView = NSHostingView(rootView: view)
            p.orderFrontRegardless()
            if isLockSession {
                _ = SkyLightSpaceInjector.shared.inject(p)
                p.orderFrontRegardless()
            }
            created.append(p)
        }

        secondaryPanels = created

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.40
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
            for p in created {
                p.animator().alphaValue = 1.0
            }
        }
    }

    private func hideSecondaryDisplayPanels() {
        secondaryFadeCleanup?.cancel()
        guard !secondaryPanels.isEmpty else { return }
        let closing = secondaryPanels

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.32
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1.0, 0.36, 1.0)
            for p in closing {
                p.animator().alphaValue = 0.0
            }
        }

        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.tearDownSecondaryPanels(ejectFromSkyLight: self.isLockSession)
        }
        secondaryFadeCleanup = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.34, execute: work)
    }

    private func tearDownSecondaryPanels(ejectFromSkyLight: Bool) {
        for p in secondaryPanels {
            if ejectFromSkyLight {
                SkyLightSpaceInjector.shared.eject(p)
            }
            p.orderOut(nil)
            p.close()
        }
        secondaryPanels.removeAll()
    }

    // MARK: - Full Teardown

    private func hideAllPanels(ejectFromSkyLight: Bool) {
        releaseDisplaySleepAssertion()
        reassertWorkItem?.cancel()
        reassertWorkItem = nil
        secondaryFadeCleanup?.cancel()
        secondaryFadeCleanup = nil

        morphState.restoreCursor()
        morphState.isExpanded = false
        morphState.isVisible = false

        tearDownSecondaryPanels(ejectFromSkyLight: ejectFromSkyLight || isInjectedInSkyLight)

        if let p = primaryPanel {
            if ejectFromSkyLight || isInjectedInSkyLight {
                SkyLightSpaceInjector.shared.eject(p)
            }
            p.orderOut(nil)
            p.close()
        }
        primaryPanel = nil
        isInjectedInSkyLight = false
        isLockSession = false
        isShowingPreview = false
        stage = .hidden
        onActiveStateChange?()
    }

    // MARK: - Screen Selection

    private func targetScreen() -> NSScreen? {
        if let notched = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) {
            return notched
        }
        return NSScreen.main ?? NSScreen.screens.first
    }
}

private struct SecondaryLockAmbientView: View {
    @ObservedObject var morph: LockScreenMorphState
    @ObservedObject var music: MusicController
    @ObservedObject var lyrics: LyricsService
    let topNotchInset: CGFloat
    let onCollapse: () -> Void

    var body: some View {
        AmbientDisplayView(
            music: music,
            lyrics: lyrics,
            layoutMode: $morph.layoutMode,
            topNotchInset: topNotchInset,
            requireTouchID: false,
            isSystemLockScreen: true,
            onUnlock: onCollapse
        )
    }
}
