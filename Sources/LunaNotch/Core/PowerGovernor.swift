import AppKit
import Combine
import Foundation
import IOKit.ps

/// Pure event-driven Power & Occlusion Governor (0% idle CPU).
/// Tracks display sleep, system sleep, screen lock, AC vs. Battery power,
/// macOS Low Power Mode, and fullscreen space occlusion so LunaNotch can freeze
/// desktop widgets, WebViews, timers, and animations whenever they are invisible
/// or power is constrained.
final class PowerGovernor: ObservableObject {
    @Published private(set) var isDisplayAsleep: Bool = false
    @Published private(set) var isScreenLocked: Bool = false
    @Published private(set) var isOnBattery: Bool = false
    @Published private(set) var isLowPowerMode: Bool = false
    @Published private(set) var isFullscreenAppActive: Bool = false

    private let settings: LunaNotchSettings
    private var cancellables = Set<AnyCancellable>()
    private var powerRunLoopSource: CFRunLoopSource?

    init(settings: LunaNotchSettings = .shared) {
        self.settings = settings
        self.isLowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        readInitialPowerSource()
        setupObservers()
        evaluateFullscreenState()
    }

    deinit {
        if let src = powerRunLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .defaultMode)
        }
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
    }

    /// True when desktop widgets cannot be seen or should not burn any energy.
    var shouldPauseDesktopWidgets: Bool {
        if isDisplayAsleep || isScreenLocked {
            return true
        }
        if isFullscreenAppActive && settings.pauseWidgetsInFullscreen {
            return true
        }
        if isLowPowerMode && settings.pauseWidgetsInLowPowerMode {
            return true
        }
        return false
    }

    /// True when the Dynamic Island notch should hide (fullscreen media/apps).
    var shouldHideNotch: Bool {
        isFullscreenAppActive && settings.hideNotchInFullscreen
    }

    /// Multiplier applied to widget refresh intervals (higher = fewer wakeups = longer battery life).
    var widgetRefreshMultiplier: Double {
        if isLowPowerMode {
            return 4.0
        }
        switch settings.powerProfile {
        case .eco:
            return max(3.0, settings.batteryRefreshMultiplier)
        case .performance:
            return 1.0
        case .automatic:
            return isOnBattery ? max(1.0, settings.batteryRefreshMultiplier) : 1.0
        }
    }

    /// True when animations/shaders should step down to save GPU power.
    var shouldReduceMotionAndGPU: Bool {
        isLowPowerMode || settings.powerProfile == .eco || isDisplayAsleep
    }

    /// Human-readable status summary for the Settings / Menu UI.
    var powerStatusSummary: String {
        if isDisplayAsleep { return "Display Asleep (0 Hz)" }
        if isScreenLocked { return "Locked (Widgets Frozen)" }
        if isLowPowerMode { return "Low Power Mode (Throttled)" }
        if isFullscreenAppActive && settings.pauseWidgetsInFullscreen {
            return "Fullscreen Active (Widgets Paused)"
        }
        if isOnBattery {
            let mult = Int(widgetRefreshMultiplier.rounded())
            return "On Battery (\(mult)x Refresh Coalescing)"
        }
        return "AC Power (Optimal)"
    }

    // MARK: - Event-Driven Observers (Zero Polling)

    private func setupObservers() {
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(self, selector: #selector(handleDisplaySleep), name: NSWorkspace.screensDidSleepNotification, object: nil)
        ws.addObserver(self, selector: #selector(handleDisplayWake), name: NSWorkspace.screensDidWakeNotification, object: nil)
        ws.addObserver(self, selector: #selector(handleDisplaySleep), name: NSWorkspace.willSleepNotification, object: nil)
        ws.addObserver(self, selector: #selector(handleDisplayWake), name: NSWorkspace.didWakeNotification, object: nil)
        ws.addObserver(self, selector: #selector(handleSpaceOrAppChange), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        ws.addObserver(self, selector: #selector(handleSpaceOrAppChange), name: NSWorkspace.didActivateApplicationNotification, object: nil)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleLowPowerModeChange),
            name: .NSProcessInfoPowerStateDidChange,
            object: nil
        )

        let dnc = DistributedNotificationCenter.default()
        dnc.addObserver(self, selector: #selector(handleScreenLocked), name: NSNotification.Name("com.apple.screenIsLocked"), object: nil)
        dnc.addObserver(self, selector: #selector(handleScreenUnlocked), name: NSNotification.Name("com.apple.screenIsUnlocked"), object: nil)

        setupIOPowerSourceCallback()
    }

    @objc private func handleDisplaySleep() {
        DispatchQueue.main.async { self.isDisplayAsleep = true }
    }

    @objc private func handleDisplayWake() {
        DispatchQueue.main.async {
            self.isDisplayAsleep = false
            self.evaluateFullscreenState()
        }
    }

    @objc private func handleScreenLocked() {
        DispatchQueue.main.async { self.isScreenLocked = true }
    }

    @objc private func handleScreenUnlocked() {
        DispatchQueue.main.async {
            self.isScreenLocked = false
            self.evaluateFullscreenState()
        }
    }

    @objc private func handleLowPowerModeChange() {
        let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        DispatchQueue.main.async { self.isLowPowerMode = lowPower }
    }

    @objc private func handleSpaceOrAppChange() {
        // Delay slightly so macOS finishes space transition before inspecting window bounds
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
            self?.evaluateFullscreenState()
        }
    }

    private func setupIOPowerSourceCallback() {
        let context = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())
        guard let source = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            let gov = Unmanaged<PowerGovernor>.fromOpaque(ctx).takeUnretainedValue()
            DispatchQueue.main.async {
                gov.readInitialPowerSource()
            }
        }, context)?.takeRetainedValue() else { return }

        powerRunLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
    }

    private func readInitialPowerSource() {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef] else {
            isOnBattery = false
            return
        }
        for ps in list {
            guard let desc = IOPSGetPowerSourceDescription(snapshot, ps)?.takeUnretainedValue() as? [String: Any],
                  let type = desc[kIOPSTypeKey] as? String,
                  type == kIOPSInternalBatteryType else {
                continue
            }
            let stateStr = desc[kIOPSPowerSourceStateKey] as? String ?? ""
            let onBattery = (stateStr != kIOPSACPowerValue)
            if onBattery != isOnBattery {
                isOnBattery = onBattery
            }
            return
        }
        isOnBattery = false
    }

    /// Lightweight one-shot check invoked only on space/app activation transitions.
    /// Checks if the frontmost normal application has an on-screen window covering the full display.
    private func evaluateFullscreenState() {
        guard let frontApp = NSWorkspace.shared.frontmostApplication,
              frontApp.bundleIdentifier != Bundle.main.bundleIdentifier,
              let screen = NSScreen.main else {
            if isFullscreenAppActive { isFullscreenAppActive = false }
            return
        }

        let frontPID = frontApp.processIdentifier
        let screenSize = screen.frame.size
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let infoList = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
            return
        }

        var foundFullscreen = false
        for win in infoList {
            guard let ownerPID = win[kCGWindowOwnerPID as String] as? pid_t,
                  ownerPID == frontPID,
                  let layer = win[kCGWindowLayer as String] as? Int,
                  layer == 0,
                  let boundsDict = win[kCGWindowBounds as String] as? [String: CGFloat],
                  let width = boundsDict["Width"],
                  let height = boundsDict["Height"] else {
                continue
            }
            if width >= screenSize.width - 2 && height >= screenSize.height - 2 {
                foundFullscreen = true
                break
            }
        }

        if foundFullscreen != isFullscreenAppActive {
            isFullscreenAppActive = foundFullscreen
        }
    }
}
