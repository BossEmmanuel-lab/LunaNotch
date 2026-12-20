import AppKit
import QuartzCore

/// Borderless, transparent, non-activating floating panel for a single desktop mascot.
final class MascotPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    // Allow mascots perched near the notch to sit flush with the top bezel without AppKit pushing them down.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

/// Interactive CoreAnimation view that renders a mascot sprite with optional nearest-neighbor pixel crispness,
/// handles drag-and-drop, click-to-pet, and right-click context menus.
final class MascotCanvasView: NSView {
    private let spriteLayer = CALayer()
    private let badgeLayer = CATextLayer()

    var onPet: (() -> Void)?
    var onDoubleClick: (() -> Void)?
    var onDragBegan: (() -> Void)?
    var onDragMoved: ((NSPoint) -> Void)?
    var onDragEnded: (() -> Void)?
    var contextMenuProvider: (() -> NSMenu)?

    private var dragStartScreenPoint: NSPoint?
    private var windowOriginAtDragStart: NSPoint = .zero
    private var didDrag: Bool = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor

        spriteLayer.contentsGravity = .resizeAspect
        spriteLayer.magnificationFilter = .nearest
        spriteLayer.minificationFilter = .nearest
        spriteLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2.0
        layer?.addSublayer(spriteLayer)

        badgeLayer.alignmentMode = .center
        badgeLayer.fontSize = 13
        badgeLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2.0
        badgeLayer.opacity = 0
        badgeLayer.shadowColor = NSColor.black.cgColor
        badgeLayer.shadowOpacity = 0.45
        badgeLayer.shadowRadius = 2
        badgeLayer.shadowOffset = CGSize(width: 0, height: -1)
        layer?.addSublayer(badgeLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Reserve top 18pt for floating heart / zZ reaction badges
        let badgeHeight: CGFloat = 18
        spriteLayer.frame = CGRect(
            x: 0,
            y: 0,
            width: bounds.width,
            height: max(16, bounds.height - badgeHeight)
        )
        badgeLayer.frame = CGRect(
            x: 0,
            y: bounds.height - badgeHeight,
            width: bounds.width,
            height: badgeHeight
        )
        CATransaction.commit()
    }

    func updateSprite(image: CGImage, facingRight: Bool, pixelCrisp: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let filter: CALayerContentsFilter = pixelCrisp ? .nearest : .linear
        if spriteLayer.magnificationFilter != filter {
            spriteLayer.magnificationFilter = filter
            spriteLayer.minificationFilter = filter
        }
        spriteLayer.contents = image
        spriteLayer.transform = facingRight
            ? CATransform3DIdentity
            : CATransform3DMakeScale(-1, 1, 1)
        CATransaction.commit()
    }

    func setBadge(_ text: String?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let text, !text.isEmpty {
            badgeLayer.string = text
            badgeLayer.opacity = 1
        } else {
            badgeLayer.opacity = 0
        }
        CATransaction.commit()
    }

    // MARK: - Mouse Interaction

    override func mouseDown(with event: NSEvent) {
        guard let win = window else { return }
        dragStartScreenPoint = NSEvent.mouseLocation
        windowOriginAtDragStart = win.frame.origin
        didDrag = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStartScreenPoint else { return }
        let current = NSEvent.mouseLocation
        let dx = current.x - start.x
        let dy = current.y - start.y
        if !didDrag && hypot(dx, dy) > 4 {
            didDrag = true
            onDragBegan?()
        }
        if didDrag {
            let newOrigin = NSPoint(
                x: windowOriginAtDragStart.x + dx,
                y: windowOriginAtDragStart.y + dy
            )
            onDragMoved?(newOrigin)
        }
    }

    override func mouseUp(with event: NSEvent) {
        if didDrag {
            onDragEnded?()
        } else if dragStartScreenPoint != nil {
            if event.clickCount >= 2 {
                onDoubleClick?()
            } else {
                onPet?()
            }
        }
        dragStartScreenPoint = nil
        didDrag = false
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        contextMenuProvider?()
    }
}

