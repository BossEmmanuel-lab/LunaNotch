import AppKit
import CoreGraphics
import Foundation

enum MascotAnimationState: String, CaseIterable, Codable, Hashable {
    case idle
    case walk
    case run
    case sit
    case sleep
    case drag
    case fall
    case happy
    case eat
    case roll
    case groom
}

struct MascotSpriteFrame {
    let image: CGImage
    let duration: TimeInterval
}

enum MascotSource: Equatable {
    case builtIn
    case custom(URL)

    var isCustom: Bool {
        if case .custom = self { return true }
        return false
    }

    var url: URL? {
        if case .custom(let url) = self { return url }
        return nil
    }
}

struct MascotSpritePack: Identifiable {
    let id: String
    let name: String
    let subtitle: String
    let source: MascotSource
    let animations: [MascotAnimationState: [MascotSpriteFrame]]
    let naturalSize: CGSize
    let isPixelArt: Bool
    let previewImage: NSImage?

    var availableStates: [MascotAnimationState] {
        MascotAnimationState.allCases.filter { !(animations[$0]?.isEmpty ?? true) }
    }

    var totalFrameCount: Int {
        animations.values.reduce(0) { $0 + $1.count }
    }

    /// Returns the best matching animation frames for the requested state,
    /// falling back gracefully when a custom sprite pack only supplies a subset of states
    /// (for example, a single Mochi sprite sheet export).
    func frames(for state: MascotAnimationState) -> [MascotSpriteFrame] {
        if let direct = animations[state], !direct.isEmpty {
            return direct
        }
        let fallbackOrder: [MascotAnimationState]
        switch state {
        case .idle:
            fallbackOrder = [.sit, .walk, .run]
        case .walk:
            fallbackOrder = [.run, .idle]
        case .run:
            fallbackOrder = [.walk, .idle]
        case .sit:
            fallbackOrder = [.idle, .sleep, .walk]
        case .sleep:
            fallbackOrder = [.sit, .idle, .walk]
        case .drag:
            fallbackOrder = [.fall, .idle, .walk]
        case .fall:
            fallbackOrder = [.drag, .idle, .walk]
        case .happy:
            fallbackOrder = [.idle, .walk, .run]
        case .eat:
            fallbackOrder = [.sit, .happy, .idle]
        case .roll:
            fallbackOrder = [.run, .walk, .happy]
        case .groom:
            fallbackOrder = [.sit, .idle, .happy]
        }
        for candidate in fallbackOrder {
            if let frames = animations[candidate], !frames.isEmpty {
                return frames
            }
        }
        return animations.values.first ?? []
    }
}
