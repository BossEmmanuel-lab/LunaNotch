import AppKit
import CoreGraphics
import Foundation

/// Procedurally rasterizes a richly detailed 64x64 pixel-art Golden Syrian Hamster mascot
/// with 11 distinct states and 8 handcrafted animation frames each (88 frames total).
enum BuiltInMascotSprites {
    private struct RGBA {
        let r: UInt8
        let g: UInt8
        let b: UInt8
        let a: UInt8

        static let clear       = RGBA(r: 0,   g: 0,   b: 0,   a: 0)
        static let outline     = RGBA(r: 52,  g: 31,  b: 22,  a: 255) // warm dark espresso ink
        static let outlineSoft = RGBA(r: 96,  g: 60,  b: 40,  a: 255) // interior contour line
        static let furDeep     = RGBA(r: 168, g: 92,  b: 34,  a: 255) // deep chestnut shadow
        static let furDark     = RGBA(r: 204, g: 124, b: 50,  a: 255) // caramel mid-shadow
        static let furMid      = RGBA(r: 236, g: 162, b: 82,  a: 255) // warm golden Syrian fur
        static let furLight    = RGBA(r: 250, g: 198, b: 126, a: 255) // sunlit honey highlight
        static let furRim      = RGBA(r: 255, g: 224, b: 172, a: 255) // top fur specular rim
        static let cream       = RGBA(r: 255, g: 247, b: 232, a: 255) // bright cream belly & cheeks
        static let creamMid    = RGBA(r: 247, g: 232, b: 208, a: 255) // warm cream midtone
        static let creamShade  = RGBA(r: 232, g: 208, b: 178, a: 255) // cream crease shadow
        static let earDark     = RGBA(r: 224, g: 122, b: 146, a: 255) // deep pink inner ear
        static let earInner    = RGBA(r: 248, g: 166, b: 184, a: 255) // soft pink inner ear
        static let earLight    = RGBA(r: 255, g: 204, b: 214, a: 255) // inner ear highlight
        static let pawDark     = RGBA(r: 226, g: 138, b: 154, a: 255) // paw toe crease
        static let paw         = RGBA(r: 250, g: 176, b: 188, a: 255) // tiny pink paws
        static let pawLight    = RGBA(r: 255, g: 210, b: 218, a: 255) // paw highlight
        static let nose        = RGBA(r: 242, g: 122, b: 146, a: 255) // glossy pink nose
        static let blush       = RGBA(r: 254, g: 142, b: 166, a: 255) // rosy cheek center
        static let blushSoft   = RGBA(r: 254, g: 184, b: 196, a: 255) // rosy cheek halo
        static let eye         = RGBA(r: 26,  g: 18,  b: 24,  a: 255) // glossy dark eye
        static let eyeIris     = RGBA(r: 72,  g: 46,  b: 52,  a: 255) // subtle warm iris glow
        static let white       = RGBA(r: 255, g: 255, b: 255, a: 255) // crisp specular highlight
        static let mouthPink   = RGBA(r: 226, g: 108, b: 128, a: 255) // open nibble mouth
        static let seedDark    = RGBA(r: 48,  g: 44,  b: 54,  a: 255) // sunflower seed shell
        static let seedMid     = RGBA(r: 92,  g: 86,  b: 98,  a: 255) // seed sheen
        static let seedStripe  = RGBA(r: 232, g: 226, b: 214, a: 255) // sunflower seed stripe
        static let heartOutline = RGBA(r: 178, g: 36, b: 82,  a: 255) // heart ink
        static let heart       = RGBA(r: 255, g: 84,  b: 132, a: 255) // heart fill
        static let heartLight  = RGBA(r: 255, g: 168, b: 196, a: 255) // heart glint
        static let sparkleGold = RGBA(r: 255, g: 222, b: 84,  a: 255) // golden sparkle
        static let sparkleWarm = RGBA(r: 255, g: 180, b: 64,  a: 255) // amber sparkle tip
        static let dustLight   = RGBA(r: 244, g: 238, b: 228, a: 230) // running dust puff
        static let dustShade   = RGBA(r: 216, g: 204, b: 190, a: 210) // dust shadow
        static let zzzFill     = RGBA(r: 158, g: 210, b: 255, a: 255) // sleepy zZ fill
        static let zzzOutline  = RGBA(r: 68,  g: 108, b: 164, a: 255) // sleepy zZ outline
        static let shadowMid   = RGBA(r: 36,  g: 24,  b: 18,  a: 72)  // ground shadow core
        static let shadowEdge  = RGBA(r: 36,  g: 24,  b: 18,  a: 36)  // ground shadow rim
    }

    private struct PixelCanvas {
        let width: Int
        let height: Int
        var pixels: [RGBA]

        init(width: Int = 64, height: Int = 64) {
            self.width = width
            self.height = height
            self.pixels = Array(repeating: .clear, count: width * height)
        }

        mutating func plot(_ x: Int, _ y: Int, _ color: RGBA) {
            guard x >= 0, x < width, y >= 0, y < height else { return }
            pixels[y * width + x] = color
        }

        func pixel(at x: Int, _ y: Int) -> RGBA {
            guard x >= 0, x < width, y >= 0, y < height else { return .clear }
            return pixels[y * width + x]
        }

        mutating func fillRect(x: Int, y: Int, w: Int, h: Int, color: RGBA) {
            for py in y..<(y + h) {
                for px in x..<(x + w) {
                    plot(px, py, color)
                }
            }
        }

        mutating func fillEllipse(cx: Double, cy: Double, rx: Double, ry: Double, color: RGBA) {
            let minX = max(0, Int(floor(cx - rx)))
            let maxX = min(width - 1, Int(ceil(cx + rx)))
            let minY = max(0, Int(floor(cy - ry)))
            let maxY = min(height - 1, Int(ceil(cy + ry)))
            for y in minY...maxY {
                for x in minX...maxX {
                    let dx = (Double(x) - cx) / max(0.1, rx)
                    let dy = (Double(y) - cy) / max(0.1, ry)
                    if dx * dx + dy * dy <= 1.0 {
                        plot(x, y, color)
                    }
                }
            }
        }

        /// Draws an ellipse with a soft pixel-art Bayer dither rim so fur color transitions look fluffy and hand-pixelled.
        mutating func fillFluffyEllipse(cx: Double, cy: Double, rx: Double, ry: Double, color: RGBA) {
            let minX = max(0, Int(floor(cx - rx - 1)))
            let maxX = min(width - 1, Int(ceil(cx + rx + 1)))
            let minY = max(0, Int(floor(cy - ry - 1)))
            let maxY = min(height - 1, Int(ceil(cy + ry + 1)))
            for y in minY...maxY {
                for x in minX...maxX {
                    let dx = (Double(x) - cx) / max(0.1, rx)
                    let dy = (Double(y) - cy) / max(0.1, ry)
                    let d = dx * dx + dy * dy
                    if d <= 0.88 || (d <= 1.04 && ((x + y) % 2 == 0)) {
                        plot(x, y, color)
                    }
                }
            }
        }

