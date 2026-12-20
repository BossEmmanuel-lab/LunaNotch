import AppKit
import Combine
import Foundation
import UniformTypeIdentifiers

/// Manages LunaNotch's desktop screen pets (built-in pixel mascots + custom/Mochi sprite packs).
/// - Zero idle CPU when mascots are disabled, asleep, locked, or hidden in fullscreen
/// - Watches `~/Library/Application Support/LunaNotch/Mascots` via kernel `DispatchSourceFileSystemObject`
/// - Shares a single coalesced animation/physics timer across all active pets
final class MascotManager: ObservableObject {
    @Published private(set) var availableMascots: [MascotSpritePack] = []
    @Published private(set) var lastImportStatus: String = ""

    private let settings: LunaNotchSettings
    private let powerGovernor: PowerGovernor
    private let onOpenSettings: () -> Void

    private var activeControllers: [String: MascotPetWindowController] = [:]
    private var tickTimer: Timer?
    private var lastTickTime: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()
    private var currentTickHz: Double = 0

    private var dirWatcher: DispatchSourceFileSystemObject?
    private var dirFD: Int32 = -1
    private var reloadDebounce: DispatchWorkItem?
    private var cancellables = Set<AnyCancellable>()

    init(
        settings: LunaNotchSettings = .shared,
        powerGovernor: PowerGovernor,
        onOpenSettings: @escaping () -> Void
    ) {
        self.settings = settings
        self.powerGovernor = powerGovernor
        self.onOpenSettings = onOpenSettings

        ensureMascotsDirectoryAndGuide()
        scanMascots()
        startDirectoryWatcher()
        bindSettingsAndPower()
        syncActiveMascots()
    }

    deinit {
        shutdown()
    }

    func shutdown() {
        stopTimer()
        stopDirectoryWatcher()
        for controller in activeControllers.values {
            controller.close()
        }
        activeControllers.removeAll()
        cancellables.removeAll()
    }

    // MARK: - Public Actions

    var activeCount: Int {
        guard settings.enableMascots else { return 0 }
        return availableMascots.filter { settings.isMascotEnabled($0.id) }.count
    }

    func reloadMascots() {
        scanMascots()
        // Rebuild active controllers so edited sprite sheets update immediately
        for controller in activeControllers.values {
            controller.close()
        }
        activeControllers.removeAll()
        syncActiveMascots()
    }

    func toggleMascot(_ id: String) {
        let next = !settings.isMascotEnabled(id)
        settings.setMascotEnabled(id, enabled: next)
        if next && !settings.enableMascots {
            settings.enableMascots = true
        }
        syncActiveMascots()
    }

    func petAll() {
        for controller in activeControllers.values {
            controller.pet()
        }
    }

    func feedAll() {
        for controller in activeControllers.values {
            controller.feed()
        }
    }

    func rollAll() {
        for controller in activeControllers.values {
            controller.tumbleRoll()
        }
    }

    func groomAll() {
        for controller in activeControllers.values {
            controller.groom()
        }
    }

    func openMascotsFolder() {
        ensureMascotsDirectoryAndGuide()
        NSWorkspace.shared.open(settings.mascotsDirectoryURL)
    }

    /// Presents a native macOS file picker allowing users to import Mochi JSON+PNG sprite sheets,
    /// animated GIFs, PNG sprite strips, or multi-state mascot folders.
    func importMascotFromPanel() {
        let panel = NSOpenPanel()
        panel.title = "Import Desktop Mascot"
        panel.message = "Select a Mochi / Aseprite JSON sprite sheet, animated GIF, PNG sprite, or mascot folder."
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.json, .gif, .png, .folder]

        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK else { return }

        var importedNames: [String] = []
        for url in panel.urls {
            if let importedID = importMascot(from: url) {
                settings.setMascotEnabled(importedID, enabled: true)
                importedNames.append(url.deletingPathExtension().lastPathComponent)
            }
        }

