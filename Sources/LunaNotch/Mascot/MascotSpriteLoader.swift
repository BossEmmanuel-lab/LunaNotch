import AppKit
import CoreGraphics
import Foundation
import ImageIO

/// Loads custom desktop mascots from `~/Library/Application Support/LunaNotch/Mascots`.
/// Natively supports:
/// 1. Mochi / Aseprite JSON + PNG sprite sheet exports (`frames: [...]` or `frames: {...}` + `meta.image`)
/// 2. Multi-state mascot folders (with optional `mascot.json` manifest or state-named files like `idle.json`, `walk.json`, `sleep.gif`, etc.)
/// 3. Animated GIFs (`.gif`)
/// 4. Horizontal PNG sprite strips or static PNGs (`.png`)
enum MascotSpriteLoader {
    private struct MascotManifest: Decodable {
        let name: String?
        let author: String?
        let pixelArt: Bool?
        let states: [String: String]?
    }

    private struct SpriteRect: Decodable {
        let x: Int
        let y: Int
        let w: Int
        let h: Int
    }

    private struct AsepriteFrameEntry: Decodable {
        let filename: String?
        let frame: SpriteRect
        let duration: Double?
    }

    private struct AsepriteMeta: Decodable {
        let app: String?
        let image: String?
    }

    private struct AsepriteArraySheet: Decodable {
        let frames: [AsepriteFrameEntry]
        let meta: AsepriteMeta?
    }

    private struct AsepriteDictSheet: Decodable {
        let frames: [String: AsepriteFrameEntry]
        let meta: AsepriteMeta?
    }

    // MARK: - Directory Discovery

    static func loadCustomPacks(from directory: URL) -> [MascotSpritePack] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var packs: [MascotSpritePack] = []
        var consumedPNGs = Set<String>()

        // Pass 1: Directories and JSON sprite sheets (which pair with a sibling PNG)
        let sorted = entries.sorted { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }

        for url in sorted {
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            if isDir {
                if let pack = loadFolderPack(at: url) {
                    packs.append(pack)
                }
            } else if url.pathExtension.lowercased() == "json" {
                if let (pack, imageName) = loadSingleSheetPack(jsonURL: url) {
                    packs.append(pack)
                    if let imageName {
                        consumedPNGs.insert(imageName.lowercased())
                    }
                    consumedPNGs.insert(url.deletingPathExtension().lastPathComponent.lowercased() + ".png")
                }
            }
        }

        // Pass 2: Standalone GIFs and PNGs not already consumed by a sibling JSON sheet
        for url in sorted {
            let isDir = (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard !isDir else { continue }
            let ext = url.pathExtension.lowercased()
            let fileName = url.lastPathComponent.lowercased()

            if ext == "gif" {
                if let pack = loadStandaloneImagePack(at: url, formatLabel: "GIF") {
                    packs.append(pack)
                }
            } else if ext == "png", !consumedPNGs.contains(fileName) {
                if let pack = loadStandaloneImagePack(at: url, formatLabel: "PNG") {
                    packs.append(pack)
                }
            }
        }

        return packs
    }

    // MARK: - Import Helper