        /// Traces a clean 1-pixel ink outline around all opaque character pixels.
        mutating func applyOutline(_ outlineColor: RGBA = .outline) {
            let snapshot = pixels
            let dirs = [(-1, 0), (1, 0), (0, -1), (0, 1)]
            for y in 0..<height {
                for x in 0..<width {
                    guard snapshot[y * width + x].a == 0 else { continue }
                    var touchesOpaque = false
                    for (dx, dy) in dirs {
                        let nx = x + dx
                        let ny = y + dy
                        if nx >= 0, nx < width, ny >= 0, ny < height {
                            if snapshot[ny * width + nx].a == 255 {
                                touchesOpaque = true
                                break
                            }
                        }
                    }
                    if touchesOpaque {
                        plot(x, y, outlineColor)
                    }
                }
            }
        }

        mutating func drawGroundShadow(cx: Double, y: Int, rx: Double) {
            for dy in -1...1 {
                let rowRx = dy == 0 ? rx : rx * 0.72
                let col: RGBA = dy == 0 ? .shadowMid : .shadowEdge
                let minX = max(0, Int(floor(cx - rowRx)))
                let maxX = min(width - 1, Int(ceil(cx + rowRx)))
                for x in minX...maxX {
                    if pixel(at: x, y + dy).a == 0 {
                        plot(x, y + dy, col)
                    }
                }
            }
        }

        mutating func drawHeart(cx: Int, cy: Int, small: Bool = false) {
            let pattern: [String] = small ? [
                ".oo.oo.",
                "ohlhhho",
                "ohhhhho",
                ".ohhho.",
                "..oho..",
                "...o..."
            ] : [
                "..oo...oo..",
                ".ohho.ohho.",
                "ohllhohhho.",
                "ohlhhhhhhho",
                "ohhhhhhhhho",
                ".ohhhhhhho.",
                "..ohhhhho..",
                "...ohhho...",
                "....oho....",
                ".....o....."
            ]
            let halfW = (pattern.first?.count ?? 0) / 2
            let halfH = pattern.count / 2
            for (dy, row) in pattern.enumerated() {
                for (dx, ch) in row.enumerated() {
                    let px = cx - halfW + dx
                    let py = cy - halfH + dy
                    switch ch {
                    case "o": plot(px, py, .heartOutline)
                    case "h": plot(px, py, .heart)
                    case "l": plot(px, py, .heartLight)
                    default: break
                    }
                }
            }
        }

        mutating func drawSparkle(cx: Int, cy: Int, radius: Int) {
            plot(cx, cy, .white)
            for d in 1...radius {
                let col: RGBA = (d == 1) ? .white : (d == radius ? .sparkleWarm : .sparkleGold)
                plot(cx - d, cy, col)
                plot(cx + d, cy, col)
                plot(cx, cy - d, col)
                plot(cx, cy + d, col)
            }
            if radius >= 3 {
                plot(cx - 1, cy - 1, .sparkleGold)
                plot(cx + 1, cy - 1, .sparkleGold)
                plot(cx - 1, cy + 1, .sparkleGold)
                plot(cx + 1, cy + 1, .sparkleGold)
            }
        }

        mutating func drawSunflowerSeed(cx: Int, cy: Int, biteStage: Int) {
            // Detailed teardrop striped sunflower seed (shrinks as Hammy nibbles!)
            let rows: [(Int, String)] = [
                (-5, "...o..."),
                (-4, "..odo.."),
                (-3, ".odsdo."),
                (-2, "odsmddo"),
                (-1, "odssddo"),
                ( 0, "odssddo"),
                ( 1, "odmsddo"),
                ( 2, ".odsdo."),
                ( 3, "..odo.."),
                ( 4, "...o...")
            ]
            let skipTop = min(5, biteStage)
            for (idx, (dy, row)) in rows.enumerated() where idx >= skipTop {
                for (dx, ch) in row.enumerated() {
                    let px = cx - 3 + dx
                    let py = cy + dy
                    switch ch {
                    case "o": plot(px, py, .outline)
                    case "d": plot(px, py, .seedDark)
                    case "m": plot(px, py, .seedMid)
                    case "s": plot(px, py, .seedStripe)
                    default: break
                    }
                }
            }
        }

        mutating func drawDustPuff(cx: Double, cy: Double, r: Double) {
            fillEllipse(cx: cx, cy: cy + 0.6, rx: r, ry: r * 0.78, color: .dustShade)
            fillEllipse(cx: cx - 0.5, cy: cy - 0.4, rx: r * 0.85, ry: r * 0.65, color: .dustLight)
        }

        mutating func drawZ(x: Int, y: Int, large: Bool) {
            let pattern: [String] = large ? [
                "ooooooo",
                "offfffo",
                "ooooofo",
                "...ofo.",
                "..ofo..",
                ".ofo...",
                "ofooooo",
                "offfffo",
                "ooooooo"
            ] : [
                "ooooo",
                "offfo",
                "ooofo",
                ".ofo.",
                "ofooo",
                "offfo",
                "ooooo"
            ]
            for (dy, row) in pattern.enumerated() {
                for (dx, ch) in row.enumerated() {
                    if ch == "o" { plot(x + dx, y + dy, .zzzOutline) }
                    if ch == "f" { plot(x + dx, y + dy, .zzzFill) }
                }
            }
        }

        func makeCGImage() -> CGImage? {
            var bytes = [UInt8](repeating: 0, count: width * height * 4)
            for i in 0..<(width * height) {
                let p = pixels[i]
                let a = Double(p.a) / 255.0
                bytes[i * 4]     = UInt8(Double(p.r) * a)
                bytes[i * 4 + 1] = UInt8(Double(p.g) * a)
                bytes[i * 4 + 2] = UInt8(Double(p.b) * a)
                bytes[i * 4 + 3] = p.a
            }
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
            guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
            return CGImage(
                width: width,
                height: height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: bitmapInfo,
                provider: provider,
                decode: nil,
                shouldInterpolate: false,
                intent: .defaultIntent
            )
        }
    }

    // MARK: - Public Entry Point

    static func allBuiltInPacks() -> [MascotSpritePack] {
        [makeHamsterPack()]
    }

    // MARK: - 64x64 Golden Hamster Pack (11 states × 8 frames = 88 frames)

