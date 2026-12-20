import AppKit
import Combine
import SwiftUI

final class DynamicIslandPanel: NSPanel {
    var allowKeyInput: Bool = false
    override var canBecomeKey: Bool { allowKeyInput }
    override var canBecomeMain: Bool { false }

    // Allow the panel to sit flush with the top bezel/notch instead of being pushed below the menu bar
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

/// Wraps the Dynamic Island SwiftUI hosting view to accept Finder file drags for Shelf/AirDrop,
/// handle lightweight trackpad scroll/swipe gestures, and restrict hit-testing strictly to the
/// visible notch rect so the NSPanel can stay at a fixed top-anchored frame (0 frame-resize detach!).
final class AirDropDropHostView: NSView {
    var onDragEntered: (() -> Void)?
    var onDragExited: (() -> Void)?
    var onFilesDropped: (([URL]) -> Void)?
    var onSwipeExpand: ((Bool) -> Void)?
    var activeHitSizeProvider: (() -> CGSize)?

    override func hitTest(_ point: NSPoint) -> NSView? {
        if let activeSize = activeHitSizeProvider?() {
            // AppKit coordinates: origin is bottom-left; notch is pinned to top-center (bounds.maxY)
            let hitRect = NSRect(
                x: bounds.midX - (activeSize.width / 2.0),
                y: bounds.maxY - activeSize.height,
                width: activeSize.width,
                height: activeSize.height
            )
            guard hitRect.contains(point) else { return nil }
        }
        return super.hitTest(point)
    }

    override func scrollWheel(with event: NSEvent) {
        if abs(event.scrollingDeltaY) > 6 {
            if event.scrollingDeltaY > 0 {
                onSwipeExpand?(true)
            } else {
                onSwipeExpand?(false)
            }
        }
        super.scrollWheel(with: event)
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForDraggedTypes([.fileURL])
    }

    private func extractFileURLs(from info: NSDraggingInfo) -> [URL] {
        let pasteboard = info.draggingPasteboard
        guard let items = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] else {
            return []
        }
        return items
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let urls = extractFileURLs(from: sender)
        guard !urls.isEmpty else { return [] }
        onDragEntered?()
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        let urls = extractFileURLs(from: sender)
        return urls.isEmpty ? [] : .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onDragExited?()
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = extractFileURLs(from: sender)
        guard !urls.isEmpty else {
            onDragExited?()
            return false
        }
        onFilesDropped?(urls)
        return true
    }
}

final class DynamicIslandManager: ObservableObject {
    @Published var isEnabled: Bool = true {
        didSet {
            if isEnabled && !isTemporarilyHidden {
                show()
            } else {
                hide()
            }
        }
    }

    private var panels: [CGDirectDisplayID: (panel: DynamicIslandPanel, screen: NSScreen, metrics: (width: CGFloat, height: CGFloat, hasNotch: Bool))] = [:]
    private let music: MusicController
    private let systemHUD: SystemHUDMonitor
    private let settings: LunaNotchSettings
    private let shelf: ShelfManager
    private let calendar: CalendarService
    private let hudController: HardwareHUDController
    private let cameraMirror: CameraMirrorService
    private let quickShare: QuickShareService
    private let clipboard: ClipboardManager
    private let scratchpad: ScratchpadManager
    private let focusTimer: FocusTimerService
    private var dragAutoOpen: DragAutoOpenMonitor?
    private var globalMouseMonitor: Any?
    private var localMouseMonitor: Any?
    private let interaction = IslandInteractionState()
    private var cancellables = Set<AnyCancellable>()
    private var shrinkWorkItem: DispatchWorkItem?
    private var isTemporarilyHidden: Bool = false
    private let onExpandedChange: (Bool) -> Void
    private let onOpenSettings: () -> Void