    /// Imports a user-selected file (`.json` Mochi/Aseprite sheet, `.gif`, `.png`, or folder)
    /// into `mascotsDirectory` and returns the destination URL.
    static func importMascot(from sourceURL: URL, into mascotsDirectory: URL) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: mascotsDirectory, withIntermediateDirectories: true)

        let isDir = (try? sourceURL.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
        let baseName = sourceURL.deletingPathExtension().lastPathComponent

        if isDir {
            let dest = uniqueDestination(in: mascotsDirectory, baseName: sourceURL.lastPathComponent, ext: nil)
            try fm.copyItem(at: sourceURL, to: dest)
            return dest
        }

        let ext = sourceURL.pathExtension.lowercased()
        if ext == "json" {
            // Put Mochi/Aseprite JSON + its referenced PNG neatly in a subfolder
            let folderDest = uniqueDestination(in: mascotsDirectory, baseName: baseName, ext: nil)
            try fm.createDirectory(at: folderDest, withIntermediateDirectories: true)

            let jsonDest = folderDest.appendingPathComponent(sourceURL.lastPathComponent)
            try fm.copyItem(at: sourceURL, to: jsonDest)

            // Locate sibling PNG from meta.image or matching basename
            if let pngURL = resolveReferencedImage(forJSON: sourceURL), fm.fileExists(atPath: pngURL.path) {
                let pngDest = folderDest.appendingPathComponent(pngURL.lastPathComponent)
                try fm.copyItem(at: pngURL, to: pngDest)
            }
            return folderDest
        } else {
            let dest = uniqueDestination(in: mascotsDirectory, baseName: baseName, ext: ext)
            try fm.copyItem(at: sourceURL, to: dest)
            return dest
        }
    }

    // MARK: - Folder Pack Loader

    private static func loadFolderPack(at folderURL: URL) -> MascotSpritePack? {
        let fm = FileManager.default
        let manifestURL = folderURL.appendingPathComponent("mascot.json")
        let manifest: MascotManifest? = {
            guard let data = try? Data(contentsOf: manifestURL) else { return nil }
            return try? JSONDecoder().decode(MascotManifest.self, from: data)
        }()

        var animations: [MascotAnimationState: [MascotSpriteFrame]] = [:]
        var detectedApp: String?
        var naturalSize = CGSize(width: 64, height: 64)

        if let stateMap = manifest?.states {
            for (stateName, fileName) in stateMap {
                guard let state = MascotAnimationState(rawValue: stateName.lowercased()) else { continue }
                let fileURL = folderURL.appendingPathComponent(fileName)
                if let loaded = loadFrames(from: fileURL) {
                    animations[state] = loaded.frames
                    naturalSize = loaded.frameSize
                    if detectedApp == nil { detectedApp = loaded.appName }
                }
            }
        }

        if animations.isEmpty {
            guard let files = try? fm.contentsOfDirectory(
                at: folderURL,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else {
                return nil
            }

            let sorted = files.sorted { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }
            var consumedPNGs = Set<String>()

            // Check JSON sprite sheets first
            for file in sorted where file.pathExtension.lowercased() == "json" && file.lastPathComponent.lowercased() != "mascot.json" {
                if let loaded = loadJSONSpriteSheet(at: file) {
                    if let img = loaded.imageFileName { consumedPNGs.insert(img.lowercased()) }
                    consumedPNGs.insert(file.deletingPathExtension().lastPathComponent.lowercased() + ".png")
                    if detectedApp == nil { detectedApp = loaded.appName }
                    naturalSize = loaded.frameSize

                    let state = inferState(from: file.deletingPathExtension().lastPathComponent)
                    if let state {
                        animations[state] = loaded.frames
                    } else {
                        // Single general sheet (e.g. direct Mochi export like `pixel_cat_run_8f.json`)
                        applySingleSheetFallback(frames: loaded.frames, fileName: file.deletingPathExtension().lastPathComponent, into: &animations)
                    }
                }
            }

            // Check remaining GIFs and PNGs
            for file in sorted {
                let ext = file.pathExtension.lowercased()
                let nameLower = file.lastPathComponent.lowercased()
                guard ext == "gif" || (ext == "png" && !consumedPNGs.contains(nameLower)) else { continue }
                if let loaded = loadFrames(from: file) {
                    naturalSize = loaded.frameSize
                    let state = inferState(from: file.deletingPathExtension().lastPathComponent)
                    if let state {
                        if animations[state] == nil { animations[state] = loaded.frames }
                    } else if animations.isEmpty {
                        applySingleSheetFallback(frames: loaded.frames, fileName: file.deletingPathExtension().lastPathComponent, into: &animations)
                    }
                }
            }
        }

        guard !animations.isEmpty else { return nil }

        let displayName = manifest?.name ?? prettifyName(folderURL.lastPathComponent)
        let sourceTag = detectedApp ?? manifest?.author ?? "Custom"
        let totalFrames = animations.values.reduce(0) { $0 + $1.count }
        let previewFrame = animations[.idle]?.first ?? animations[.walk]?.first ?? animations.values.first?.first
        let preview = previewFrame.map {
            NSImage(cgImage: $0.image, size: NSSize(width: $0.image.width, height: $0.image.height))
        }

        return MascotSpritePack(
            id: "custom.\(folderURL.lastPathComponent)",
            name: displayName,
            subtitle: "\(sourceTag) · \(totalFrames) frames",
            source: .custom(folderURL),
            animations: animations,
            naturalSize: naturalSize,
            isPixelArt: manifest?.pixelArt ?? true,
            previewImage: preview
        )
    }

    // MARK: - Single Sheet / Standalone Loaders

    private static func loadSingleSheetPack(jsonURL: URL) -> (MascotSpritePack, String?)? {
        guard let loaded = loadJSONSpriteSheet(at: jsonURL), !loaded.frames.isEmpty else { return nil }

        var animations: [MascotAnimationState: [MascotSpriteFrame]] = [:]
        let stem = jsonURL.deletingPathExtension().lastPathComponent
        applySingleSheetFallback(frames: loaded.frames, fileName: stem, into: &animations)

        let sourceTag = loaded.appName ?? "Sprite Sheet"
        let previewFrame = loaded.frames.first
        let preview = previewFrame.map {
            NSImage(cgImage: $0.image, size: NSSize(width: $0.image.width, height: $0.image.height))
        }

        let pack = MascotSpritePack(
            id: "custom.\(jsonURL.lastPathComponent)",
            name: prettifyName(stem),
            subtitle: "\(sourceTag) · \(loaded.frames.count) frames",
            source: .custom(jsonURL),
            animations: animations,
            naturalSize: loaded.frameSize,
            isPixelArt: true,
            previewImage: preview
        )
        return (pack, loaded.imageFileName)
    }

    private static func loadStandaloneImagePack(at url: URL, formatLabel: String) -> MascotSpritePack? {
        guard let loaded = loadFrames(from: url), !loaded.frames.isEmpty else { return nil }

        var animations: [MascotAnimationState: [MascotSpriteFrame]] = [:]
        let stem = url.deletingPathExtension().lastPathComponent
        applySingleSheetFallback(frames: loaded.frames, fileName: stem, into: &animations)

        let preview = loaded.frames.first.map {
            NSImage(cgImage: $0.image, size: NSSize(width: $0.image.width, height: $0.image.height))
        }

        return MascotSpritePack(
            id: "custom.\(url.lastPathComponent)",
            name: prettifyName(stem),
            subtitle: "\(formatLabel) · \(loaded.frames.count) frame\(loaded.frames.count == 1 ? "" : "s")",
            source: .custom(url),
            animations: animations,
            naturalSize: loaded.frameSize,
            isPixelArt: true,
            previewImage: preview
        )
    }

    // MARK: - Frame Extraction

    private struct LoadedFrames {
        let frames: [MascotSpriteFrame]
        let frameSize: CGSize
        let appName: String?
        let imageFileName: String?
    }

    private static func loadFrames(from url: URL) -> LoadedFrames? {
        switch url.pathExtension.lowercased() {
        case "json":
            return loadJSONSpriteSheet(at: url)
        case "gif":
            return loadAnimatedGIF(at: url)
        case "png", "webp", "jpg", "jpeg":
            return loadPNGOrStrip(at: url)
        default:
            return nil
        }
    }

    private static func loadJSONSpriteSheet(at jsonURL: URL) -> LoadedFrames? {
        guard let data = try? Data(contentsOf: jsonURL) else { return nil }

        let entries: [AsepriteFrameEntry]
        let meta: AsepriteMeta?

        if let arrSheet = try? JSONDecoder().decode(AsepriteArraySheet.self, from: data) {
            entries = arrSheet.frames
            meta = arrSheet.meta
        } else if let dictSheet = try? JSONDecoder().decode(AsepriteDictSheet.self, from: data) {
            entries = dictSheet.frames
                .sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
                .map(\.value)
            meta = dictSheet.meta
        } else {
            return nil
        }

        guard !entries.isEmpty,
              let imageURL = resolveReferencedImage(forJSON: jsonURL, metaImage: meta?.image),
              let sheetCG = loadCGImage(at: imageURL) else {
            return nil
        }

        var frames: [MascotSpriteFrame] = []
        var frameSize = CGSize(width: entries[0].frame.w, height: entries[0].frame.h)

        for entry in entries {
            let rect = CGRect(x: entry.frame.x, y: entry.frame.y, width: entry.frame.w, height: entry.frame.h)
            if let cropped = sheetCG.cropping(to: rect) {
                let durMs = entry.duration ?? 100.0
                let durSec = max(0.03, durMs / 1000.0)
                frames.append(MascotSpriteFrame(image: cropped, duration: durSec))
                frameSize = CGSize(width: cropped.width, height: cropped.height)
            }
        }

        guard !frames.isEmpty else { return nil }
        return LoadedFrames(frames: frames, frameSize: frameSize, appName: meta?.app, imageFileName: imageURL.lastPathComponent)
    }

    private static func loadAnimatedGIF(at url: URL) -> LoadedFrames? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let count = CGImageSourceGetCount(src)
        guard count > 0 else { return nil }

        var frames: [MascotSpriteFrame] = []
        var frameSize = CGSize(width: 64, height: 64)

        for i in 0..<count {
            guard let img = CGImageSourceCreateImageAtIndex(src, i, nil) else { continue }
            frameSize = CGSize(width: img.width, height: img.height)
            let props = CGImageSourceCopyPropertiesAtIndex(src, i, nil) as? [CFString: Any]
            let gifProps = props?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
            let delay = (gifProps?[kCGImagePropertyGIFUnclampedDelayTime] as? Double)
                ?? (gifProps?[kCGImagePropertyGIFDelayTime] as? Double)
                ?? 0.1
            frames.append(MascotSpriteFrame(image: img, duration: max(0.04, delay)))
        }

        guard !frames.isEmpty else { return nil }
        return LoadedFrames(frames: frames, frameSize: frameSize, appName: "GIF", imageFileName: url.lastPathComponent)
    }

    private static func loadPNGOrStrip(at url: URL) -> LoadedFrames? {
        guard let cgImage = loadCGImage(at: url) else { return nil }
        let w = cgImage.width
        let h = cgImage.height
        guard w > 0, h > 0 else { return nil }

        // Auto-slice classic horizontal square sprite strips (e.g. 256x32 -> 8 frames of 32x32)
        if w >= h * 2 && w % h == 0 {
            let count = w / h
            var frames: [MascotSpriteFrame] = []
            for i in 0..<count {
                let rect = CGRect(x: i * h, y: 0, width: h, height: h)
                if let cropped = cgImage.cropping(to: rect) {
                    frames.append(MascotSpriteFrame(image: cropped, duration: 0.12))
                }
            }
            if !frames.isEmpty {
                return LoadedFrames(frames: frames, frameSize: CGSize(width: h, height: h), appName: "Sprite Strip", imageFileName: url.lastPathComponent)
            }
        }

        return LoadedFrames(
            frames: [MascotSpriteFrame(image: cgImage, duration: 0.4)],
            frameSize: CGSize(width: w, height: h),
            appName: "PNG",
            imageFileName: url.lastPathComponent
        )
    }

    // MARK: - Helpers

    private static func resolveReferencedImage(forJSON jsonURL: URL, metaImage: String? = nil) -> URL? {
        let dir = jsonURL.deletingLastPathComponent()
        let fm = FileManager.default

        if let metaImage, !metaImage.isEmpty {
            let candidate = dir.appendingPathComponent(metaImage)
            if fm.fileExists(atPath: candidate.path) { return candidate }
        } else if let data = try? Data(contentsOf: jsonURL) {
            if let arrSheet = try? JSONDecoder().decode(AsepriteArraySheet.self, from: data),
               let img = arrSheet.meta?.image {
                let candidate = dir.appendingPathComponent(img)
                if fm.fileExists(atPath: candidate.path) { return candidate }
            } else if let dictSheet = try? JSONDecoder().decode(AsepriteDictSheet.self, from: data),
                      let img = dictSheet.meta?.image {
                let candidate = dir.appendingPathComponent(img)
                if fm.fileExists(atPath: candidate.path) { return candidate }
            }
        }

        let sameStem = jsonURL.deletingPathExtension().appendingPathExtension("png")
        if fm.fileExists(atPath: sameStem.path) { return sameStem }
        return nil
    }

    private static func loadCGImage(at url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    private static func inferState(from stem: String) -> MascotAnimationState? {
        let lower = stem.lowercased()
        let tokens = lower.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        // Only treat as explicit state file when filename is dedicated to a state (e.g., "idle", "cat_sleep", "walk_4f")
        for state in MascotAnimationState.allCases {
            if lower == state.rawValue || tokens.first == state.rawValue {
                return state
            }
        }
        return nil
    }

    private static func applySingleSheetFallback(
        frames: [MascotSpriteFrame],
        fileName: String,
        into animations: inout [MascotAnimationState: [MascotSpriteFrame]]
    ) {
        let lower = fileName.lowercased()
        if frames.count == 1 {
            animations[.idle] = frames
            animations[.walk] = frames
            return
        }

        if lower.contains("run") || lower.contains("walk") || lower.contains("hop") || lower.contains("move") {
            animations[.walk] = frames
            animations[.run] = frames
            // Use first frame for resting idle so the pet pauses naturally between trots
            animations[.idle] = [MascotSpriteFrame(image: frames[0].image, duration: 0.5)]
        } else {
            animations[.idle] = frames
            animations[.walk] = frames
        }
    }

    private static func prettifyName(_ raw: String) -> String {
        let cleaned = raw
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return "Custom Mascot" }
        return cleaned.split(separator: " ").map { word in
            word.prefix(1).uppercased() + word.dropFirst()
        }.joined(separator: " ")
    }

    private static func uniqueDestination(in directory: URL, baseName: String, ext: String?) -> URL {
        let fm = FileManager.default
        var candidate = ext.map { directory.appendingPathComponent("\(baseName).\($0)") }
            ?? directory.appendingPathComponent(baseName)
        var counter = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = ext.map { directory.appendingPathComponent("\(baseName)-\(counter).\($0)") }
                ?? directory.appendingPathComponent("\(baseName)-\(counter)")
            counter += 1
        }
        return candidate
    }
}
