import AppKit
import CoreImage
import Foundation

/// Pre-computes a GPU-blurred ambient backdrop and dominant accent color ONCE per track
/// using a single zero-copy `CGImage` -> `CIImage` pass (no expensive `tiffRepresentation` encoding).
enum ArtworkProcessor {
    private static let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private static let defaultAccent = NSColor(calibratedRed: 0.72, green: 0.78, blue: 0.96, alpha: 1)

    struct ProcessedArtwork {
        let blurredBackdrop: NSImage
        let accentColor: NSColor
    }

    static func process(_ image: NSImage) -> ProcessedArtwork {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return ProcessedArtwork(blurredBackdrop: image, accentColor: defaultAccent)
        }
        let ciInput = CIImage(cgImage: cg)

        // Downscale once to <= 256px for both accent sampling & pre-blur (huge RAM & GPU speedup)
        let extent = ciInput.extent
        let maxSide = max(extent.width, extent.height)
        let scale = maxSide > 256 ? (256.0 / maxSide) : 1.0
        let scaled = scale < 1.0
            ? ciInput.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            : ciInput

        let accent = extractAccentColor(from: scaled)
        let blurred = renderPreBlurredBackdrop(from: scaled) ?? image
        return ProcessedArtwork(blurredBackdrop: blurred, accentColor: accent)
    }

    private static func renderPreBlurredBackdrop(from scaled: CIImage) -> NSImage? {
        guard let colorFilter = CIFilter(name: "CIColorControls") else { return nil }
        colorFilter.setValue(scaled, forKey: kCIInputImageKey)
        colorFilter.setValue(1.32, forKey: kCIInputSaturationKey)
        colorFilter.setValue(-0.04, forKey: kCIInputBrightnessKey)
        colorFilter.setValue(1.16, forKey: kCIInputContrastKey)

        guard let colorOut = colorFilter.outputImage else { return nil }

        let clamped = colorOut.clampedToExtent()
        guard let blurFilter = CIFilter(name: "CIGaussianBlur") else { return nil }
        blurFilter.setValue(clamped, forKey: kCIInputImageKey)
        blurFilter.setValue(11.0, forKey: kCIInputRadiusKey)

        guard let blurred = blurFilter.outputImage?.cropped(to: scaled.extent),
              let cgImage = ciContext.createCGImage(blurred, from: scaled.extent) else {
            return nil
        }

        return NSImage(cgImage: cgImage, size: NSSize(width: scaled.extent.width, height: scaled.extent.height))
    }

    private static func extractAccentColor(from scaled: CIImage) -> NSColor {
        guard let avgFilter = CIFilter(name: "CIAreaAverage") else {
            return defaultAccent
        }
        avgFilter.setValue(scaled, forKey: kCIInputImageKey)
        avgFilter.setValue(CIVector(cgRect: scaled.extent), forKey: kCIInputExtentKey)

        guard let out = avgFilter.outputImage else {
            return defaultAccent
        }

        var bitmap = [UInt8](repeating: 0, count: 4)
        ciContext.render(
            out,
            toBitmap: &bitmap,
            rowBytes: 4,
            bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
            format: .RGBA8,
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )

        let raw = NSColor(
            calibratedRed: CGFloat(bitmap[0]) / 255.0,
            green: CGFloat(bitmap[1]) / 255.0,
            blue: CGFloat(bitmap[2]) / 255.0,
            alpha: 1.0
        )

        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        raw.usingColorSpace(.deviceRGB)?.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return NSColor(
            calibratedHue: h,
            saturation: max(s, 0.45),
            brightness: max(b, 0.82),
            alpha: 1.0
        )
    }
}