    private static func makeHamsterPack() -> MascotSpritePack {
        let animations: [MascotAnimationState: [MascotSpriteFrame]] = [
            .idle:  (0..<8).compactMap { makeFrame(duration: 0.16,  canvas: renderIdle(frame: $0)) },
            .walk:  (0..<8).compactMap { makeFrame(duration: 0.095, canvas: renderWalk(frame: $0)) },
            .run:   (0..<8).compactMap { makeFrame(duration: 0.065, canvas: renderRun(frame: $0)) },
            .sit:   (0..<8).compactMap { makeFrame(duration: 0.17,  canvas: renderSit(frame: $0)) },
            .sleep: (0..<8).compactMap { makeFrame(duration: 0.24,  canvas: renderSleep(frame: $0)) },
            .happy: (0..<8).compactMap { makeFrame(duration: 0.10,  canvas: renderHappy(frame: $0)) },
            .eat:   (0..<8).compactMap { makeFrame(duration: 0.11,  canvas: renderEat(frame: $0)) },
            .roll:  (0..<8).compactMap { makeFrame(duration: 0.075, canvas: renderRoll(frame: $0)) },
            .groom: (0..<8).compactMap { makeFrame(duration: 0.12,  canvas: renderGroom(frame: $0)) },
            .drag:  (0..<8).compactMap { makeFrame(duration: 0.09,  canvas: renderDrag(frame: $0)) },
            .fall:  (0..<8).compactMap { makeFrame(duration: 0.08,  canvas: renderFall(frame: $0)) }
        ]

        let preview = animations[.idle]?.first.map {
            NSImage(cgImage: $0.image, size: NSSize(width: 64, height: 64))
        }

        return MascotSpritePack(
            id: "builtin.hamster",
            name: "Hammy",
            subtitle: "Built-in · 64×64 Golden Hamster (11×8f)",
            source: .builtIn,
            animations: animations,
            naturalSize: CGSize(width: 64, height: 64),
            isPixelArt: true,
            previewImage: preview
        )
    }

    private static func makeFrame(duration: TimeInterval, canvas: PixelCanvas) -> MascotSpriteFrame? {
        guard let img = canvas.makeCGImage() else { return nil }
        return MascotSpriteFrame(image: img, duration: duration)
    }

    // MARK: - Detailed 64x64 Anatomical Primitives

    private enum EyeStyle {
        case normal
        case blink
        case happy
        case wide
        case sleepy
    }

    private static func drawEar(into c: inout PixelCanvas, cx: Double, cy: Double, scale: Double = 1.0) {
        c.fillEllipse(cx: cx, cy: cy, rx: 5.2 * scale, ry: 5.0 * scale, color: .furDark)
        c.fillEllipse(cx: cx - 0.5, cy: cy - 0.6, rx: 4.4 * scale, ry: 4.2 * scale, color: .furMid)
        c.fillEllipse(cx: cx - 1.0, cy: cy - 1.6, rx: 2.6 * scale, ry: 1.8 * scale, color: .furLight)
        c.fillEllipse(cx: cx + 0.3, cy: cy + 0.6, rx: 3.1 * scale, ry: 2.9 * scale, color: .earDark)
        c.fillEllipse(cx: cx + 0.2, cy: cy + 0.9, rx: 2.3 * scale, ry: 2.1 * scale, color: .earInner)
        c.fillEllipse(cx: cx - 0.3, cy: cy + 0.3, rx: 1.1 * scale, ry: 0.9 * scale, color: .earLight)
    }

    private static func drawDetailedPaw(into c: inout PixelCanvas, x: Int, y: Int, facingRight: Bool = true) {
        // Rounded pink paw with 3 tiny toe nubs
        c.fillEllipse(cx: Double(x), cy: Double(y), rx: 3.2, ry: 2.1, color: .paw)
        c.fillEllipse(cx: Double(x), cy: Double(y) - 0.7, rx: 2.2, ry: 1.0, color: .pawLight)
        let toeDir = facingRight ? 1 : -1
        c.plot(x + toeDir * 2, y + 1, .pawDark)
        c.plot(x + toeDir * 1, y + 1, .pawDark)
        c.plot(x, y + 1, .pawDark)
    }

    private static func drawGlossyEye(into c: inout PixelCanvas, x: Int, y: Int, style: EyeStyle) {
        switch style {
        case .normal:
            // Rich 5x5 glossy pixel eye with warm iris rim & dual white glints
            c.fillEllipse(cx: Double(x), cy: Double(y), rx: 2.6, ry: 2.7, color: .eye)
            c.plot(x, y + 2, .eyeIris)
            c.plot(x + 1, y + 1, .eyeIris)
            // Crisp upper-left 2x2 specular highlight
            c.plot(x - 1, y - 1, .white)
            c.plot(x, y - 1, .white)
            c.plot(x - 1, y, .white)
            // Tiny secondary lower-right glint
            c.plot(x + 1, y + 1, .white)

        case .blink:
            // Curved relaxed closed eyelid
            for dx in -2...2 {
                let dy = (abs(dx) == 2) ? 0 : 1
                c.plot(x + dx, y + dy, .outline)
                c.plot(x + dx, y + dy + 1, .outlineSoft)
            }

        case .happy:
            // Joyful `^` arch eye
            c.plot(x - 2, y + 1, .outline)
            c.plot(x - 1, y, .outline)
            c.plot(x, y - 1, .outline)
            c.plot(x + 1, y, .outline)
            c.plot(x + 2, y + 1, .outline)
            c.plot(x - 1, y + 1, .outlineSoft)
            c.plot(x + 1, y + 1, .outlineSoft)

        case .wide:
            // Big surprised 6x6 eye with bright shine
            c.fillEllipse(cx: Double(x), cy: Double(y), rx: 3.1, ry: 3.2, color: .eye)
            c.fillRect(x: x - 2, y: y - 2, w: 2, h: 2, color: .white)
            c.plot(x + 1, y + 1, .white)
            c.plot(x, y + 2, .eyeIris)

        case .sleepy:
            // Cozy downward `u` snoozing eye
            c.plot(x - 2, y - 1, .outline)
            c.plot(x - 1, y, .outline)
            c.plot(x, y + 1, .outline)
            c.plot(x + 1, y, .outline)
            c.plot(x + 2, y - 1, .outline)
        }
    }

    private static func drawRosyBlush(into c: inout PixelCanvas, cx: Int, cy: Int, strong: Bool = false) {
        c.fillEllipse(cx: Double(cx), cy: Double(cy), rx: strong ? 3.8 : 3.2, ry: strong ? 2.2 : 1.8, color: .blushSoft)
        c.fillEllipse(cx: Double(cx), cy: Double(cy), rx: strong ? 2.5 : 1.9, ry: strong ? 1.4 : 1.1, color: .blush)
        // Subtle anime-style pixel blush hash marks
        if strong {
            c.plot(cx - 1, cy, .white)
            c.plot(cx + 1, cy, .white)
        }
    }

    private static func drawWhiskers(into c: inout PixelCanvas, x: Int, y: Int, dir: Int) {
        c.plot(x, y, .outlineSoft)
        c.plot(x + dir, y, .outlineSoft)
        c.plot(x + dir * 2, y - 1, .creamShade)
        c.plot(x + dir * 3, y - 1, .creamShade)

        c.plot(x, y + 2, .outlineSoft)
        c.plot(x + dir, y + 2, .outlineSoft)
        c.plot(x + dir * 2, y + 2, .creamShade)
        c.plot(x + dir * 3, y + 3, .creamShade)
    }

    // MARK: - Quadruped 64x64 Side-Facing Hamster

