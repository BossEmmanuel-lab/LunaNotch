import AppKit
import CoreText
import Foundation
import OpenDirectory
import SwiftUI

/// Clones the user's native macOS Lock Screen clock (date header + big numeric font,
/// weight, numbering system, and 12h/24h format read directly from macOS clock settings
/// and loaded from `/System/Library/Fonts/ADTNumeric.ttc` with zero private frameworks).
struct SerifClockView: View {
    let compact: Bool

    @StateObject private var configStore = NativeLockClockConfigStore()

    var body: some View {
        let config = configStore.config
        let timeSize: CGFloat = compact ? 96 : 126
        // Matches LUI2DateViewController.fontSize() (25.2pt) / LUI2BigTimeViewController._fontSize() (126pt) = 0.20
        let dateSize: CGFloat = timeSize * 0.20
        let gap: CGFloat = compact ? 9 : 12

        let timeFont = NativeLockClockFontLoader.loadTimeFont(
            identifier: config.fontIdentifier,
            weight: config.fontWeight,
            size: timeSize
        )
        let dateFont = NSFont.systemFont(ofSize: dateSize, weight: .medium)

        let timeMetrics = FontCapMetrics(font: timeFont)
        let dateMetrics = FontCapMetrics(font: dateFont)

        TimelineView(.everyMinute) { context in
            let dateStr = config.formatDate(context.date)
            let timeStr = config.formatTime(context.date)

            VStack(spacing: gap) {
                Text(dateStr)
                    .font(Font(dateFont))
                    .foregroundStyle(Color.white.opacity(0.90))
                    .fixedSize()
                    .offset(y: dateMetrics.verticalOffset)
                    .frame(height: dateMetrics.capHeight)

                Text(timeStr)
                    .font(Font(timeFont))
                    .foregroundStyle(Color.white.opacity(0.88))
                    .fixedSize()
                    .offset(y: timeMetrics.verticalOffset)
                    .frame(height: timeMetrics.capHeight)
            }
            .shadow(color: Color.black.opacity(0.28), radius: 10, x: 0, y: 2)
        }
        .onAppear {
            configStore.refresh()
        }
    }
}

// MARK: - Optical Cap-Height Trimming

private struct FontCapMetrics {
    let capHeight: CGFloat
    let verticalOffset: CGFloat

    init(font: NSFont) {
        let ct = font as CTFont
        let ascent = CTFontGetAscent(ct)
        let descent = CTFontGetDescent(ct)
        let cap = CTFontGetCapHeight(ct)
        self.capHeight = max(cap, font.pointSize * 0.65)
        self.verticalOffset = (descent - ascent + self.capHeight) * 0.5
    }
}

// MARK: - Native macOS Lock Screen Clock Settings

private struct NativeLockClockConfig: Equatable {
    let fontIdentifier: String
    let fontWeight: Double
    let shows24HourTime: Bool
    let numberingSystem: String

    private var locale: Locale {
        guard !numberingSystem.isEmpty else { return .current }
        var components = Locale.Components(locale: .current)
        components.numberingSystem = Locale.NumberingSystem(numberingSystem)
        return Locale(components: components)
    }

    func formatDate(_ date: Date) -> String {
        let df = DateFormatter()
        df.locale = locale
        df.timeZone = .autoupdatingCurrent
        // Exact format used by LUI2DateViewController on macOS Lock Screen (e.g. "Tue 15 Dec")
        df.dateFormat = "EEE d MMM"
        return df.string(from: date)
    }

    func formatTime(_ date: Date) -> String {
        let df = DateFormatter()
        df.locale = locale
        df.timeZone = .autoupdatingCurrent
        // Exact formats used by LUI2GlassTextView: "HH:mm" (24h) or "h:mm" (12h)
        df.dateFormat = shows24HourTime ? "HH:mm" : "h:mm"
        return df.string(from: date)
    }

    static func defaultWeight(for identifier: String) -> Double {
        identifier == "rail" ? 400.0 : 640.0
    }

    static func loadCurrent() -> NativeLockClockConfig {
        let plist = readWallpapersClockSettings()
        let loginwindow = UserDefaults(suiteName: "com.apple.loginwindow")

        let rawID = (plist?["FontIdentifier"] as? String)
            ?? loginwindow?.string(forKey: "ClockFontIdentifier")
            ?? "soft"
        let fontID = NativeLockClockFontLoader.supportedIdentifiers.contains(rawID) ? rawID : "soft"

        let fontWeight: Double
        if let num = plist?["FontWeight"] as? NSNumber {
            fontWeight = num.doubleValue
        } else if let num = loginwindow?.object(forKey: "ClockFontWeight") as? NSNumber {
            fontWeight = num.doubleValue
        } else {
            fontWeight = defaultWeight(for: fontID)
        }

        let shows24Hour: Bool
        if let flag = plist?["shows24HourTime"] as? NSNumber {
            shows24Hour = flag.boolValue
        } else {
            let tmpl = DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current) ?? ""
            shows24Hour = tmpl.contains("H") || tmpl.contains("k")
        }

