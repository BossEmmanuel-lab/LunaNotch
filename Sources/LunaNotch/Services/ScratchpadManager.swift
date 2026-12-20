import Foundation

/// Zero-CPU persistent Quick Scratchpad saved to `~/Library/Application Support/LunaNotch/Scratchpad/notes.txt`.
final class ScratchpadManager: ObservableObject {
    @Published var text: String = "" {
        didSet { scheduleSave() }
    }

    private let fileURL: URL
    private var saveWorkItem: DispatchWorkItem?

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        let dir = appSupport.appendingPathComponent("LunaNotch/Scratchpad", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = dir.appendingPathComponent("notes.txt")

        if let existing = try? String(contentsOf: fileURL, encoding: .utf8) {
            self.text = existing
        }
    }

    func clear() {
        text = ""
    }

    private func scheduleSave() {
        saveWorkItem?.cancel()
        let content = text
        let url = fileURL
        let work = DispatchWorkItem {
            try? content.write(to: url, atomically: true, encoding: .utf8)
        }
        saveWorkItem = work
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.5, execute: work)
    }
}