    private static func drawQuadrupedHamster(
        into c: inout PixelCanvas,
        bodyOffsetY: Int = 0,
        stretchX: Double = 0,
        earTiltL: Int = 0,
        earTiltR: Int = 0,
        eyeStyle: EyeStyle = .normal,
        cheekPuff: Double = 0,
        tailWag: Int = 0,
        pawFL: (Int, Int) = (43, 54),
        pawFR: (Int, Int) = (35, 54),
        pawBL: (Int, Int) = (21, 54),
        pawBR: (Int, Int) = (15, 54)
    ) {
        let by = bodyOffsetY
        let byD = Double(by)

        // Fluffy cotton-ball tail on left
        let tailX = 10.5 - stretchX * 0.5
        let tailY = 41.5 + byD + Double(tailWag)
        c.fillEllipse(cx: tailX, cy: tailY, rx: 4.2, ry: 3.8, color: .creamShade)
        c.fillEllipse(cx: tailX - 0.4, cy: tailY - 0.6, rx: 3.4, ry: 3.0, color: .cream)
        c.fillEllipse(cx: tailX - 1.0, cy: tailY - 1.2, rx: 1.6, ry: 1.4, color: .white)

        // Far ear (behind head)
        drawEar(into: &c, cx: 34.0 + stretchX * 0.4, cy: 25.5 + byD + Double(earTiltL), scale: 0.92)

        // Far paws (behind body)
        drawDetailedPaw(into: &c, x: pawBR.0, y: pawBR.1 + by)
        drawDetailedPaw(into: &c, x: pawFR.0, y: pawFR.1 + by)

        // Chubby Syrian hamster torso with layered 5-tone golden shading
        c.fillEllipse(cx: 27.0, cy: 41.0 + byD, rx: 16.5 + stretchX, ry: 12.6 - stretchX * 0.25, color: .furDeep)
        c.fillEllipse(cx: 27.0, cy: 40.0 + byD, rx: 15.8 + stretchX, ry: 11.6 - stretchX * 0.25, color: .furDark)
        c.fillFluffyEllipse(cx: 27.5, cy: 38.2 + byD, rx: 14.5 + stretchX * 0.9, ry: 9.6, color: .furMid)
        c.fillFluffyEllipse(cx: 26.5, cy: 34.2 + byD, rx: 11.2 + stretchX * 0.6, ry: 5.0, color: .furLight)
        c.fillEllipse(cx: 26.0, cy: 31.8 + byD, rx: 7.4 + stretchX * 0.4, ry: 2.2, color: .furRim)

        // Syrian hamster cream saddle/belly band
        c.fillFluffyEllipse(cx: 29.0, cy: 47.6 + byD, rx: 13.0 + stretchX * 0.6, ry: 6.2, color: .cream)
        c.fillFluffyEllipse(cx: 28.5, cy: 49.4 + byD, rx: 11.2 + stretchX * 0.4, ry: 3.6, color: .creamMid)
        c.fillEllipse(cx: 28.0, cy: 50.8 + byD, rx: 9.0, ry: 2.0, color: .creamShade)

        // Round chubby head
        let hx = 42.5 + stretchX * 0.8
        let hy = 35.5 + byD
        c.fillEllipse(cx: hx, cy: hy, rx: 11.8, ry: 10.6, color: .furDark)
        c.fillFluffyEllipse(cx: hx - 0.3, cy: hy - 0.7, rx: 11.0, ry: 9.6, color: .furMid)
        c.fillFluffyEllipse(cx: hx - 1.2, cy: hy - 4.4, rx: 7.6, ry: 4.0, color: .furLight)
        c.fillEllipse(cx: hx - 1.6, cy: hy - 6.4, rx: 4.6, ry: 1.8, color: .furRim)

        // Little cute forehead fur tuft
        c.fillEllipse(cx: hx + 2.0, cy: hy - 9.4, rx: 2.2, ry: 1.8, color: .furLight)

        // Puffy cream cheek pouch & snout
        c.fillFluffyEllipse(cx: hx + 3.0, cy: hy + 4.2, rx: 8.8 + cheekPuff, ry: 6.4 + cheekPuff * 0.5, color: .cream)
        c.fillFluffyEllipse(cx: hx + 2.2, cy: hy + 6.2, rx: 7.2 + cheekPuff * 0.6, ry: 3.8, color: .creamMid)
        c.fillEllipse(cx: hx + 1.8, cy: hy + 7.6, rx: 5.2, ry: 1.8, color: .creamShade)

        // Near ear (in front)
        drawEar(into: &c, cx: hx - 4.5, cy: 24.0 + byD + Double(earTiltR), scale: 1.0)
        // Small golden fur tuft overlapping ear base
        c.fillEllipse(cx: hx - 4.0, cy: 28.2 + byD, rx: 3.0, ry: 1.6, color: .furMid)

        // Near paws
        drawDetailedPaw(into: &c, x: pawBL.0, y: pawBL.1 + by)
        drawDetailedPaw(into: &c, x: pawFL.0, y: pawFL.1 + by)

        // Crisp 1px ink outline around the entire silhouette
        c.applyOutline(.outline)

        // Subtle interior fur contour separating cheek & hip
        c.plot(Int(hx - 6.5), Int(hy + 5.5), .outlineSoft)
        c.plot(Int(hx - 5.5), Int(hy + 6.5), .outlineSoft)
        c.plot(Int(hx - 4.2), Int(hy + 7.2), .outlineSoft)

        // Expressive glossy eye
        let ex = Int(hx + 3.2)
        let ey = Int(hy - 0.8)
        drawGlossyEye(into: &c, x: ex, y: ey, style: eyeStyle)

        // Rosy blush on chubby cheek
        drawRosyBlush(into: &c, cx: ex - 2, cy: ey + 5, strong: eyeStyle == .happy)

        // Cute pink button nose with specular highlight
        let nx = Int(hx + 10.2)
        let ny = Int(hy + 1.2)
        c.fillEllipse(cx: Double(nx), cy: Double(ny), rx: 1.8, ry: 1.4, color: .nose)
        c.plot(nx - 1, ny - 1, .pawLight)
        // Tiny smile curve under nose
        c.plot(nx - 1, ny + 2, .outline)
        c.plot(nx - 2, ny + 3, .outline)
        c.plot(nx - 3, ny + 3, .outlineSoft)

        // Delicate whiskers
        drawWhiskers(into: &c, x: nx + 1, y: ny + 1, dir: 1)
    }

    // MARK: - Upright Front-Facing 64x64 Hamster (sit, eat, groom, happy, fall)

