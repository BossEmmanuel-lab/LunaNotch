import AppKit
import CoreImage
import Foundation
import PDFKit
import QuickLookUI
import UniformTypeIdentifiers
import Vision

enum ShelfImageFormat: String, CaseIterable {
    case png = "PNG"
    case jpeg = "JPEG"
    case heic = "HEIC"
    case pdf = "PDF"
}

private final class ShelfQuickLookController: NSObject, QLPreviewPanelDataSource {
    static let shared = ShelfQuickLookController()
    private var previewURL: URL?

    func preview(url: URL) {
        previewURL = url
        guard let panel = QLPreviewPanel.shared() else { return }
        panel.dataSource = self
        panel.reloadData()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        previewURL != nil ? 1 : 0
    }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        previewURL as NSURL?
    }
}

struct ShelfItem: Identifiable, Codable, Equatable {
    enum Kind: String, Codable {
        case file
        case text
        case url
    }

    let id: UUID
    let kind: Kind
    let title: String
    let pathOrContent: String
    let addedAt: Date

    var fileURL: URL? {
        kind == .file ? URL(fileURLWithPath: pathOrContent) : nil
    }

    var isImageFile: Bool {
        guard let url = fileURL else { return false }
        let ext = url.pathExtension.lowercased()
        return ["png", "jpg", "jpeg", "heic", "webp", "tiff", "bmp"].contains(ext)
    }
}

/// Persistent drag-and-drop Shelf & local file utilities (AirDrop, Share, Zip, Vision Background Removal).
/// Zero background timers; disk I/O happens strictly on user drop/delete actions.
final class ShelfManager: ObservableObject {
    @Published private(set) var items: [ShelfItem] = []
    @Published private(set) var statusBanner: String?

    private let storageURL: URL
    private let processingQueue = DispatchQueue(label: "com.lunanotch.shelf.processing", qos: .userInitiated)
    private var bannerWorkItem: DispatchWorkItem?

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        let dir = appSupport.appendingPathComponent("LunaNotch/Shelf", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.storageURL = dir.appendingPathComponent("items.json")
        load()
    }

    func addFiles(_ urls: [URL]) {
        var added = 0
        for url in urls {
            let path = url.standardizedFileURL.path
            guard !items.contains(where: { $0.kind == .file && $0.pathOrContent == path }) else { continue }
            items.insert(
                ShelfItem(id: UUID(), kind: .file, title: url.lastPathComponent, pathOrContent: path, addedAt: Date()),
                at: 0
            )
            added += 1
        }
        if added > 0 {
            save()
            flashBanner("Added \(added) item\(added == 1 ? "" : "s") to Shelf")
        }
    }

    func addTextOrURL(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let isURL = URL(string: trimmed)?.scheme != nil
        let title = isURL ? (URL(string: trimmed)?.host ?? trimmed) : String(trimmed.prefix(36))
        items.insert(
            ShelfItem(id: UUID(), kind: isURL ? .url : .text, title: title, pathOrContent: trimmed, addedAt: Date()),
            at: 0
        )
        save()
        flashBanner(isURL ? "Saved link to Shelf" : "Saved snippet to Shelf")
    }

    func remove(_ item: ShelfItem) {
        items.removeAll { $0.id == item.id }
        save()
    }

    func clearAll() {
        items.removeAll()
        save()
        flashBanner("Shelf cleared")
    }

    func openItem(_ item: ShelfItem) {
        switch item.kind {
        case .file:
            if let url = item.fileURL { NSWorkspace.shared.open(url) }
        case .url:
            if let url = URL(string: item.pathOrContent) { NSWorkspace.shared.open(url) }
        case .text:
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(item.pathOrContent, forType: .string)
            flashBanner("Copied snippet to clipboard")
        }
    }

    func quickLookItem(_ item: ShelfItem) {
        guard let url = item.fileURL else { return }
        ShelfQuickLookController.shared.preview(url: url)
    }