/// Manages the floating window, animation playback, and autonomous behavior of a single active mascot.
final class MascotPetWindowController {
    let pack: MascotSpritePack
    private let panel: MascotPanel
    private let canvas: MascotCanvasView

    private(set) var state: MascotAnimationState = .idle
    private var frameIndex: Int = 0
    private var frameElapsed: TimeInterval = 0
    private var stateRemaining: TimeInterval = 2.5

    private var position: NSPoint
    private var velocity: CGVector = .zero
    private var facingRight: Bool = true
    private var isDragging: Bool = false
    private var badgeTimer: TimeInterval = 0
    private var currentBehavior: MascotBehaviorMode = .roamDesktop
    private var pixelCrisp: Bool = true
    private var targetDisplayHeight: CGFloat = 72

    private let onHideSelf: () -> Void
    private let onOpenSettings: () -> Void
    private let onChangeBehavior: (MascotBehaviorMode) -> Void
    private let onChangeSize: (Double) -> Void
    private let onToggleClickThrough: () -> Void
    private let isClickThroughProvider: () -> Bool

    init(
        pack: MascotSpritePack,
        initialOrigin: NSPoint,
        settings: LunaNotchSettings,
        onHideSelf: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void,
        onChangeBehavior: @escaping (MascotBehaviorMode) -> Void,
        onChangeSize: @escaping (Double) -> Void,
        onToggleClickThrough: @escaping () -> Void,
        isClickThroughProvider: @escaping () -> Bool
    ) {
        self.pack = pack
        self.position = initialOrigin
        self.onHideSelf = onHideSelf
        self.onOpenSettings = onOpenSettings
        self.onChangeBehavior = onChangeBehavior
        self.onChangeSize = onChangeSize
        self.onToggleClickThrough = onToggleClickThrough
        self.isClickThroughProvider = isClickThroughProvider

        let winSize = Self.windowSize(for: pack, targetHeight: CGFloat(settings.mascotSize))
        let frame = NSRect(origin: initialOrigin, size: winSize)

        panel = MascotPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isRestorable = false
        panel.disableSnapshotRestoration()
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]

        canvas = MascotCanvasView(frame: NSRect(origin: .zero, size: winSize))
        panel.contentView = canvas

        canvas.onPet = { [weak self] in self?.pet() }
        canvas.onDoubleClick = { [weak self] in self?.feed() }
        canvas.onDragBegan = { [weak self] in self?.beginDrag() }
        canvas.onDragMoved = { [weak self] origin in self?.moveDragged(to: origin) }
        canvas.onDragEnded = { [weak self] in self?.endDrag() }
        canvas.contextMenuProvider = { [weak self] in self?.buildContextMenu() ?? NSMenu() }