    private static func drawUprightHamster(
        into c: inout PixelCanvas,
        offsetY: Int = 0,
        cheekPuff: Double = 0,
        eyeStyle: EyeStyle = .normal,
        earTwitchL: Int = 0,
        earTwitchR: Int = 0,
        leftPaw: (Int, Int) = (24, 42),
        rightPaw: (Int, Int) = (39, 42),
        feetJumpOffset: Int = 0,
        openMouth: Bool = false
    ) {
        let oy = offsetY
        let oyD = Double(oy)

        // Round detailed ears
        drawEar(into: &c, cx: 20.5, cy: 19.5 + oyD + Double(earTwitchL), scale: 1.0)
        drawEar(into: &c, cx: 43.5, cy: 19.5 + oyD + Double(earTwitchR), scale: 1.0)

        // Chubby pear-shaped torso
        c.fillEllipse(cx: 32.0, cy: 44.5 + oyD, rx: 16.0, ry: 14.2, color: .furDeep)
        c.fillEllipse(cx: 32.0, cy: 43.8 + oyD, rx: 15.2, ry: 13.4, color: .furDark)
        c.fillFluffyEllipse(cx: 32.0, cy: 42.5 + oyD, rx: 14.0, ry: 12.2, color: .furMid)
        c.fillFluffyEllipse(cx: 24.5, cy: 38.5 + oyD, rx: 4.5, ry: 5.5, color: .furLight)
        c.fillFluffyEllipse(cx: 39.5, cy: 38.5 + oyD, rx: 4.5, ry: 5.5, color: .furLight)

        // Soft cream tummy with subtle shading
        c.fillFluffyEllipse(cx: 32.0, cy: 45.8 + oyD, rx: 11.2, ry: 10.6, color: .cream)
        c.fillFluffyEllipse(cx: 32.0, cy: 49.5 + oyD, rx: 9.8, ry: 5.6, color: .creamMid)
        c.fillEllipse(cx: 32.0, cy: 52.2 + oyD, rx: 7.5, ry: 2.6, color: .creamShade)

        // Round chubby head
        c.fillEllipse(cx: 32.0, cy: 29.0 + oyD, rx: 13.8, ry: 11.0, color: .furDark)
        c.fillFluffyEllipse(cx: 32.0, cy: 28.2 + oyD, rx: 13.0, ry: 10.2, color: .furMid)
        c.fillFluffyEllipse(cx: 32.0, cy: 23.0 + oyD, rx: 9.4, ry: 4.2, color: .furLight)
        c.fillEllipse(cx: 32.0, cy: 20.4 + oyD, rx: 5.6, ry: 1.8, color: .furRim)
        // Forehead fluff tuft
        c.fillEllipse(cx: 32.0, cy: 18.2 + oyD, rx: 2.8, ry: 1.8, color: .furLight)

        // Big puffy left & right cheek pouches!
        c.fillFluffyEllipse(cx: 22.8 - cheekPuff * 0.8, cy: 33.4 + oyD, rx: 7.6 + cheekPuff, ry: 5.8 + cheekPuff * 0.5, color: .cream)
        c.fillFluffyEllipse(cx: 41.2 + cheekPuff * 0.8, cy: 33.4 + oyD, rx: 7.6 + cheekPuff, ry: 5.8 + cheekPuff * 0.5, color: .cream)
        c.fillEllipse(cx: 22.8 - cheekPuff * 0.6, cy: 36.2 + oyD, rx: 6.2 + cheekPuff * 0.6, ry: 2.8, color: .creamMid)
        c.fillEllipse(cx: 41.2 + cheekPuff * 0.6, cy: 36.2 + oyD, rx: 6.2 + cheekPuff * 0.6, ry: 2.8, color: .creamMid)
        // Cream muzzle bridge
        c.fillEllipse(cx: 32.0, cy: 33.6 + oyD, rx: 6.8, ry: 4.6, color: .cream)

        // Hind feet
        drawDetailedPaw(into: &c, x: 22, y: 56 + oy + feetJumpOffset, facingRight: false)
        drawDetailedPaw(into: &c, x: 42, y: 56 + oy + feetJumpOffset, facingRight: true)

        // Crisp 1px ink outline around silhouette
        c.applyOutline(.outline)

        // Front paws (drawn over tummy with clean dark outline so they stand out!)
        drawForegroundPaw(into: &c, cx: leftPaw.0, cy: leftPaw.1 + oy)
        drawForegroundPaw(into: &c, cx: rightPaw.0, cy: rightPaw.1 + oy)

        // Expressive glossy eyes
        drawGlossyEye(into: &c, x: 25, y: 28 + oy, style: eyeStyle)
        drawGlossyEye(into: &c, x: 39, y: 28 + oy, style: eyeStyle)

        // Rosy blush on both puffy cheeks
        let strongBlush = (eyeStyle == .happy || cheekPuff > 1.2)
        drawRosyBlush(into: &c, cx: 19 - Int(cheekPuff * 0.5), cy: 33 + oy, strong: strongBlush)
        drawRosyBlush(into: &c, cx: 45 + Int(cheekPuff * 0.5), cy: 33 + oy, strong: strongBlush)

        // Pink heart-shaped nose
        c.fillEllipse(cx: 32.0, cy: 31.2 + oyD, rx: 1.8, ry: 1.3, color: .nose)
        c.plot(31, 30 + oy, .pawLight)

        // Mouth (`w` smile or open nibbling mouth with cute little buck teeth!)
        if openMouth {
            c.fillEllipse(cx: 32.0, cy: 34.8 + oyD, rx: 2.3, ry: 2.0, color: .outline)
            c.fillEllipse(cx: 32.0, cy: 35.2 + oyD, rx: 1.6, ry: 1.3, color: .mouthPink)
            // Two adorable white hamster buck teeth
            c.plot(31, 34 + oy, .white)
            c.plot(33, 34 + oy, .white)
        } else {
            c.plot(29, 34 + oy, .outline)
            c.plot(30, 35 + oy, .outline)
            c.plot(31, 34 + oy, .outline)
            c.plot(32, 33 + oy, .outline)
            c.plot(33, 34 + oy, .outline)
            c.plot(34, 35 + oy, .outline)
            c.plot(35, 34 + oy, .outline)
        }

        // Whiskers on both sides
        drawWhiskers(into: &c, x: 16 - Int(cheekPuff * 0.5), y: 32 + oy, dir: -1)
        drawWhiskers(into: &c, x: 48 + Int(cheekPuff * 0.5), y: 32 + oy, dir: 1)
    }

    private static func drawForegroundPaw(into c: inout PixelCanvas, cx: Int, cy: Int) {
        c.fillEllipse(cx: Double(cx), cy: Double(cy), rx: 3.4, ry: 2.8, color: .outline)
        c.fillEllipse(cx: Double(cx), cy: Double(cy), rx: 2.5, ry: 1.9, color: .paw)
        c.plot(cx - 1, cy - 1, .pawLight)
        c.plot(cx, cy + 1, .pawDark)
    }

    // MARK: - 1. IDLE (8 frames: gentle breathing, blink, ear twitches, cheek puff, tail wiggle)

    private static func renderIdle(frame f: Int) -> PixelCanvas {
        var c = PixelCanvas()
        let bob   = [0, 0, -1, -2, -1, 0, 0, 0][f]
        let earL  = [0, 0, -2, -1, 0, 0, 0, 0][f]
        let earR  = [0, 0, 0, 0, 0, -2, -1, 0][f]
        let blink: EyeStyle = (f == 4 || f == 5) ? .blink : .normal
        let puff: Double = [0.0, 0.4, 0.9, 0.7, 0.2, 0.0, 0.4, 0.0][f]
        let tail  = [0, 0, -1, -1, 0, 1, 1, 0][f]

        drawQuadrupedHamster(
            into: &c,
            bodyOffsetY: bob,
            earTiltL: earL,
            earTiltR: earR,
            eyeStyle: blink,
            cheekPuff: puff,
            tailWag: tail
        )
        c.drawGroundShadow(cx: 31.0, y: 58, rx: 19.5)
        return c
    }

