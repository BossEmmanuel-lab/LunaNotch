import AppKit
import Foundation

@main
struct AuraNotchMain {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        app.delegate = delegate
        app.run()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var musicController: MusicController!
    private var lyricsService: LyricsService!
    private var systemHUD: SystemHUDMonitor!
    private var islandManager: DynamicIslandManager!
    private var lockScreenOverlay: LockScreenOverlayController!
    private var launchAtLogin: LaunchAtLoginManager!
    private var isIslandExpanded: Bool = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        musicController = MusicController()
        lyricsService = LyricsService()
        systemHUD = SystemHUDMonitor()
        launchAtLogin = LaunchAtLoginManager()
        launchAtLogin.syncOnStartup()
        lockScreenOverlay = LockScreenOverlayController(music: musicController, lyrics: lyricsService)
        lockScreenOverlay.onActiveStateChange = { [weak self] in
            self?.syncPowerMode()
        }

        islandManager = DynamicIslandManager(
            music: musicController,
            systemHUD: systemHUD,
            onExpandedChange: { [weak self] expanded in
                self?.isIslandExpanded = expanded
                self?.syncPowerMode()
            }
        )

        setupMenuBar()
        islandManager.show()
        syncPowerMode()
    }

    func applicationWillTerminate(_ notification: Notification) {
        lockScreenOverlay?.shutdown()
        musicController?.shutdown()
    }

    /// Adaptive power management:
    /// - 0 Hz when idle on desktop or displays are asleep
    /// - 4 Hz when Dynamic Island is expanded or compact Lock Screen Music Box is visible
    /// - 15 Hz only when Split-Screen Synced Lyrics is actively displayed on the Lock Screen
    private func syncPowerMode() {
        if lockScreenOverlay.isExpandedAmbient {
            musicController.setTickMode(lockScreenOverlay.layoutMode == .splitLyrics ? .lyrics : .coarse)
        } else if lockScreenOverlay.isOverlayVisible || isIslandExpanded {
            musicController.setTickMode(.coarse)
        } else {
            musicController.setTickMode(.idle)
        }
    }

    private func setupMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: "waveform", accessibilityDescription: "AuraNotch")
            image?.isTemplate = true
            button.image = image
            button.toolTip = "AuraNotch"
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

        menu.addItem(.separator())

        // Dynamic Island toggle
        let islandItem = NSMenuItem(title: "Dynamic Island", action: #selector(toggleDynamicIsland), keyEquivalent: "i")
        islandItem.target = self
        islandItem.state = islandManager.isEnabled ? .on : .off
        menu.addItem(islandItem)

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

        let quitItem = NSMenuItem(title: "Quit AuraNotch", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    @objc private func toggleDynamicIsland() {
        islandManager.isEnabled.toggle()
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