        if !importedNames.isEmpty {
            settings.enableMascots = true
            reloadMascots()
            lastImportStatus = "Imported \(importedNames.joined(separator: ", "))"
        }
    }

    @discardableResult
    func importMascot(from url: URL) -> String? {
        do {
            let dest = try MascotSpriteLoader.importMascot(from: url, into: settings.mascotsDirectoryURL)
            scanMascots()
            let id = "custom.\(dest.lastPathComponent)"
            lastImportStatus = "Imported \(dest.lastPathComponent)"
            return id
        } catch {
            lastImportStatus = "Import failed: \(error.localizedDescription)"
            return nil
        }
    }

    func deleteCustomMascot(_ pack: MascotSpritePack) {
        guard case .custom(let url) = pack.source else { return }
        settings.setMascotEnabled(pack.id, enabled: false)
        activeControllers[pack.id]?.close()
        activeControllers.removeValue(forKey: pack.id)
        try? FileManager.default.trashItem(at: url, resultingItemURL: nil)
        scanMascots()
        syncActiveMascots()
    }

    // MARK: - Discovery & Directory Watching

    private func ensureMascotsDirectoryAndGuide() {
        let dir = settings.mascotsDirectoryURL
        let fm = FileManager.default
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let guideURL = dir.appendingPathComponent("HOW_TO_ADD_MASCOTS.txt")
        if !fm.fileExists(atPath: guideURL.path) {
            let guide = """
            LunaNotch Desktop Mascots
            =========================

            Drop custom desktop pets into this folder (or click "Import Mascot…" in LunaNotch Settings -> Mascots):

            1. MOCHI / Aseprite Sprite Sheets:
               Drop your exported `<name>.json` + `<name>.png` pair directly here or inside a subfolder.

            2. Multi-State Mascot Folder:
               Create a subfolder (e.g. `MyCat/`) containing any of:
                 - idle.json (+ idle.png) or idle.gif / idle.png
                 - walk.json, run.json, sit.json, sleep.json, happy.json, drag.json, fall.json
               Optionally include a `mascot.json` manifest:
                 {
                   "name": "My Cat",
                   "author": "You",
                   "pixelArt": true,
                   "states": {
                     "idle": "idle.json",
                     "walk": "walk.json",
                     "sleep": "sleep.json"
                   }
                 }

            3. Animated GIFs or PNG Sprite Strips:
               Drop any `.gif` or horizontal `.png` sprite sheet directly into this folder.
            """
            try? guide.write(to: guideURL, atomically: true, encoding: .utf8)
        }
    }

    private func scanMascots() {
        let builtIns = BuiltInMascotSprites.allBuiltInPacks()
        let custom = MascotSpriteLoader.loadCustomPacks(from: settings.mascotsDirectoryURL)
        availableMascots = builtIns + custom
    }

    private func startDirectoryWatcher() {
        stopDirectoryWatcher()
        let path = settings.mascotsDirectoryURL.path
        dirFD = open(path, O_EVTONLY)
        guard dirFD >= 0 else { return }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: dirFD,
            eventMask: [.write, .delete, .rename, .extend],
            queue: .main
        )
        source.setEventHandler { [weak self] in
            guard let self else { return }
            self.reloadDebounce?.cancel()
            let work = DispatchWorkItem { [weak self] in
                self?.reloadMascots()
            }
            self.reloadDebounce = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
        }
        source.setCancelHandler { [fd = dirFD] in
            if fd >= 0 { close(fd) }
        }
        dirWatcher = source
        source.resume()
    }

    private func stopDirectoryWatcher() {
        reloadDebounce?.cancel()
        reloadDebounce = nil
        dirWatcher?.cancel()
        dirWatcher = nil
        dirFD = -1
    }

    // MARK: - Reactive Bindings

    private func bindSettingsAndPower() {
        Publishers.CombineLatest(
            settings.$enableMascots,
            settings.$enabledMascotIDs
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _, _ in
            self?.syncActiveMascots()
        }
        .store(in: &cancellables)

        Publishers.MergeMany(
            settings.$mascotBehaviorMode.map { _ in () }.eraseToAnyPublisher(),
            settings.$mascotSize.map { _ in () }.eraseToAnyPublisher(),
            settings.$mascotAlwaysOnTop.map { _ in () }.eraseToAnyPublisher(),
            settings.$mascotClickThrough.map { _ in () }.eraseToAnyPublisher(),
            settings.$mascotPixelCrisp.map { _ in () }.eraseToAnyPublisher(),
            settings.$hideFromScreenRecording.map { _ in () }.eraseToAnyPublisher()
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] in
            guard let self else { return }
            for controller in self.activeControllers.values {
                controller.applySettings(self.settings)
            }
        }
        .store(in: &cancellables)

        Publishers.CombineLatest4(
            powerGovernor.$isDisplayAsleep,
            powerGovernor.$isScreenLocked,
            powerGovernor.$isFullscreenAppActive,
            powerGovernor.$isLowPowerMode
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _, _, _, _ in
            self?.syncVisibilityAndTimer()
        }
        .store(in: &cancellables)

        Publishers.CombineLatest(
            settings.$hideMascotsInFullscreen,
            settings.$powerProfile
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _, _ in
            self?.syncVisibilityAndTimer()
        }
        .store(in: &cancellables)
    }

    // MARK: - Window & Timer Lifecycle

    private var shouldHideForFullscreen: Bool {
        powerGovernor.isFullscreenAppActive && settings.hideMascotsInFullscreen
    }

    private var shouldPauseSimulation: Bool {
        !settings.enableMascots
            || activeControllers.isEmpty
            || powerGovernor.isDisplayAsleep
            || powerGovernor.isScreenLocked
            || shouldHideForFullscreen
    }

    private func syncActiveMascots() {
        let desiredPacks: [MascotSpritePack] = settings.enableMascots
            ? availableMascots.filter { settings.isMascotEnabled($0.id) }
            : []
        let desiredIDs = Set(desiredPacks.map(\.id))

        // Close removed/disabled mascots
        for (id, controller) in activeControllers where !desiredIDs.contains(id) {
            controller.close()
            activeControllers.removeValue(forKey: id)
        }

        // Spawn newly enabled mascots
        let screen = NSScreen.main ?? NSScreen.screens.first
        for (idx, pack) in desiredPacks.enumerated() where activeControllers[pack.id] == nil {
            let winSize = MascotPetWindowController.windowSize(for: pack, targetHeight: CGFloat(settings.mascotSize))
            let origin: NSPoint
            if let screen {
                if settings.mascotBehaviorMode == .perchOnNotch {
                    let offset = CGFloat((idx % 5) - 2) * 56
                    origin = NSPoint(
                        x: screen.frame.midX - winSize.width / 2 + offset,
                        y: screen.frame.maxY - winSize.height
                    )
                } else {
                    let minX = screen.visibleFrame.minX + 60
                    let maxX = max(minX, screen.visibleFrame.maxX - winSize.width - 60)
                    let x = CGFloat.random(in: minX...maxX)
                    origin = NSPoint(x: x, y: screen.visibleFrame.minY)
                }
            } else {
                origin = NSPoint(x: 200, y: 100)
            }

            let controller = MascotPetWindowController(
                pack: pack,
                initialOrigin: origin,
                settings: settings,
                onHideSelf: { [weak self] in
                    self?.settings.setMascotEnabled(pack.id, enabled: false)
                },
                onOpenSettings: onOpenSettings,
                onChangeBehavior: { [weak self] mode in
                    self?.settings.mascotBehaviorMode = mode
                },
                onChangeSize: { [weak self] size in
                    self?.settings.mascotSize = size
                },
                onToggleClickThrough: { [weak self] in
                    self?.settings.mascotClickThrough.toggle()
                },
                isClickThroughProvider: { [weak self] in
                    self?.settings.mascotClickThrough ?? false
                }
            )
            activeControllers[pack.id] = controller
        }

        syncVisibilityAndTimer()
    }

    private func syncVisibilityAndTimer() {
        let shouldHide = !settings.enableMascots || shouldHideForFullscreen || powerGovernor.isScreenLocked
        for controller in activeControllers.values {
            if shouldHide {
                controller.hide()
            } else {
                controller.show()
            }
        }

        if shouldPauseSimulation {
            stopTimer()
            return
        }

        let targetHz: Double = powerGovernor.shouldReduceMotionAndGPU ? 15.0 : 30.0
        if tickTimer == nil || currentTickHz != targetHz {
            startTimer(hz: targetHz)
        }
    }

    private func startTimer(hz: Double) {
        stopTimer()
        currentTickHz = hz
        lastTickTime = CFAbsoluteTimeGetCurrent()

        let interval = 1.0 / hz
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            guard let self else { return }
            let now = CFAbsoluteTimeGetCurrent()
            let dt = max(0.001, now - self.lastTickTime)
            self.lastTickTime = now
            let speed = self.settings.mascotSpeed
            for controller in self.activeControllers.values {
                controller.step(dt: dt, speedMultiplier: speed)
            }
        }
        timer.tolerance = interval * 0.2
        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer
    }

    private func stopTimer() {
        tickTimer?.invalidate()
        tickTimer = nil
        currentTickHz = 0
    }
}