    // MARK: - 2. WALK (8 frames: smooth waddling 4-paw hamster scamper)

    private static func renderWalk(frame f: Int) -> PixelCanvas {
        var c = PixelCanvas()
        let bob = [0, -1, -2, -1, 0, -1, -2, -1][f]
        let flX = [44, 46, 44, 41, 39, 39, 41, 43][f]
        let flY = [54, 52, 52, 54, 54, 54, 54, 54][f]
        let frX = [35, 33, 35, 37, 39, 41, 39, 37][f]
        let frY = [54, 54, 54, 54, 52, 52, 54, 54][f]
        let blX = [21, 19, 20, 22, 24, 24, 22, 21][f]
        let blY = [54, 54, 54, 52, 52, 54, 54, 54][f]
        let brX = [16, 18, 20, 19, 17, 15, 15, 16][f]
        let brY = [52, 52, 54, 54, 54, 54, 54, 52][f]
        let earTilt = [0, -1, -2, 0, 1, -1, -2, 0][f]

        drawQuadrupedHamster(
            into: &c,
            bodyOffsetY: bob,
            stretchX: 0.8,
            earTiltL: earTilt,
            earTiltR: -earTilt / 2,
            tailWag: bob,
            pawFL: (flX, flY),
            pawFR: (frX, frY),
            pawBL: (blX, blY),
            pawBR: (brX, brY)
        )
        c.drawGroundShadow(cx: 31.0, y: 58, rx: 20.5)
        return c
    }

    // MARK: - 3. RUN (8 frames: stretched zoomie sprint + layered dust clouds)

    private static func renderRun(frame f: Int) -> PixelCanvas {
        var c = PixelCanvas()
        let bob = [-1, -3, -2, 0, -1, -3, -2, 0][f]
        let stretch = [2.0, 3.0, 2.4, 1.2, 2.0, 3.0, 2.4, 1.2][f]
        let flX = [46, 50, 48, 42, 38, 36, 40, 44][f]
        let flY = [52, 50, 52, 54, 54, 52, 52, 54][f]
        let frX = [36, 34, 38, 42, 46, 48, 44, 40][f]
        let frY = [54, 52, 52, 54, 52, 50, 52, 54][f]
        let blX = [18, 14, 16, 22, 26, 24, 20, 18][f]
        let blY = [52, 50, 52, 54, 54, 52, 52, 54][f]
        let brX = [24, 20, 16, 14, 16, 20, 24, 22][f]
        let brY = [54, 52, 50, 52, 54, 54, 52, 52][f]

        drawQuadrupedHamster(
            into: &c,
            bodyOffsetY: bob,
            stretchX: stretch,
            earTiltL: 2,
            earTiltR: 2,
            eyeStyle: .normal,
            cheekPuff: 1.0,
            tailWag: -2,
            pawFL: (flX, flY),
            pawFR: (frX, frY),
            pawBL: (blX, blY),
            pawBR: (brX, brY)
        )

        // Fluffy trailing dust clouds behind hind paws
        let d1x = Double(8 - (f % 4) * 2)
        let d1y = Double(53 - (f % 3))
        c.drawDustPuff(cx: d1x, cy: d1y, r: 3.4 - Double(f % 3) * 0.5)
        c.drawDustPuff(cx: d1x + 5.5, cy: d1y + 2.0, r: 2.2)
        c.drawGroundShadow(cx: 31.0, y: 58, rx: 21.5)
        return c
    }

    // MARK: - 4. SIT (8 frames: chubby upright sit with blinking, ear twitch & belly breath)

    private static func renderSit(frame f: Int) -> PixelCanvas {
        var c = PixelCanvas()
        let bob = [0, 0, -1, -2, -1, 0, 0, 0][f]
        let eye: EyeStyle = (f == 4 || f == 5) ? .blink : .normal
        let earL = (f == 2) ? -2 : 0
        let earR = (f == 6) ? -2 : 0
        let pawY = [42, 42, 41, 40, 41, 42, 42, 42][f]

        drawUprightHamster(
            into: &c,
            offsetY: bob,
            cheekPuff: 0.7,
            eyeStyle: eye,
            earTwitchL: earL,
            earTwitchR: earR,
            leftPaw: (24, pawY),
            rightPaw: (40, pawY)
        )
        c.drawGroundShadow(cx: 32.0, y: 59, rx: 17.5)
        return c
    }

    // MARK: - 5. SLEEP (8 frames: curled golden cinnamon-roll furball + rhythmic breathing + zZ)

    private static func renderSleep(frame f: Int) -> PixelCanvas {
        var c = PixelCanvas()
        let breath = [0.0, 0.4, 1.0, 1.5, 1.5, 1.0, 0.4, 0.0][f]

        // Curled golden furball body
        c.fillEllipse(cx: 31.0, cy: 46.0 - breath * 0.6, rx: 19.0 + breath * 0.6, ry: 12.2 + breath * 0.8, color: .furDeep)
        c.fillEllipse(cx: 31.0, cy: 45.2 - breath * 0.6, rx: 18.2 + breath * 0.5, ry: 11.4 + breath * 0.7, color: .furDark)
        c.fillFluffyEllipse(cx: 30.5, cy: 43.2 - breath * 0.6, rx: 16.5 + breath * 0.4, ry: 9.2 + breath * 0.5, color: .furMid)
        c.fillFluffyEllipse(cx: 28.0, cy: 38.6 - breath * 0.7, rx: 11.5, ry: 4.0, color: .furLight)
        c.fillEllipse(cx: 27.5, cy: 36.2 - breath * 0.7, rx: 7.0, ry: 1.8, color: .furRim)

        // Cream belly curl & tucked face
        c.fillFluffyEllipse(cx: 36.5, cy: 48.5 - breath * 0.2, rx: 11.8, ry: 7.4, color: .cream)
        c.fillFluffyEllipse(cx: 36.5, cy: 50.8, rx: 9.8, ry: 4.2, color: .creamMid)
        c.fillEllipse(cx: 36.0, cy: 52.6, rx: 7.5, ry: 2.0, color: .creamShade)

        // Folded cozy ears
        drawEar(into: &c, cx: 28.5, cy: 35.5 - breath * 0.5, scale: 0.92)
        drawEar(into: &c, cx: 42.5, cy: 37.0 - breath * 0.4, scale: 0.92)

        // Tucked little pink paws & cotton tail
        drawDetailedPaw(into: &c, x: 38, y: 54, facingRight: true)
        c.fillEllipse(cx: 14.5, cy: 49.5, rx: 3.8, ry: 3.4, color: .cream)
        c.fillEllipse(cx: 13.8, cy: 48.8, rx: 2.0, ry: 1.8, color: .white)

        c.applyOutline(.outline)

        // Sleepy closed eyes, rosy blush & little pink nose
        drawGlossyEye(into: &c, x: 35, y: 45, style: .sleepy)
        drawGlossyEye(into: &c, x: 44, y: 45, style: .sleepy)
        drawRosyBlush(into: &c, cx: 31, cy: 48, strong: false)
        drawRosyBlush(into: &c, cx: 47, cy: 48, strong: false)
        c.fillEllipse(cx: 39.5, cy: 46.8, rx: 1.5, ry: 1.1, color: .nose)

        // Floating animated outlined pixel zZ bubbles
        let drift = f * 2
        c.drawZ(x: 45 + (f / 2), y: max(8, 28 - drift), large: false)
        if f >= 2 {
            c.drawZ(x: 52, y: max(4, 24 - (f - 2) * 2), large: true)
        }

        c.drawGroundShadow(cx: 31.5, y: 58, rx: 20.5)
        return c
    }

