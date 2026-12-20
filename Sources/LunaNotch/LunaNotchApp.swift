import AppKit
import Combine
import Foundation

@main
struct LunaNotchMain {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let settings = LunaNotchSettings.shared
    private var powerGovernor: PowerGovernor!
    private var statusItem: NSStatusItem!
    private var musicController: MusicController!
    private var lyricsService: LyricsService!
    private var systemHUD: SystemHUDMonitor!
    private var shelfManager: ShelfManager!
    private var calendarService: CalendarService!
    private var hudController: HardwareHUDController!
    private var cameraMirror: CameraMirrorService!
    private var quickShareService: QuickShareService!
    private var clipboardManager: ClipboardManager!
    private var scratchpadManager: ScratchpadManager!
    private var focusTimerService: FocusTimerService!
    private var widgetManager: DesktopWidgetManager!
    private var mascotManager: MascotManager!
    private var islandManager: DynamicIslandManager!
    private var lockScreenOverlay: LockScreenOverlayController!
    private var launchAtLogin: LaunchAtLoginManager!
    private var globalHotkey: GlobalHotkeyManager!
    private var updateChecker: UpdateChecker!
    private var onboardingController: OnboardingWindowController!
    private var settingsWindowController: SettingsWindowController!

    private var isIslandExpanded: Bool = false
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Enforce single instance: terminate any older running LunaNotch process
        if let bundleID = Bundle.main.bundleIdentifier {
            let myPID = ProcessInfo.processInfo.processIdentifier
            for other in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) where other.processIdentifier != myPID {
                other.terminate()
            }
        }

        powerGovernor = PowerGovernor(settings: settings)
        musicController = MusicController()
        lyricsService = LyricsService()
        systemHUD = SystemHUDMonitor()
        shelfManager = ShelfManager()
        calendarService = CalendarService(settings: settings)
        hudController = HardwareHUDController(settings: settings)
        cameraMirror = CameraMirrorService()
        quickShareService = QuickShareService(settings: settings, powerGovernor: powerGovernor)
        clipboardManager = ClipboardManager(settings: settings, powerGovernor: powerGovernor)
        scratchpadManager = ScratchpadManager()
        focusTimerService = FocusTimerService()
        widgetManager = DesktopWidgetManager(settings: settings, powerGovernor: powerGovernor)
        mascotManager = MascotManager(
            settings: settings,
            powerGovernor: powerGovernor,
            onOpenSettings: { [weak self] in
                self?.settingsWindowController.show(tab: .mascots)
            }
        )
        launchAtLogin = LaunchAtLoginManager()
        launchAtLogin.syncOnStartup()

        lockScreenOverlay = LockScreenOverlayController(music: musicController, lyrics: lyricsService)
        lockScreenOverlay.onActiveStateChange = { [weak self] in
            self?.syncPowerMode()
        }

        islandManager = DynamicIslandManager(
            music: musicController,
            systemHUD: systemHUD,
            settings: settings,
            shelf: shelfManager,
            calendar: calendarService,
            hudController: hudController,
            cameraMirror: cameraMirror,
            quickShare: quickShareService,
            clipboard: clipboardManager,
            scratchpad: scratchpadManager,
            focusTimer: focusTimerService,
            onExpandedChange: { [weak self] expanded in
                self?.isIslandExpanded = expanded
                self?.syncPowerMode()
            },
            onOpenSettings: { [weak self] in
                self?.openSettings()
            }
        )
        islandManager.isEnabled = settings.enableDynamicIsland

        globalHotkey = GlobalHotkeyManager(settings: settings) { [weak self] in
            self?.islandManager.toggleExpandedFromHotkey()
        }
        updateChecker = UpdateChecker()
        onboardingController = OnboardingWindowController(settings: settings, hudController: hudController)

        settingsWindowController = SettingsWindowController(
            settings: settings,
            powerGovernor: powerGovernor,
            widgetManager: widgetManager,
            mascotManager: mascotManager,
            hudController: hudController,
            launchAtLogin: launchAtLogin,
            updateChecker: updateChecker,
            onShowOnboarding: { [weak self] in
                self?.onboardingController.show()
            }
        )

        bindSettingsAndPower()
        setupExternalCommandListener()
        setupMenuBar()
        islandManager.show()
        syncPowerMode()

        if !settings.hasCompletedOnboarding {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                self?.onboardingController.show()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        DistributedNotificationCenter.default().removeObserver(self)
        globalHotkey?.unregister()
        quickShareService?.stopHelper()
        cameraMirror?.stopPreview()
        hudController?.stopIntercepting()
        mascotManager?.shutdown()
        widgetManager?.shutdown()
        lockScreenOverlay?.shutdown()
        musicController?.shutdown()
    }

    /// Handles `lunanotch://` URL commands (e.g. `open -g "lunanotch://refresh"`, `lunanotch://refresh/<widgetID>`,
    /// `lunanotch://reload`, `lunanotch://toggle/<widgetID>`, `lunanotch://notch/toggle`) for yabai/skhd/Shortcuts integration.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls where url.scheme?.lowercased() == "lunanotch" {
            let host = url.host?.lowercased() ?? ""
            let pathArg = url.path.hasPrefix("/") ? String(url.path.dropFirst()) : url.path
            let decodedArg = pathArg.removingPercentEncoding ?? pathArg
            switch host {
            case "refresh":
                widgetManager.refreshWidget(id: decodedArg.isEmpty ? nil : decodedArg)
            case "reload":
                widgetManager.reloadWidgets()
            case "toggle":
                if !decodedArg.isEmpty { widgetManager.toggleWidget(decodedArg) }
            case "notch":
                if decodedArg == "toggle" || decodedArg.isEmpty {
                    islandManager.toggleExpandedFromHotkey()
                }
            case "mascot":
                switch decodedArg {
                case "toggle", "":
                    settings.enableMascots.toggle()
                case "reload":
                    mascotManager.reloadMascots()
                case "pet":
                    mascotManager.petAll()
                default:
                    if decodedArg.hasPrefix("import/") {
                        let path = String(decodedArg.dropFirst("import/".count))
                        let fileURL = URL(fileURLWithPath: path)
                        if FileManager.default.fileExists(atPath: fileURL.path),
                           let importedID = mascotManager.importMascot(from: fileURL) {
                            settings.setMascotEnabled(importedID, enabled: true)
                            settings.enableMascots = true
                            mascotManager.reloadMascots()
                        }
                    }
                }
            default:
                break
            }
        }
    }

    private func setupExternalCommandListener() {
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(handleExternalCommand(_:)),
            name: NSNotification.Name("com.lunanotch.desktop.command"),
            object: nil
        )
    }

    @objc private func handleExternalCommand(_ notification: Notification) {
        let cmd = (notification.userInfo?["command"] as? String) ?? (notification.object as? String) ?? ""
        let widgetID = notification.userInfo?["widget"] as? String
        DispatchQueue.main.async { [weak self] in
            switch cmd {
            case "refresh": self?.widgetManager.refreshWidget(id: widgetID)
            case "reload": self?.widgetManager.reloadWidgets()
            case "toggleNotch": self?.islandManager.toggleExpandedFromHotkey()
            case "toggleMascots": self?.settings.enableMascots.toggle()
            case "reloadMascots": self?.mascotManager.reloadMascots()
            case "petMascots": self?.mascotManager.petAll()
            default: break
            }
        }
    }

    private func bindSettingsAndPower() {
        settings.$enableDynamicIsland
            .receive(on: DispatchQueue.main)
            .sink { [weak self] enabled in
                self?.islandManager.isEnabled = enabled
            }
            .store(in: &cancellables)

        Publishers.CombineLatest(
            powerGovernor.$isFullscreenAppActive,
            settings.$hideNotchInFullscreen
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _, _ in
            guard let self else { return }
            self.islandManager.setTemporarilyHidden(self.powerGovernor.shouldHideNotch)
        }
        .store(in: &cancellables)

        Publishers.CombineLatest(
            powerGovernor.$isDisplayAsleep,
            powerGovernor.$isLowPowerMode
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _, _ in
            self?.syncPowerMode()
        }
        .store(in: &cancellables)
    }

    /// Adaptive power management:
    /// - 0 Hz when idle on desktop or displays are asleep
    /// - 4 Hz when Dynamic Island is expanded or compact Lock Screen Music Box is visible
    /// - 15 Hz only when Split-Screen Synced Lyrics is actively displayed on the Lock Screen (capped to 4 Hz in Low Power Mode)
    private func syncPowerMode() {
        if powerGovernor.isDisplayAsleep {
            musicController.setTickMode(.idle)
            return
        }
        if lockScreenOverlay.isExpandedAmbient {
            let lyricsAllowed = lockScreenOverlay.layoutMode == .splitLyrics && !powerGovernor.shouldReduceMotionAndGPU
            musicController.setTickMode(lyricsAllowed ? .lyrics : .coarse)
        } else if lockScreenOverlay.isOverlayVisible || isIslandExpanded {
            musicController.setTickMode(.coarse)
        } else {
            musicController.setTickMode(.idle)
        }
    }

    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: "waveform", accessibilityDescription: "LunaNotch")
            image?.isTemplate = true
            button.image = image
            button.toolTip = "LunaNotch"
        }

        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        let track = musicController.track
        let statusTitle: String
        if track.source == .none {
            statusTitle = "Not Playing"
        } else {
            let stateIcon = musicController.isPlaying ? "▶" : "❚❚"
            statusTitle = "\(stateIcon)  \(track.title) — \(track.artist)"
        }
        let headerItem = NSMenuItem(title: statusTitle, action: nil, keyEquivalent: "")
        headerItem.isEnabled = false
        menu.addItem(headerItem)

        let powerItem = NSMenuItem(title: "Power: \(powerGovernor.powerStatusSummary)", action: nil, keyEquivalent: "")
        powerItem.isEnabled = false
        menu.addItem(powerItem)

        menu.addItem(.separator())

        let settingsItem = NSMenuItem(title: "LunaNotch Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let updateItem = NSMenuItem(title: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
        updateItem.target = self
        menu.addItem(updateItem)

        menu.addItem(.separator())

        // Dynamic Island toggle
        let islandItem = NSMenuItem(title: "Dynamic Island", action: #selector(toggleDynamicIsland), keyEquivalent: "i")
        islandItem.target = self
        islandItem.state = settings.enableDynamicIsland ? .on : .off
        menu.addItem(islandItem)

        // Desktop Widgets toggle + quick actions
        let widgetsItem = NSMenuItem(title: "Desktop Widgets (\(widgetManager.widgets.filter(\.isEnabled).count))", action: #selector(toggleDesktopWidgets), keyEquivalent: "w")
        widgetsItem.target = self
        widgetsItem.state = settings.enableDesktopWidgets ? .on : .off
        menu.addItem(widgetsItem)

        let reloadWidgetsItem = NSMenuItem(title: "Reload Widgets", action: #selector(reloadWidgets), keyEquivalent: "r")
        reloadWidgetsItem.target = self
        menu.addItem(reloadWidgetsItem)

        let openWidgetsDirItem = NSMenuItem(title: "Open Widgets Folder", action: #selector(openWidgetsFolder), keyEquivalent: "")
        openWidgetsDirItem.target = self
        menu.addItem(openWidgetsDirItem)

        let debugConsoleItem = NSMenuItem(title: "Widget Debug Console", action: #selector(openWidgetDebugConsole), keyEquivalent: "")
        debugConsoleItem.target = self
        menu.addItem(debugConsoleItem)

        menu.addItem(.separator())

        // Desktop Mascots toggle + quick actions
        let mascotsItem = NSMenuItem(title: "Desktop Mascots (\(mascotManager.activeCount))", action: #selector(toggleDesktopMascots), keyEquivalent: "m")
        mascotsItem.target = self
        mascotsItem.state = settings.enableMascots ? .on : .off
        menu.addItem(mascotsItem)

        let importMascotItem = NSMenuItem(title: "Import Mascot…", action: #selector(importMascot), keyEquivalent: "")
        importMascotItem.target = self
        menu.addItem(importMascotItem)

        let openMascotsDirItem = NSMenuItem(title: "Open Mascots Folder", action: #selector(openMascotsFolder), keyEquivalent: "")
        openMascotsDirItem.target = self
        menu.addItem(openMascotsDirItem)

        menu.addItem(.separator())

        // Private SkyLight Lock-Screen Music Box (with Expand-to-Ambient)
        let lockControlsTitle = lockScreenOverlay.isSkyLightAvailable
            ? "Lock Screen Music Box (SkyLight)"
            : "Lock Screen Music Box (Unavailable)"
        let lockControlsItem = NSMenuItem(
            title: lockControlsTitle,
            action: #selector(toggleLockScreenControls),
            keyEquivalent: ""
        )
        lockControlsItem.target = self
        lockControlsItem.isEnabled = lockScreenOverlay.isSkyLightAvailable
        lockControlsItem.state = (lockScreenOverlay.isEnabled && lockScreenOverlay.isSkyLightAvailable) ? .on : .off
        menu.addItem(lockControlsItem)

        let previewLockItem = NSMenuItem(
            title: lockScreenOverlay.isShowingPreview ? "Close Lock Screen Preview" : "Preview Lock Screen Music Box",
            action: #selector(toggleLockScreenPreview),
            keyEquivalent: ""
        )
        previewLockItem.target = self
        menu.addItem(previewLockItem)

        let launchItem = NSMenuItem(title: "Launch at Login", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        launchItem.target = self
        launchItem.state = launchAtLogin.isEnabled ? .on : .off
        menu.addItem(launchItem)

        menu.addItem(.separator())

        // Playback Controls
        let playPauseItem = NSMenuItem(
            title: musicController.isPlaying ? "Pause" : "Play",
            action: #selector(playPause),
            keyEquivalent: ""
        )
        playPauseItem.target = self
        menu.addItem(playPauseItem)

        let nextItem = NSMenuItem(title: "Next Track", action: #selector(nextTrack), keyEquivalent: "")
        nextItem.target = self
        menu.addItem(nextItem)

        let prevItem = NSMenuItem(title: "Previous Track", action: #selector(previousTrack), keyEquivalent: "")
        prevItem.target = self
        menu.addItem(prevItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit LunaNotch", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    @objc private func openSettings() {
        settingsWindowController.show()
    }

    @objc private func checkForUpdates() {
        updateChecker.checkForUpdates(showAlertIfInteractive: true)
    }

    @objc private func toggleDynamicIsland() {
        settings.enableDynamicIsland.toggle()
    }

    @objc private func toggleDesktopWidgets() {
        settings.enableDesktopWidgets.toggle()
    }

    @objc private func reloadWidgets() {
        widgetManager.reloadWidgets()
    }

    @objc private func openWidgetsFolder() {
        widgetManager.openWidgetsFolder()
    }

    @objc private func openWidgetDebugConsole() {
        widgetManager.openDebugConsole()
    }

    @objc private func toggleDesktopMascots() {
        settings.enableMascots.toggle()
    }

    @objc private func importMascot() {
        mascotManager.importMascotFromPanel()
    }

    @objc private func openMascotsFolder() {
        mascotManager.openMascotsFolder()
    }

    @objc private func toggleLockScreenControls() {
        lockScreenOverlay.isEnabled.toggle()
    }

    @objc private func toggleLockScreenPreview() {
        lockScreenOverlay.togglePreview()
    }

    @objc private func toggleLaunchAtLogin() {
        launchAtLogin.isEnabled.toggle()
    }

    @objc private func playPause() {
        musicController.togglePlayPause()
    }

    @objc private func nextTrack() {
        musicController.nextTrack()
    }

    @objc private func previousTrack() {
        musicController.previousTrack()
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