    init(
        music: MusicController,
        systemHUD: SystemHUDMonitor,
        settings: LunaNotchSettings,
        shelf: ShelfManager,
        calendar: CalendarService,
        hudController: HardwareHUDController,
        cameraMirror: CameraMirrorService,
        quickShare: QuickShareService,
        clipboard: ClipboardManager,
        scratchpad: ScratchpadManager,
        focusTimer: FocusTimerService,
        onExpandedChange: @escaping (Bool) -> Void,
        onOpenSettings: @escaping () -> Void
    ) {
        self.music = music
        self.systemHUD = systemHUD
        self.settings = settings
        self.shelf = shelf
        self.calendar = calendar
        self.hudController = hudController
        self.cameraMirror = cameraMirror
        self.quickShare = quickShare
        self.clipboard = clipboard
        self.scratchpad = scratchpad
        self.focusTimer = focusTimer
        self.onExpandedChange = onExpandedChange
        self.onOpenSettings = onOpenSettings

        self.dragAutoOpen = DragAutoOpenMonitor { [weak self] nearTop in
            guard let self, self.isEnabled, !self.isTemporarilyHidden, self.settings.enableShelf else { return }
            if nearTop {
                self.interaction.selectedTab = .shelf
                self.interaction.setFileDragging(true)
                self.syncPanelMousePassthrough(forceInteractive: true)
            } else {
                self.interaction.setFileDragging(false)
                self.syncPanelMousePassthrough()
            }
        }

        setupMousePassthroughMonitors()

        self.interaction.onExpandedChange = { [weak self] expanded in
            guard let self else { return }
            if !expanded {
                self.cameraMirror.stopPreview()
                self.quickShare.stopDiscovery()
            }
            self.updatePanelFrame(expanded: expanded)
            self.onExpandedChange(expanded)
        }

        self.interaction.onAirDropStateChange = { [weak self] in
            guard let self else { return }
            self.updatePanelFrame(expanded: self.interaction.isExpanded)
        }

        // Resize compact pill width cleanly when a track starts/stops or a transient alert/HUD/QuickShare fires
        Publishers.CombineLatest4(
            music.$track.map { $0.source != .none }.removeDuplicates(),
            systemHUD.$activeAlert.map { $0 != nil }.removeDuplicates(),
            hudController.$activeHUD.map { $0 != nil }.removeDuplicates(),
            quickShare.$activeTransfer.map { $0 != nil }.removeDuplicates()
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _, _, _, _ in
            guard let self, !self.interaction.isExpanded else { return }
            self.updatePanelFrame(expanded: false)
        }
        .store(in: &cancellables)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenParametersDidChange),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )

        settings.$showNotchOnAllDisplays
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.rebuildPanels()
            }
            .store(in: &cancellables)

        settings.$hideFromScreenRecording
            .receive(on: DispatchQueue.main)
            .sink { [weak self] hide in
                guard let self else { return }
                let mode: NSWindow.SharingType = hide ? .none : .readOnly
                for (_, entry) in self.panels {
                    entry.panel.sharingType = mode
                }
            }
            .store(in: &cancellables)

        Publishers.CombineLatest(
            interaction.$selectedTab,
            interaction.$showScratchpad
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] tab, showNotes in
            guard let self else { return }
            let needsKey = (tab == .clipboard && showNotes)
            for (_, entry) in self.panels {
                entry.panel.allowKeyInput = needsKey
                if needsKey {
                    NSApp.activate(ignoringOtherApps: true)
                    entry.panel.makeKey()
                }
            }
        }
        .store(in: &cancellables)
    }

    deinit {
        if let m = globalMouseMonitor { NSEvent.removeMonitor(m) }
        if let m = localMouseMonitor { NSEvent.removeMonitor(m) }
        dragAutoOpen?.stop()
        shrinkWorkItem?.cancel()
        NotificationCenter.default.removeObserver(self)
        closeAllPanels()
    }

    func toggleExpandedFromHotkey() {
        let next = !interaction.isExpanded
        interaction.setHovering(next)
    }

    func show() {
        guard isEnabled, !isTemporarilyHidden else { return }
        if panels.isEmpty {
            rebuildPanels()
        } else {
            updatePanelFrame(expanded: interaction.isExpanded)
            for (_, entry) in panels {
                entry.panel.orderFrontRegardless()
            }
        }
    }

    func hide() {
        interaction.setHovering(false)
        for (_, entry) in panels {
            entry.panel.orderOut(nil)
        }
    }

    func setTemporarilyHidden(_ hidden: Bool) {
        isTemporarilyHidden = hidden
        if hidden {
            hide()
        } else if isEnabled {
            show()
        }
    }

    @objc private func screenParametersDidChange() {
        guard isEnabled, !isTemporarilyHidden else { return }
        rebuildPanels()
    }

    private func targetScreens() -> [NSScreen] {
        if settings.showNotchOnAllDisplays {
            return NSScreen.screens
        }
        if let screen = preferredIslandScreen() {
            return [screen]
        }
        return []
    }

    private func closeAllPanels() {
        for (_, entry) in panels {
            entry.panel.close()
        }
        panels.removeAll()
    }

    private func rebuildPanels() {
        closeAllPanels()
        guard isEnabled, !isTemporarilyHidden else { return }
        for screen in targetScreens() {
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else {
                continue
            }
            let entry = createPanel(for: screen)
            panels[id] = entry
            entry.panel.orderFrontRegardless()
        }
    }

    private func preferredIslandScreen() -> NSScreen? {
        if let notched = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) {
            return notched
        }
        return NSScreen.main ?? NSScreen.screens.first
    }

    private func measureNotch(on screen: NSScreen) -> (width: CGFloat, height: CGFloat, hasNotch: Bool) {
        let topInset = screen.safeAreaInsets.top
        if topInset > 0,
           let leftRect = screen.auxiliaryTopLeftArea,
           let rightRect = screen.auxiliaryTopRightArea {
            let notchW = max(screen.frame.width - leftRect.width - rightRect.width, 160)
            return (notchW, topInset, true)
        }
        return (180, 30, false)
    }

    private func createPanel(for screen: NSScreen) -> (panel: DynamicIslandPanel, screen: NSScreen, metrics: (width: CGFloat, height: CGFloat, hasNotch: Bool)) {
        let metrics = measureNotch(on: screen)
        let frame = targetPanelFrame(on: screen, metrics: metrics, expanded: interaction.isExpanded)

        let p = DynamicIslandPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 1)
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.hidesOnDeactivate = false
        p.ignoresMouseEvents = true
        p.acceptsMouseMovedEvents = true
        p.isReleasedWhenClosed = false
        p.sharingType = settings.hideFromScreenRecording ? .none : .readOnly

        let rootView = DynamicIslandView(
            music: music,
            systemHUD: systemHUD,
            interaction: interaction,
            settings: settings,
            shelf: shelf,
            calendar: calendar,
            hudController: hudController,
            cameraMirror: cameraMirror,
            quickShare: quickShare,
            clipboard: clipboard,
            scratchpad: scratchpad,
            focusTimer: focusTimer,
            notchWidth: metrics.width,
            notchHeight: metrics.height,
            hasHardwareNotch: metrics.hasNotch,
            onOpenSettings: onOpenSettings
        )
        let hosting = NSHostingView(rootView: rootView)
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        hosting.autoresizingMask = [.width, .height]
        hosting.frame = NSRect(origin: .zero, size: frame.size)

        let dropHost = AirDropDropHostView(frame: NSRect(origin: .zero, size: frame.size))
        dropHost.wantsLayer = true
        dropHost.layer?.backgroundColor = NSColor.clear.cgColor
        dropHost.addSubview(hosting)

        dropHost.onDragEntered = { [weak self] in
            DispatchQueue.main.async {
                self?.interaction.setFileDragging(true)
            }
        }
        dropHost.onDragExited = { [weak self] in
            DispatchQueue.main.async {
                self?.interaction.setFileDragging(false)
            }
        }
        dropHost.onFilesDropped = { [weak self] urls in
            DispatchQueue.main.async {
                self?.handleAirDrop(urls: urls)
            }
        }
        dropHost.onSwipeExpand = { [weak self] expand in
            DispatchQueue.main.async {
                self?.interaction.setHovering(expand)
            }
        }
        dropHost.activeHitSizeProvider = { [weak self] in
            guard let self else { return CGSize(width: 180, height: 32) }
            return self.currentInteractiveSize(metrics: metrics)
        }

        p.contentView = dropHost
        return (p, screen, metrics)
    }

    private func currentInteractiveSize(metrics: (width: CGFloat, height: CGFloat, hasNotch: Bool)) -> CGSize {
        if interaction.isExpanded || interaction.isDraggingFile {
            return CGSize(width: 640, height: 190)
        }
        if quickShare.activeTransfer != nil {
            return CGSize(width: 420, height: metrics.hasNotch ? max(metrics.height + 68, 100) : 86)
        }
        if systemHUD.activeAlert != nil || hudController.activeHUD != nil || calendar.imminentMeeting != nil {
            return CGSize(width: 348, height: metrics.hasNotch ? max(metrics.height + 56, 88) : 76)
        }
        let hasCompact = (music.track.source != .none) || focusTimer.isRunning || focusTimer.isCompleted
        let w = hasCompact ? max(metrics.width + 104, 286) : (metrics.hasNotch ? max(metrics.width, 180) : 148)
        let h = metrics.hasNotch ? max(metrics.height, 32) : 30
        return CGSize(width: w, height: h)
    }

    private func handleAirDrop(urls: [URL]) {
        // Never force AirDrop on a generic drop onto the notch:
        // pin to Shelf & open the Shelf tab so the user can choose Quick Share, AirDrop, or Shelf.
        shelf.addFiles(urls)
        interaction.setFileDragging(false)
        interaction.selectedTab = .shelf
        interaction.setHovering(true)
    }

    /// Keep the NSPanel permanently glued to a fixed top-anchored frame (656 × 206)
    /// while dynamically toggling `panel.ignoresMouseEvents` based on exact cursor hit-rect.
    /// Zero 1-frame detachment AND zero invisible wall blocking browser tabs underneath!
    private func setupMousePassthroughMonitors() {
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] _ in
            self?.syncPanelMousePassthrough()
        }
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] event in
            self?.syncPanelMousePassthrough()
            return event
        }
    }

    private func syncPanelMousePassthrough(forceInteractive: Bool = false) {
        guard isEnabled, !isTemporarilyHidden, !panels.isEmpty else { return }
        let mouse = NSEvent.mouseLocation
        var cursorInsideAnyNotch = false

        for (_, entry) in panels {
            let activeSize = currentInteractiveSize(metrics: entry.metrics)
            let rect = NSRect(
                x: entry.screen.frame.midX - (activeSize.width / 2.0),
                y: entry.screen.frame.maxY - activeSize.height,
                width: activeSize.width,
                height: activeSize.height
            )
            let inside = forceInteractive || rect.contains(mouse)
            if inside { cursorInsideAnyNotch = true }
            let shouldIgnore = !inside && !interaction.isDraggingFile
            if entry.panel.ignoresMouseEvents != shouldIgnore {
                entry.panel.ignoresMouseEvents = shouldIgnore
            }
        }

        if cursorInsideAnyNotch && !interaction.isExpanded && !forceInteractive {
            interaction.setHovering(true)
        } else if !cursorInsideAnyNotch && interaction.isExpanded && !interaction.isDraggingFile && !interaction.isScrubbing {
            interaction.setHovering(false)
        }
    }

    private func updatePanelFrame(expanded: Bool) {
        syncPanelMousePassthrough()
    }

    private func targetPanelFrame(on screen: NSScreen, metrics: (width: CGFloat, height: CGFloat, hasNotch: Bool), expanded: Bool) -> NSRect {
        let width: CGFloat = 656
        let height: CGFloat = 206
        let x = screen.frame.midX - (width / 2.0)
        let y = screen.frame.maxY - height
        return NSRect(x: x, y: y, width: width, height: height)
    }
}