    /// Converts any image on the Shelf to PNG, JPEG, HEIC, or PDF offline (and strips EXIF metadata).
    func convertImage(_ item: ShelfItem, to format: ShelfImageFormat) {
        guard let url = item.fileURL, item.isImageFile else { return }
        flashBanner("Converting to \(format.rawValue)…")

        processingQueue.async { [weak self] in
            guard let self else { return }
            let baseName = url.deletingPathExtension().lastPathComponent
            let ext = format.rawValue.lowercased()
            let outURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(baseName)-lunanotch.\(ext)")

            if format == .pdf {
                guard let image = NSImage(contentsOf: url),
                      let page = PDFPage(image: image) else {
                    DispatchQueue.main.async { self.flashBanner("PDF export failed") }
                    return
                }
                let doc = PDFDocument()
                doc.insert(page, at: 0)
                if doc.write(to: outURL) {
                    DispatchQueue.main.async {
                        self.addFiles([outURL])
                        self.flashBanner("Exported \(format.rawValue)")
                    }
                }
                return
            }

            guard let ciImage = CIImage(contentsOf: url) else {
                DispatchQueue.main.async { self.flashBanner("Could not read image") }
                return
            }
            // Strip EXIF/GPS metadata by rendering clean bitmap via CIContext
            let context = CIContext()
            let colorSpace = ciImage.colorSpace ?? CGColorSpaceCreateDeviceRGB()

            do {
                let data: Data?
                switch format {
                case .png:
                    data = context.pngRepresentation(of: ciImage, format: .RGBA8, colorSpace: colorSpace, options: [:])
                case .jpeg:
                    data = context.jpegRepresentation(of: ciImage, colorSpace: colorSpace, options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.9])
                case .heic:
                    data = context.heifRepresentation(of: ciImage, format: .RGBA8, colorSpace: colorSpace, options: [:])
                case .pdf:
                    data = nil
                }

                guard let outData = data else {
                    DispatchQueue.main.async { self.flashBanner("Conversion failed") }
                    return
                }
                try outData.write(to: outURL, options: .atomic)
                DispatchQueue.main.async {
                    self.addFiles([outURL])
                    self.flashBanner("Saved \(format.rawValue) (metadata stripped)")
                }
            } catch {
                DispatchQueue.main.async { self.flashBanner("Conversion failed") }
            }
        }
    }

    func airDropItem(_ item: ShelfItem) {
        guard let url = item.fileURL else { return }
        airDropURLs([url])
    }

    func airDropAllFiles() {
        let urls = items.compactMap(\.fileURL)
        guard !urls.isEmpty else { return }
        airDropURLs(urls)
    }

    func airDropURLs(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        DispatchQueue.main.async {
            if let service = NSSharingService(named: .sendViaAirDrop), service.canPerform(withItems: urls) {
                service.perform(withItems: urls)
                self.flashBanner("AirDrop ready (\(urls.count))")
            } else {
                self.flashBanner("AirDrop unavailable")
            }
        }
    }

    /// Zips all file items currently on the shelf into a temporary archive and adds the zip to the shelf.
    func zipShelfFiles() {
        let urls = items.compactMap(\.fileURL)
        guard !urls.isEmpty else { return }
        flashBanner("Zipping \(urls.count) files…")

        processingQueue.async { [weak self] in
            guard let self else { return }
            let zipName = "LunaNotchShelf-\(Int(Date().timeIntervalSince1970)).zip"
            let outURL = FileManager.default.temporaryDirectory.appendingPathComponent(zipName)
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
            proc.arguments = ["-j", "-q", outURL.path] + urls.map(\.path)
            do {
                try proc.run()
                proc.waitUntilExit()
                if proc.terminationStatus == 0 {
                    DispatchQueue.main.async {
                        self.addFiles([outURL])
                        self.flashBanner("Created \(zipName)")
                    }
                }
            } catch {
                DispatchQueue.main.async { self.flashBanner("Zip failed") }
            }
        }
    }

    /// On-device Vision framework background removal (macOS 14+, 100% offline).
    func removeBackground(for item: ShelfItem) {
        guard let url = item.fileURL, item.isImageFile else { return }
        flashBanner("Removing background…")

        processingQueue.async { [weak self] in
            guard let self else { return }
            guard let ciImage = CIImage(contentsOf: url) else {
                DispatchQueue.main.async { self.flashBanner("Could not read image") }
                return
            }

            let request = VNGenerateForegroundInstanceMaskRequest()
            let handler = VNImageRequestHandler(ciImage: ciImage, options: [:])
            do {
                try handler.perform([request])
                guard let result = request.results?.first else {
                    DispatchQueue.main.async { self.flashBanner("No subject detected") }
                    return
                }
                let maskedBuffer = try result.generateMaskedImage(
                    ofInstances: result.allInstances,
                    from: handler,
                    croppedToInstancesExtent: true
                )
                let outputCI = CIImage(cvPixelBuffer: maskedBuffer)
                let context = CIContext()
                guard let cgImage = context.createCGImage(outputCI, from: outputCI.extent) else { return }
                let rep = NSBitmapImageRep(cgImage: cgImage)
                guard let pngData = rep.representation(using: .png, properties: [:]) else { return }

                let baseName = url.deletingPathExtension().lastPathComponent
                let outURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(baseName)-nobg.png")
                try pngData.write(to: outURL, options: .atomic)

                DispatchQueue.main.async {
                    self.addFiles([outURL])
                    self.flashBanner("Background removed")
                }
            } catch {
                DispatchQueue.main.async { self.flashBanner("Background removal failed") }
            }
        }
    }

    private func flashBanner(_ text: String) {
        bannerWorkItem?.cancel()
        statusBanner = text
        let work = DispatchWorkItem { [weak self] in
            self?.statusBanner = nil
        }
        bannerWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4, execute: work)
    }

    private func load() {
        guard let data = try? Data(contentsOf: storageURL),
              let decoded = try? JSONDecoder().decode([ShelfItem].self, from: data) else {
            return
        }
        items = decoded
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: storageURL, options: .atomic)
    }
}