        applySettings(settings)
        renderCurrentFrame()
    }

    func show() {
        panel.orderFrontRegardless()
    }

    func hide() {
        panel.orderOut(nil)
    }

    func close() {
        panel.orderOut(nil)
        panel.contentView = nil
        panel.close()
    }

    func applySettings(_ settings: LunaNotchSettings) {
        let prevBehavior = currentBehavior
        currentBehavior = settings.mascotBehaviorMode
        pixelCrisp = settings.mascotPixelCrisp && pack.isPixelArt
        targetDisplayHeight = CGFloat(max(36, min(180, settings.mascotSize)))

        panel.ignoresMouseEvents = settings.mascotClickThrough
        panel.sharingType = settings.hideFromScreenRecording ? .none : .readOnly

        if settings.mascotBehaviorMode == .perchOnNotch {
            panel.level = .statusBar
        } else if settings.mascotAlwaysOnTop {
            panel.level = .floating
        } else {
            panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.normalWindow) - 1))
        }

        let newSize = Self.windowSize(for: pack, targetHeight: targetDisplayHeight)
        var newFrame = NSRect(origin: position, size: newSize)

        if prevBehavior != currentBehavior, let screen = currentScreen() {
            newFrame.origin = defaultOrigin(for: currentBehavior, on: screen, size: newSize)
            position = newFrame.origin
            velocity = .zero
            transition(to: .idle, duration: Double.random(in: 1.5...3.0))
        }

        panel.setFrame(newFrame, display: true)
        renderCurrentFrame()
    }

    func pet() {
        guard !isDragging else { return }
        velocity = .zero
        transition(to: .happy, duration: 2.0)
        showBadge("♥", duration: 1.8)
    }

    func feed() {
        guard !isDragging else { return }
        velocity = .zero
        transition(to: .eat, duration: 2.6)
        showBadge("🌻", duration: 2.2)
    }

    func tumbleRoll() {
        guard !isDragging else { return }
        velocity = .zero
        transition(to: .roll, duration: 1.8)
        showBadge("✨", duration: 1.4)
    }

    func groom() {
        guard !isDragging else { return }
        velocity = .zero
        transition(to: .groom, duration: 2.4)
        showBadge("✨", duration: 2.0)
    }

    func toggleSleep() {
        if state == .sleep {
            transition(to: .idle, duration: 2.0)
            canvas.setBadge(nil)
        } else {
            velocity = .zero
            transition(to: .sleep, duration: 12.0)
            canvas.setBadge("zZ")
        }
    }

    // MARK: - Dragging

    private func beginDrag() {
        isDragging = true
        velocity = .zero
        transition(to: .drag, duration: 999)
        canvas.setBadge(nil)
    }

    private func moveDragged(to origin: NSPoint) {
        position = origin
        panel.setFrameOrigin(origin)
    }

    private func endDrag() {
        isDragging = false
        guard let screen = currentScreen() else {
            transition(to: .idle, duration: 2.0)
            return
        }

        switch currentBehavior {
        case .stationary:
            transition(to: .idle, duration: Double.random(in: 2.5...5.0))
        case .perchOnNotch:
            let topY = screen.frame.maxY - panel.frame.height
            position.y = topY
            position.x = min(max(screen.frame.minX + 12, position.x), screen.frame.maxX - panel.frame.width - 12)
            panel.setFrameOrigin(position)
            transition(to: .idle, duration: Double.random(in: 2.0...4.0))
        case .roamDesktop, .followCursor:
            let floorY = screen.visibleFrame.minY
            if position.y > floorY + 8 {
                velocity = CGVector(dx: 0, dy: 0)
                transition(to: .fall, duration: 10.0)
            } else {
                position.y = floorY
                panel.setFrameOrigin(position)
                transition(to: .idle, duration: Double.random(in: 1.2...2.5))
            }
        }
    }

    // MARK: - Simulation Tick

    func step(dt: TimeInterval, speedMultiplier: Double) {
        let clampedDT = min(dt, 0.1)

        // Update transient badge timer (e.g. heart after petting)
        if badgeTimer > 0 {
            badgeTimer -= clampedDT
            if badgeTimer <= 0 && state != .sleep {
                canvas.setBadge(nil)
            }
        }

        advanceAnimationFrame(dt: clampedDT)

        guard !isDragging, let screen = currentScreen() else { return }

        let visible = screen.visibleFrame
        let winSize = panel.frame.size
        let baseWalkSpeed: CGFloat = 58.0 * CGFloat(max(0.3, speedMultiplier))
        let baseRunSpeed: CGFloat = 112.0 * CGFloat(max(0.3, speedMultiplier))

        // Gravity fall when dropped above floor
        if state == .fall {
            let floorY = visible.minY
            velocity.dy -= 1250.0 * CGFloat(clampedDT)
            position.y += velocity.dy * CGFloat(clampedDT)
            if position.y <= floorY {
                position.y = floorY
                velocity = .zero
                transition(to: .idle, duration: Double.random(in: 1.0...2.2))
            }
            panel.setFrameOrigin(position)
            return
        }

        switch currentBehavior {
        case .roamDesktop:
            stepRoam(
                dt: clampedDT,
                minX: visible.minX + 8,
                maxX: visible.maxX - winSize.width - 8,
                floorY: visible.minY,
                walkSpeed: baseWalkSpeed,
                runSpeed: baseRunSpeed
            )

        case .perchOnNotch:
            let notchBandHalf: CGFloat = min(220, screen.frame.width * 0.25)
            let minX = max(screen.frame.minX + 16, screen.frame.midX - notchBandHalf)
            let maxX = min(screen.frame.maxX - winSize.width - 16, screen.frame.midX + notchBandHalf - winSize.width)
            let perchY = screen.frame.maxY - winSize.height
            stepRoam(
                dt: clampedDT,
                minX: minX,
                maxX: max(minX, maxX),
                floorY: perchY,
                walkSpeed: baseWalkSpeed * 0.65,
                runSpeed: baseWalkSpeed * 0.9
            )

        case .followCursor:
            stepFollowCursor(
                dt: clampedDT,
                visible: visible,
                winSize: winSize,
                walkSpeed: baseWalkSpeed,
                runSpeed: baseRunSpeed
            )

        case .stationary:
            stateRemaining -= clampedDT
            if stateRemaining <= 0 {
                let roll = Double.random(in: 0...1)
                if roll < 0.35 {
                    transition(to: .idle, duration: Double.random(in: 2.5...5.0))
                } else if roll < 0.55 {
                    transition(to: .sit, duration: Double.random(in: 2.5...4.5))
                } else if roll < 0.72 {
                    transition(to: .eat, duration: Double.random(in: 2.4...3.6))
                } else if roll < 0.86 {
                    transition(to: .groom, duration: Double.random(in: 2.2...3.2))
                } else {
                    transition(to: .sleep, duration: Double.random(in: 6.0...11.0))
                }
            }
        }
    }

    private func stepRoam(
        dt: TimeInterval,
        minX: CGFloat,
        maxX: CGFloat,
        floorY: CGFloat,
        walkSpeed: CGFloat,
        runSpeed: CGFloat
    ) {
        if abs(position.y - floorY) > 1 {
            position.y = floorY
        }

        if state == .walk || state == .run || state == .roll {
            let speed: CGFloat
            switch state {
            case .run: speed = runSpeed
            case .roll: speed = runSpeed * 1.25
            default: speed = walkSpeed
            }
            let dir: CGFloat = facingRight ? 1 : -1
            position.x += dir * speed * CGFloat(dt)

            if position.x <= minX {
                position.x = minX
                facingRight = true
            } else if position.x >= maxX {
                position.x = maxX
                facingRight = false
            }
            panel.setFrameOrigin(position)
        } else {
            panel.setFrameOrigin(position)
        }

        stateRemaining -= dt
        if stateRemaining <= 0 {
            pickNextRoamState()
        }
    }

    private func pickNextRoamState() {
        let roll = Double.random(in: 0...1)
        if roll < 0.34 {
            if Double.random(in: 0...1) < 0.45 { facingRight.toggle() }
            transition(to: .walk, duration: Double.random(in: 2.5...5.5))
        } else if roll < 0.48 {
            if Double.random(in: 0...1) < 0.5 { facingRight.toggle() }
            transition(to: .run, duration: Double.random(in: 1.4...2.8))
        } else if roll < 0.56 {
            if Double.random(in: 0...1) < 0.5 { facingRight.toggle() }
            transition(to: .roll, duration: Double.random(in: 1.2...2.0))
        } else if roll < 0.68 {
            transition(to: .eat, duration: Double.random(in: 2.2...3.4))
        } else if roll < 0.78 {
            transition(to: .groom, duration: Double.random(in: 2.0...3.2))
        } else if roll < 0.88 {
            transition(to: .idle, duration: Double.random(in: 1.8...3.5))
        } else if roll < 0.94 {
            transition(to: .sit, duration: Double.random(in: 2.2...4.0))
        } else {
            transition(to: .sleep, duration: Double.random(in: 5.5...9.5))
        }
    }

    private func stepFollowCursor(
        dt: TimeInterval,
        visible: NSRect,
        winSize: CGSize,
        walkSpeed: CGFloat,
        runSpeed: CGFloat
    ) {
        if state == .happy || state == .eat || state == .groom || state == .roll {
            if state == .roll {
                let dir: CGFloat = facingRight ? 1 : -1
                position.x = min(max(visible.minX + 8, position.x + dir * runSpeed * 1.2 * CGFloat(dt)), visible.maxX - winSize.width - 8)
                panel.setFrameOrigin(position)
            }
            stateRemaining -= dt
            if stateRemaining <= 0 {
                transition(to: .idle, duration: 1.5)
            }
            return
        }

        let mouse = NSEvent.mouseLocation
        let centerX = position.x + winSize.width / 2
        let dx = mouse.x - centerX
        let dist = abs(dx)

        position.y = visible.minY

        if dist > 68 {
            facingRight = dx >= 0
            let shouldRun = dist > 260
            let desiredState: MascotAnimationState = shouldRun ? .run : .walk
            if state != desiredState {
                transition(to: desiredState, duration: 10.0)
            }
            let speed = shouldRun ? runSpeed : walkSpeed
            let stepX = (dx >= 0 ? 1 : -1) * min(dist - 50, speed * CGFloat(dt))
            position.x = min(max(visible.minX + 8, position.x + stepX), visible.maxX - winSize.width - 8)
            panel.setFrameOrigin(position)
        } else {
            if state == .walk || state == .run {
                transition(to: .sit, duration: Double.random(in: 3.0...6.0))
            } else {
                stateRemaining -= dt
                if stateRemaining <= 0 {
                    transition(to: state == .sit ? .idle : .sit, duration: Double.random(in: 2.5...5.0))
                }
            }
            panel.setFrameOrigin(position)
        }
    }

    // MARK: - Animation Helpers

    private func transition(to nextState: MascotAnimationState, duration: TimeInterval) {
        state = nextState
        stateRemaining = duration
        frameIndex = 0
        frameElapsed = 0
        if nextState == .sleep {
            canvas.setBadge("zZ")
        } else if badgeTimer <= 0 {
            canvas.setBadge(nil)
        }
        renderCurrentFrame()
    }

    private func advanceAnimationFrame(dt: TimeInterval) {
        let frames = pack.frames(for: state)
        guard !frames.isEmpty else { return }

        if frameIndex >= frames.count {
            frameIndex = 0
        }

        let currentDuration = max(0.03, frames[frameIndex].duration)
        frameElapsed += dt
        if frameElapsed >= currentDuration {
            frameElapsed -= currentDuration
            frameIndex = (frameIndex + 1) % frames.count
            renderCurrentFrame()
        }
    }

    private func renderCurrentFrame() {
        let frames = pack.frames(for: state)
        guard !frames.isEmpty else { return }
        let safeIdx = min(frameIndex, frames.count - 1)
        canvas.updateSprite(
            image: frames[safeIdx].image,
            facingRight: facingRight,
            pixelCrisp: pixelCrisp
        )
    }

    private func showBadge(_ text: String, duration: TimeInterval) {
        badgeTimer = duration
        canvas.setBadge(text)
    }

    // MARK: - Geometry & Screen Helpers

    private func currentScreen() -> NSScreen? {
        let center = NSPoint(x: panel.frame.midX, y: panel.frame.midY)
        return NSScreen.screens.first(where: { $0.frame.contains(center) }) ?? NSScreen.main ?? NSScreen.screens.first
    }

    private func defaultOrigin(for mode: MascotBehaviorMode, on screen: NSScreen, size: CGSize) -> NSPoint {
        switch mode {
        case .perchOnNotch:
            let x = screen.frame.midX - size.width / 2 + CGFloat.random(in: -90...90)
            let y = screen.frame.maxY - size.height
            return NSPoint(x: x, y: y)
        case .roamDesktop, .followCursor, .stationary:
            let minX = screen.visibleFrame.minX + 40
            let maxX = max(minX, screen.visibleFrame.maxX - size.width - 40)
            let x = CGFloat.random(in: minX...maxX)
            return NSPoint(x: x, y: screen.visibleFrame.minY)
        }
    }

    static func windowSize(for pack: MascotSpritePack, targetHeight: CGFloat) -> CGSize {
        let natW = max(1, pack.naturalSize.width)
        let natH = max(1, pack.naturalSize.height)
        let aspect = natW / natH
        let spriteH = max(36, min(180, targetHeight))
        let spriteW = max(36, min(260, spriteH * aspect))
        return CGSize(width: spriteW.rounded(), height: (spriteH + 18).rounded())
    }

    // MARK: - Context Menu

    private func buildContextMenu() -> NSMenu {
        let menu = NSMenu()

        let titleItem = NSMenuItem(title: pack.name, action: nil, keyEquivalent: "")
        titleItem.isEnabled = false
        menu.addItem(titleItem)
        menu.addItem(.separator())

        let petItem = NSMenuItem(title: "Pet \(pack.name) ♥", action: #selector(MascotMenuProxy.pet), keyEquivalent: "")
        let feedItem = NSMenuItem(title: "Feed Sunflower Seed 🌻", action: #selector(MascotMenuProxy.feed), keyEquivalent: "")
        let rollItem = NSMenuItem(title: "Play / Tumble Roll 🌀", action: #selector(MascotMenuProxy.roll), keyEquivalent: "")
        let groomItem = NSMenuItem(title: "Groom & Brush ✨", action: #selector(MascotMenuProxy.groom), keyEquivalent: "")
        let sleepItem = NSMenuItem(
            title: state == .sleep ? "Wake Up" : "Take a Nap (zZ)",
            action: #selector(MascotMenuProxy.toggleSleep),
            keyEquivalent: ""
        )

        let proxy = MascotMenuProxy(
            onPet: { [weak self] in self?.pet() },
            onFeed: { [weak self] in self?.feed() },
            onRoll: { [weak self] in self?.tumbleRoll() },
            onGroom: { [weak self] in self?.groom() },
            onToggleSleep: { [weak self] in self?.toggleSleep() },
            onBehavior: { [weak self] mode in self?.onChangeBehavior(mode) },
            onSize: { [weak self] size in self?.onChangeSize(size) },
            onToggleClickThrough: { [weak self] in self?.onToggleClickThrough() },
            onHide: { [weak self] in self?.onHideSelf() },
            onSettings: { [weak self] in self?.onOpenSettings() }
        )
        // Retain proxy for lifetime of menu
        objc_setAssociatedObject(menu, &MascotMenuProxy.associatedKey, proxy, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)

        petItem.target = proxy
        feedItem.target = proxy
        rollItem.target = proxy
        groomItem.target = proxy
        sleepItem.target = proxy
        menu.addItem(petItem)
        menu.addItem(feedItem)
        menu.addItem(rollItem)
        menu.addItem(groomItem)
        menu.addItem(sleepItem)

        menu.addItem(.separator())

        // Behavior submenu
        let behaviorItem = NSMenuItem(title: "Behavior", action: nil, keyEquivalent: "")
        let behaviorMenu = NSMenu()
        for mode in MascotBehaviorMode.allCases {
            let item = NSMenuItem(title: mode.rawValue, action: #selector(MascotMenuProxy.selectBehavior(_:)), keyEquivalent: "")
            item.target = proxy
            item.representedObject = mode.rawValue
            item.state = (mode == currentBehavior) ? .on : .off
            behaviorMenu.addItem(item)
        }
        behaviorItem.submenu = behaviorMenu
        menu.addItem(behaviorItem)

        // Size submenu
        let sizeItem = NSMenuItem(title: "Size", action: nil, keyEquivalent: "")
        let sizeMenu = NSMenu()
        for (label, value) in [("Small (52pt)", 52.0), ("Medium (72pt)", 72.0), ("Large (104pt)", 104.0), ("XL (136pt)", 136.0)] {
            let item = NSMenuItem(title: label, action: #selector(MascotMenuProxy.selectSize(_:)), keyEquivalent: "")
            item.target = proxy
            item.representedObject = value
            item.state = abs(Double(targetDisplayHeight) - value) < 10 ? .on : .off
            sizeMenu.addItem(item)
        }
        sizeItem.submenu = sizeMenu
        menu.addItem(sizeItem)

        let clickThroughItem = NSMenuItem(
            title: "Click-Through (Ghost Mode)",
            action: #selector(MascotMenuProxy.toggleClickThrough),
            keyEquivalent: ""
        )
        clickThroughItem.target = proxy
        clickThroughItem.state = isClickThroughProvider() ? .on : .off
        menu.addItem(clickThroughItem)

        menu.addItem(.separator())

        let hideItem = NSMenuItem(title: "Hide \(pack.name)", action: #selector(MascotMenuProxy.hideSelf), keyEquivalent: "")
        hideItem.target = proxy
        menu.addItem(hideItem)

        let settingsItem = NSMenuItem(title: "Mascot Settings…", action: #selector(MascotMenuProxy.openSettings), keyEquivalent: "")
        settingsItem.target = proxy
        menu.addItem(settingsItem)

        return menu
    }
}

private final class MascotMenuProxy: NSObject {
    static var associatedKey: UInt8 = 0

    let onPet: () -> Void
    let onFeed: () -> Void
    let onRoll: () -> Void
    let onGroom: () -> Void
    let onToggleSleep: () -> Void
    let onBehavior: (MascotBehaviorMode) -> Void
    let onSize: (Double) -> Void
    let onToggleClickThrough: () -> Void
    let onHide: () -> Void
    let onSettings: () -> Void

    init(
        onPet: @escaping () -> Void,
        onFeed: @escaping () -> Void,
        onRoll: @escaping () -> Void,
        onGroom: @escaping () -> Void,
        onToggleSleep: @escaping () -> Void,
        onBehavior: @escaping (MascotBehaviorMode) -> Void,
        onSize: @escaping (Double) -> Void,
        onToggleClickThrough: @escaping () -> Void,
        onHide: @escaping () -> Void,
        onSettings: @escaping () -> Void
    ) {
        self.onPet = onPet
        self.onFeed = onFeed
        self.onRoll = onRoll
        self.onGroom = onGroom
        self.onToggleSleep = onToggleSleep
        self.onBehavior = onBehavior
        self.onSize = onSize
        self.onToggleClickThrough = onToggleClickThrough
        self.onHide = onHide
        self.onSettings = onSettings
    }

    @objc func pet() { onPet() }
    @objc func feed() { onFeed() }
    @objc func roll() { onRoll() }
    @objc func groom() { onGroom() }
    @objc func toggleSleep() { onToggleSleep() }
    @objc func selectBehavior(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let mode = MascotBehaviorMode(rawValue: raw) {
            onBehavior(mode)
        }
    }
    @objc func selectSize(_ sender: NSMenuItem) {
        if let val = sender.representedObject as? Double {
            onSize(val)
        }
    }
    @objc func toggleClickThrough() { onToggleClickThrough() }
    @objc func hideSelf() { onHide() }
    @objc func openSettings() { onSettings() }
}