    // MARK: - 6. HAPPY / PET INTERACTION (8 frames: joyful bounce + shaded hearts + sparkles)

    private static func renderHappy(frame f: Int) -> PixelCanvas {
        var c = PixelCanvas()
        let jump = [0, -3, -7, -9, -6, -2, 0, -2][f]
        let pawY = [38, 34, 31, 31, 34, 38, 40, 36][f]
        let pawSpread = [0, 2, 4, 5, 3, 1, 0, 2][f]

        drawUprightHamster(
            into: &c,
            offsetY: jump,
            cheekPuff: 1.5,
            eyeStyle: .happy,
            earTwitchL: (f % 2 == 0) ? -2 : 0,
            earTwitchR: (f % 2 == 1) ? -2 : 0,
            leftPaw: (21 - pawSpread, pawY),
            rightPaw: (43 + pawSpread, pawY),
            feetJumpOffset: jump < -4 ? -2 : 0,
            openMouth: (f == 2 || f == 3 || f == 4)
        )

        // Rising bouncing shaded pixel hearts
        let h1Y = max(6, 17 - f * 2)
        c.drawHeart(cx: 11 + (f % 3), cy: h1Y, small: false)
        if f >= 2 {
            let h2Y = max(6, 18 - (f - 2) * 2)
            c.drawHeart(cx: 53 - (f % 3), cy: h2Y, small: true)
        }
        if f == 3 || f == 4 {
            c.drawSparkle(cx: 32, cy: 6, radius: 3)
        }

        c.drawGroundShadow(cx: 32.0, y: 59, rx: max(10.0, 17.5 + Double(jump) * 0.8))
        return c
    }

    // MARK: - 7. EAT / FEED SUNFLOWER SEED INTERACTION (8 frames: rapid nibbling + puffing cheeks + shell crumbs)

    private static func renderEat(frame f: Int) -> PixelCanvas {
        var c = PixelCanvas()
        let nibble = (f % 2 == 0) ? 0 : 2
        // Cheeks puff out comically big as Hammy stuffs seeds!
        let cheekPuff = [0.5, 0.9, 1.5, 2.0, 2.5, 2.9, 2.3, 1.4][f]
        let eye: EyeStyle = (f == 6 || f == 7) ? .happy : .normal

        drawUprightHamster(
            into: &c,
            offsetY: 0,
            cheekPuff: cheekPuff,
            eyeStyle: eye,
            earTwitchL: nibble > 0 ? -1 : 0,
            earTwitchR: nibble == 0 ? -1 : 0,
            leftPaw: (27, 39 + nibble),
            rightPaw: (37, 39 + nibble),
            openMouth: (f % 2 == 1 && f < 7)
        )

        // Striped sunflower seed held between both paws, shrinking as it's eaten!
        if f < 7 {
            c.drawSunflowerSeed(cx: 32, cy: 40 + nibble, biteStage: f)
        }

        // Flying shell crumbs
        if f >= 2 && f <= 6 {
            let spread = (f - 2) * 3
            c.fillRect(x: 24 - spread, y: 40 + (f % 3) * 2, w: 2, h: 2, color: .seedStripe)
            c.fillRect(x: 39 + spread, y: 41 - (f % 2) * 2, w: 2, h: 2, color: .seedDark)
            c.plot(22 - spread, 44 + (f % 2), .seedDark)
        }
        if f == 7 {
            c.drawSparkle(cx: 13, cy: 20, radius: 3)
            c.drawSparkle(cx: 51, cy: 20, radius: 3)
        }

        c.drawGroundShadow(cx: 32.0, y: 59, rx: 17.5)
        return c
    }

    // MARK: - 8. ROLL / PLAY TUMBLE INTERACTION (8 frames: full 360° 64x64 hamster-ball roll)

    private static func renderRoll(frame f: Int) -> PixelCanvas {
        var c = PixelCanvas()
        let angle = Double(f) * (.pi / 4.0) // 8 steps × 45° = 360°
        let cx = 32.0
        let cy = 40.0 + (f % 2 == 0 ? 0.0 : -2.0)
        let r = 15.2

        // Main tucked golden furball with spherical shading
        c.fillEllipse(cx: cx, cy: cy, rx: r, ry: r, color: .furDeep)
        c.fillEllipse(cx: cx, cy: cy - 0.8, rx: r - 0.8, ry: r - 0.8, color: .furDark)
        c.fillFluffyEllipse(cx: cx, cy: cy - 1.5, rx: r - 2.0, ry: r - 2.2, color: .furMid)

        // Rotating cream belly stripe
        let bellyX = cx + cos(angle + .pi / 2) * 6.0
        let bellyY = cy + sin(angle + .pi / 2) * 6.0
        c.fillFluffyEllipse(cx: bellyX, cy: bellyY, rx: 9.2, ry: 6.8, color: .cream)
        c.fillEllipse(cx: bellyX, cy: bellyY + 1.0, rx: 7.0, ry: 4.0, color: .creamMid)

        // Rotating sunlit back highlight
        let hiX = cx + cos(angle - .pi / 2) * 6.5
        let hiY = cy + sin(angle - .pi / 2) * 6.5
        c.fillFluffyEllipse(cx: hiX, cy: hiY, rx: 7.2, ry: 4.0, color: .furLight)
        c.fillEllipse(cx: hiX, cy: hiY - 0.8, rx: 4.0, ry: 2.0, color: .furRim)

        // Rotating round ears peeking around the rolling ball
        let ear1X = cx + cos(angle - 0.5) * 13.0
        let ear1Y = cy + sin(angle - 0.5) * 13.0
        let ear2X = cx + cos(angle + 0.5) * 13.0
        let ear2Y = cy + sin(angle + 0.5) * 13.0
        drawEar(into: &c, cx: ear1X, cy: ear1Y, scale: 0.72)
        drawEar(into: &c, cx: ear2X, cy: ear2Y, scale: 0.72)

        // Rotating tiny pink paw tucked on opposite side
        let pawX = Int(round(cx + cos(angle + .pi) * 12.2))
        let pawY = Int(round(cy + sin(angle + .pi) * 12.2))
        drawDetailedPaw(into: &c, x: pawX, y: pawY)

        c.applyOutline(.outline)

        // Happy curved eye & rosy cheek spinning with the hamster!
        let eyeX = Int(round(cx + cos(angle) * 6.2))
        let eyeY = Int(round(cy + sin(angle) * 6.2))
        drawGlossyEye(into: &c, x: eyeX, y: eyeY, style: .happy)
        drawRosyBlush(into: &c, cx: eyeX, cy: eyeY + 4, strong: false)

        // Speed sparkles & trailing dust
        c.drawSparkle(cx: 9 + (f % 3) * 2, cy: 26 + (f % 4) * 2, radius: f % 2 == 0 ? 3 : 2)
        c.drawDustPuff(cx: 10.0, cy: 52.0 - Double(f % 3), r: 3.0)
        c.drawGroundShadow(cx: 32.0, y: 58, rx: 15.5)
        return c
    }

