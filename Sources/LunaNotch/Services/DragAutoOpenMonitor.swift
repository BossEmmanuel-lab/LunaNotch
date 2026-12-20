import AppKit
import Foundation

/// Event-driven drag detector (0% idle CPU — only fires during active mouse drags).
/// Automatically opens the notch Shelf when dragging a file near the top-center of the screen.
final class DragAutoOpenMonitor {
    private var dragMonitor: Any?
    private var upMonitor: Any?
    private var lastChangeCount: Int = NSPasteboard(name: .drag).changeCount
    private var isFileDragSession: Bool = false
    private let onNearTopFileDrag: (Bool) -> Void

    init(onNearTopFileDrag: @escaping (Bool) -> Void) {
        self.onNearTopFileDrag = onNearTopFileDrag
        start()
    }

    deinit {
        stop()
    }

    func start() {
        stop()
        dragMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseDragged) { [weak self] _ in
            self?.handleDrag()
        }
        upMonitor = NSEvent.addGlobalMonitorForEvents(matching: .leftMouseUp) { [weak self] _ in
            guard let self, self.isFileDragSession else { return }
            self.isFileDragSession = false
            DispatchQueue.main.async { self.onNearTopFileDrag(false) }
        }
    }

    func stop() {
        if let m = dragMonitor { NSEvent.removeMonitor(m); dragMonitor = nil }
        if let m = upMonitor { NSEvent.removeMonitor(m); upMonitor = nil }
    }

    private func handleDrag() {
        let pb = NSPasteboard(name: .drag)
        if pb.changeCount != lastChangeCount {
            lastChangeCount = pb.changeCount
            let types = pb.types ?? []
            isFileDragSession = types.contains(.fileURL)
        }
        guard isFileDragSession else { return }

        let loc = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(loc) }) else { return }
        let distFromTop = screen.frame.maxY - loc.y
        let distFromCenter = abs(loc.x - screen.frame.midX)

        if distFromTop <= 95 && distFromCenter <= 320 {
            DispatchQueue.main.async { [weak self] in
                self?.onNearTopFileDrag(true)
            }
        }
    }
}
