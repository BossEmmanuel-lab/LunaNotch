import AppKit
import Combine
import SwiftUI

final class DynamicIslandPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    // Allow the panel to sit flush with the top bezel/notch instead of being pushed below the menu bar
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

/// Wraps the Dynamic Island SwiftUI hosting view to accept Finder file drags for instant AirDrop.
final class AirDropDropHostView: NSView {
    var onDragEntered: (() -> Void)?
    var onDragExited: (() -> Void)?
    var onFilesDropped: (([URL]) -> Void)?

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

    private var panel: DynamicIslandPanel?
    private let music: MusicController
    private let systemHUD: SystemHUDMonitor
    private let interaction = IslandInteractionState()
    private var cancellables = Set<AnyCancellable>()
    private var shrinkWorkItem: DispatchWorkItem?
    private var isTemporarilyHidden: Bool = false
    private let onExpandedChange: (Bool) -> Void

    private var currentScreen: NSScreen?
    private var currentMetrics: (width: CGFloat, height: CGFloat, hasNotch: Bool) = (180, 32, false)

    init(
        music: MusicController,
        systemHUD: SystemHUDMonitor,
        onExpandedChange: @escaping (Bool) -> Void
    ) {
        self.music = music
        self.systemHUD = systemHUD
        self.onExpandedChange = onExpandedChange

        self.interaction.onExpandedChange = { [weak self] expanded in
            guard let self else { return }
            self.updatePanelFrame(expanded: expanded)
            self.onExpandedChange(expanded)
        }

        self.interaction.onAirDropStateChange = { [weak self] in
            guard let self else { return }
            self.updatePanelFrame(expanded: self.interaction.isExpanded)
        }

        // Resize compact pill width cleanly when a track starts/stops or a transient alert fires
        Publishers.CombineLatest(
            music.$track.map { $0.source != .none }.removeDuplicates(),
            systemHUD.$activeAlert.map { $0 != nil }.removeDuplicates()
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _, _ in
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
    }

    deinit {
        shrinkWorkItem?.cancel()
        NotificationCenter.default.removeObserver(self)
        panel?.close()
    }

    func show() {
        guard isEnabled, !isTemporarilyHidden else { return }
        guard let screen = preferredIslandScreen() else { return }
        currentScreen = screen

        if panel == nil {
            createPanel(for: screen)
        } else {
            updatePanelFrame(expanded: interaction.isExpanded)
        }
        panel?.orderFrontRegardless()
    }

    func hide() {
        interaction.setHovering(false)
        panel?.orderOut(nil)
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
        guard isEnabled, !isTemporarilyHidden, let screen = preferredIslandScreen() else { return }
        currentScreen = screen
        panel?.close()
        panel = nil
        createPanel(for: screen)
        panel?.orderFrontRegardless()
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

    private func createPanel(for screen: NSScreen) {
        currentMetrics = measureNotch(on: screen)
        let frame = targetPanelFrame(on: screen, expanded: false)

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
        p.ignoresMouseEvents = false
        p.acceptsMouseMovedEvents = true
        p.isReleasedWhenClosed = false

        let rootView = DynamicIslandView(
            music: music,
            systemHUD: systemHUD,
            interaction: interaction,
            notchWidth: currentMetrics.width,
            notchHeight: currentMetrics.height,
            hasHardwareNotch: currentMetrics.hasNotch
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

        p.contentView = dropHost
        self.panel = p
    }

    private func handleAirDrop(urls: [URL]) {
        interaction.flashAirDropSent(fileCount: urls.count)
        guard let service = NSSharingService(named: .sendViaAirDrop) else { return }
        NSApp.activate(ignoringOtherApps: true)
        service.perform(withItems: urls)
    }

    /// Dynamically resizes the NSPanel itself so when collapsed there are ZERO invisible
    /// hit-testing pixels hanging below the menu bar/notch!
    private func updatePanelFrame(expanded: Bool) {
        guard let panel, let screen = currentScreen ?? preferredIslandScreen() else { return }
        shrinkWorkItem?.cancel()

        let isAirDrop = interaction.isDraggingFile || interaction.airDropSentCount != nil
        if expanded || isAirDrop {
            let frame = targetPanelFrame(on: screen, expanded: expanded)
            panel.setFrame(frame, display: false, animate: false)
        } else if systemHUD.activeAlert != nil {
            // Immediately expand panel for transient animated alert card
            let alertFrame = targetPanelFrame(on: screen, expanded: false)
            panel.setFrame(alertFrame, display: false, animate: false)
        } else {
            // Wait for the spring collapse animation (~0.30s) to finish before shrinking the window bounds
            let item = DispatchWorkItem { [weak self, weak panel] in
                guard let self, let panel,
                      !self.interaction.isExpanded,
                      !self.interaction.isDraggingFile,
                      self.interaction.airDropSentCount == nil,
                      self.systemHUD.activeAlert == nil else { return }
                let compactFrame = self.targetPanelFrame(on: screen, expanded: false)
                panel.setFrame(compactFrame, display: false, animate: false)
            }
            shrinkWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.34, execute: item)
        }
    }

    private func targetPanelFrame(on screen: NSScreen, expanded: Bool) -> NSRect {
        let width: CGFloat
        let height: CGFloat
        let isAirDrop = interaction.isDraggingFile || interaction.airDropSentCount != nil

        if isAirDrop {
            width = 372
            height = currentMetrics.hasNotch ? max(currentMetrics.height + 108, 140) : 124
        } else if expanded {
            width = 440
            height = currentMetrics.hasNotch ? max(currentMetrics.height + 142, 176) : 158
        } else if systemHUD.activeAlert != nil {
            width = 364
            height = currentMetrics.hasNotch ? max(currentMetrics.height + 82, 114) : 98
        } else {
            let hasTrack = music.track.source != .none
            if hasTrack {
                width = max(currentMetrics.width + 92, 274)
            } else {
                width = currentMetrics.hasNotch ? max(currentMetrics.width + 8, 188) : 156
            }
            // Strictly flush with the notch / menu bar strip — zero overhang below!
            height = currentMetrics.hasNotch ? max(currentMetrics.height, 32) : 32
        }

        let x = screen.frame.midX - (width / 2.0)
        let y = screen.frame.maxY - height
        return NSRect(x: x, y: y, width: width, height: height)
    }
}