    // MARK: - 9. GROOM / BRUSH INTERACTION (8 frames: face-wash + ear-wipe + sparkle fluff shake)

    private static func renderGroom(frame f: Int) -> PixelCanvas {
        var c = PixelCanvas()
        // Paws sweep over ears -> down cheeks -> repeat -> happy sparkle fluff-shake!
        let leftPawPos: (Int, Int) = [
            (22, 26), (20, 30), (24, 35), (22, 30),
            (22, 26), (24, 33), (20, 39), (24, 41)
        ][f]
        let rightPawPos: (Int, Int) = [
            (42, 26), (44, 30), (40, 35), (42, 30),
            (42, 26), (40, 33), (44, 39), (40, 41)
        ][f]
        let shakeOffset = (f == 6) ? -2 : 0
        let eye: EyeStyle = (f < 6) ? .blink : .happy

        drawUprightHamster(
            into: &c,
            offsetY: shakeOffset,
            cheekPuff: 0.9,
            eyeStyle: eye,
            earTwitchL: (f == 0 || f == 4) ? 2 : 0,
            earTwitchR: (f == 0 || f == 4) ? 2 : 0,
            leftPaw: leftPawPos,
            rightPaw: rightPawPos
        )

        if f >= 5 {
            c.drawSparkle(cx: 11, cy: 19 + (f % 2) * 2, radius: f == 7 ? 4 : 2)
            c.drawSparkle(cx: 53, cy: 23 - (f % 2) * 2, radius: f == 6 ? 4 : 2)
            if f == 7 {
                c.drawSparkle(cx: 32, cy: 9, radius: 4)
            }
        }
        c.drawGroundShadow(cx: 32.0, y: 59, rx: 17.5)
        return c
    }

    // MARK: - 10. DRAG / PICKED UP INTERACTION (8 frames: stretched dangling body + kicking paws + wide eyes)

    private static func renderDrag(frame f: Int) -> PixelCanvas {
        var c = PixelCanvas()
        let swing = [0, 2, 1, -1, -2, -1, 1, 2][f]
        let sD = Double(swing)
        let kickL = [0, -2, -4, -2, 0, 2, 0, -2][f]
        let kickR = [0, 2, 0, -2, 0, -2, -4, -2][f]

        drawEar(into: &c, cx: 21.0 + sD, cy: 13.5, scale: 0.96)
        drawEar(into: &c, cx: 43.0 + sD, cy: 13.5, scale: 0.96)

        // Stretched dangling torso
        c.fillEllipse(cx: 32.0 + sD, cy: 38.5, rx: 13.0, ry: 16.5, color: .furDeep)
        c.fillFluffyEllipse(cx: 32.0 + sD, cy: 37.5, rx: 12.2, ry: 15.4, color: .furMid)
        c.fillFluffyEllipse(cx: 32.0 + sD, cy: 40.5, rx: 9.0, ry: 12.6, color: .cream)
        c.fillEllipse(cx: 32.0 + sD, cy: 46.0, rx: 7.2, ry: 5.0, color: .creamMid)

        // Round head
        c.fillEllipse(cx: 32.0 + sD, cy: 22.5, rx: 12.6, ry: 10.0, color: .furDark)
        c.fillFluffyEllipse(cx: 32.0 + sD, cy: 21.8, rx: 11.8, ry: 9.2, color: .furMid)
        c.fillFluffyEllipse(cx: 32.0 + sD, cy: 17.4, rx: 8.2, ry: 3.6, color: .furLight)
        c.fillFluffyEllipse(cx: 32.0 + sD, cy: 26.8, rx: 11.4, ry: 5.4, color: .cream)

        // Kicking hind paws
        drawDetailedPaw(into: &c, x: 22 + swing, y: 54 + kickL, facingRight: false)
        drawDetailedPaw(into: &c, x: 42 + swing, y: 54 + kickR, facingRight: true)

        c.applyOutline(.outline)

        // Wiggling front paws
        drawForegroundPaw(into: &c, cx: 20 + swing, cy: 35 + kickR)
        drawForegroundPaw(into: &c, cx: 44 + swing, cy: 35 + kickL)

        // Big surprised wide eyes & tiny "o" mouth
        drawGlossyEye(into: &c, x: 25 + swing, y: 22, style: .wide)
        drawGlossyEye(into: &c, x: 39 + swing, y: 22, style: .wide)
        drawRosyBlush(into: &c, cx: 19 + swing, cy: 26, strong: false)
        drawRosyBlush(into: &c, cx: 45 + swing, cy: 26, strong: false)
        c.fillEllipse(cx: 32.0 + sD, cy: 25.0, rx: 1.6, ry: 1.2, color: .nose)
        c.fillEllipse(cx: 32.0 + sD, cy: 28.2, rx: 1.6, ry: 1.8, color: .outline)
        c.plot(32 + swing, 28, .mouthPink)
        return c
    }

    // MARK: - 11. FALL / PARACHUTE DROP (8 frames: super-puffed cheeks + flapping paws + wind lines)

    private static func renderFall(frame f: Int) -> PixelCanvas {
        var c = PixelCanvas()
        let flap = (f % 2 == 0) ? -4 : 2
        let earFlap = (f % 2 == 0) ? -4 : -2

        drawUprightHamster(
            into: &c,
            offsetY: -4,
            cheekPuff: 2.6,
            eyeStyle: .wide,
            earTwitchL: earFlap,
            earTwitchR: earFlap,
            leftPaw: (16, 34 + flap),
            rightPaw: (48, 34 - flap),
            feetJumpOffset: flap > 0 ? -2 : -5,
            openMouth: true
        )

        // Wind rush lines
        for i in 0..<3 {
            let wy = 10 + ((f * 5 + i * 16) % 44)
            c.fillRect(x: 7, y: wy, w: 1, h: 6, color: .dustLight)
            c.fillRect(x: 56, y: (wy + 12) % 52, w: 1, h: 6, color: .dustLight)
        }
        return c
    }
}