        let numberingSystem = (plist?["NumberingSystem"] as? String) ?? "latn"

        return NativeLockClockConfig(
            fontIdentifier: fontID,
            fontWeight: fontWeight,
            shows24HourTime: shows24Hour,
            numberingSystem: numberingSystem
        )
    }

    private static let currentUserGUID: String? = {
        do {
            let session = ODSession.default()
            let node = try ODNode(session: session, type: ODNodeType(kODNodeTypeLocalNodes))
            let record = try node.record(
                withRecordType: kODRecordTypeUsers,
                name: NSUserName(),
                attributes: [kODAttributeTypeGUID]
            )
            let values = try record.values(forAttribute: kODAttributeTypeGUID)
            return values.first as? String
        } catch {
            return nil
        }
    }()

    private static func readWallpapersClockSettings() -> [String: Any]? {
        guard let guid = currentUserGUID else { return nil }
        let url = URL(fileURLWithPath: "/var/db/Wallpapers/\(guid)/ClockSettings.plist")
        return NSDictionary(contentsOf: url) as? [String: Any]
    }
}

private final class NativeLockClockConfigStore: ObservableObject {
    @Published var config: NativeLockClockConfig = .loadCurrent()

    func refresh() {
        let latest = NativeLockClockConfig.loadCurrent()
        if latest != config {
            config = latest
        }
    }
}

// MARK: - ADTNumeric.ttc System Clock Font Loader

private enum NativeLockClockFontLoader {
    static let supportedIdentifiers: Set<String> = ["rail", "soft", "rounded", "stencil", "slab"]

    private static let postScriptNames: [String: String] = [
        "rail": ".SFRailRoundedNumeric-Regular",
        "soft": ".SFAdaptiveSoftNumeric-Regular",
        "rounded": ".SFRoundedNumeric-Regular",
        "stencil": ".SFStencilNumeric-Regular",
        "slab": ".ADTSlabSoftNumeric-Regular"
    ]

    /// Loaded once per process directly from macOS's built-in numeric font collection
    /// so we never trigger CoreText private system-font warnings or link private frameworks.
    private static let descriptorsByName: [String: CTFontDescriptor] = {
        let url = URL(fileURLWithPath: "/System/Library/Fonts/ADTNumeric.ttc")
        guard let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor] else {
            return [:]
        }
        var map: [String: CTFontDescriptor] = [:]
        map.reserveCapacity(16)
        let wanted = Set(postScriptNames.values)
        for descriptor in descriptors {
            guard let name = CTFontDescriptorCopyAttribute(descriptor, kCTFontNameAttribute) as? String,
                  wanted.contains(name) else { continue }
            map[name] = descriptor
        }
        return map
    }()

    private static let wghtAxisID: Int = 2003265652 // 'wght'

    static func loadTimeFont(identifier: String, weight: Double, size: CGFloat) -> NSFont {
        let psName = postScriptNames[identifier] ?? ".SFAdaptiveSoftNumeric-Regular"
        guard let baseDescriptor = descriptorsByName[psName] else {
            return NSFont.monospacedDigitSystemFont(ofSize: size, weight: .semibold)
        }

        let probeFont = CTFontCreateWithFontDescriptor(baseDescriptor, size, nil)
        let finalDescriptor: CTFontDescriptor

        if let axes = CTFontCopyVariationAxes(probeFont) as? [[String: Any]],
           let wghtAxis = axes.first(where: { ($0[kCTFontVariationAxisIdentifierKey as String] as? Int) == wghtAxisID }),
           let minW = (wghtAxis[kCTFontVariationAxisMinimumValueKey as String] as? NSNumber)?.doubleValue,
           let maxW = (wghtAxis[kCTFontVariationAxisMaximumValueKey as String] as? NSNumber)?.doubleValue {
            let clamped = min(max(weight, minW), maxW)
            let variation: [NSNumber: NSNumber] = [NSNumber(value: wghtAxisID): NSNumber(value: clamped)]
            let attrs: [CFString: Any] = [kCTFontVariationAttribute: variation]
            finalDescriptor = CTFontDescriptorCreateCopyWithAttributes(baseDescriptor, attrs as CFDictionary)
        } else {
            finalDescriptor = baseDescriptor
        }

        return CTFontCreateWithFontDescriptor(finalDescriptor, size, nil) as NSFont
    }
}
