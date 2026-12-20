import CryptoKit
import Foundation

enum PowerProfile: String, CaseIterable, Identifiable {
    case automatic = "Automatic"
    case eco = "Eco (Max Battery)"
    case performance = "Performance"

    var id: String { rawValue }
}

enum WidgetScreenPlacement: String, CaseIterable, Identifiable {
    case allScreens = "All Displays"
    case mainOnly = "Main Display"

    var id: String { rawValue }
}

enum MascotBehaviorMode: String, CaseIterable, Identifiable {
    case roamDesktop = "Roam Desktop"
    case perchOnNotch = "Perch on Notch"
    case followCursor = "Follow Cursor"
    case stationary = "Stationary"

    var id: String { rawValue }
}

/// Centralized, UserDefaults-backed configuration for LunaNotch.
/// All heavy/privileged features default to safe, battery-friendly settings.
final class LunaNotchSettings: ObservableObject {
    static let shared = LunaNotchSettings()

    private let defaults = UserDefaults.standard

    // MARK: - Notch & Island
    @Published var enableDynamicIsland: Bool {
        didSet { defaults.set(enableDynamicIsland, forKey: Keys.enableDynamicIsland) }
    }
    @Published var showNotchOnAllDisplays: Bool {
        didSet { defaults.set(showNotchOnAllDisplays, forKey: Keys.showNotchOnAllDisplays) }
    }
    @Published var hideNotchInFullscreen: Bool {
        didSet { defaults.set(hideNotchInFullscreen, forKey: Keys.hideNotchInFullscreen) }
    }
    @Published var hideFromScreenRecording: Bool {
        didSet { defaults.set(hideFromScreenRecording, forKey: Keys.hideFromScreenRecording) }
    }
    @Published var enableGlobalHotkey: Bool {
        didSet { defaults.set(enableGlobalHotkey, forKey: Keys.enableGlobalHotkey) }
    }
    @Published var hasCompletedOnboarding: Bool {
        didSet { defaults.set(hasCompletedOnboarding, forKey: Keys.hasCompletedOnboarding) }
    }
    @Published var enableCalendarInNotch: Bool {
        didSet { defaults.set(enableCalendarInNotch, forKey: Keys.enableCalendarInNotch) }
    }
    @Published var enableShelf: Bool {
        didSet { defaults.set(enableShelf, forKey: Keys.enableShelf) }
    }
    @Published var enableQuickShare: Bool {
        didSet { defaults.set(enableQuickShare, forKey: Keys.enableQuickShare) }
    }
    @Published var enableClipboard: Bool {
        didSet { defaults.set(enableClipboard, forKey: Keys.enableClipboard) }
    }
    @Published var enableCameraMirror: Bool {
        didSet { defaults.set(enableCameraMirror, forKey: Keys.enableCameraMirror) }
    }
    @Published var enableHUDReplacement: Bool {
        didSet { defaults.set(enableHUDReplacement, forKey: Keys.enableHUDReplacement) }
    }
    @Published var enableLyrics: Bool {
        didSet { defaults.set(enableLyrics, forKey: Keys.enableLyrics) }
    }

    // MARK: - Desktop Widgets (Übersicht-compatible + Native)
    @Published var enableDesktopWidgets: Bool {
        didSet { defaults.set(enableDesktopWidgets, forKey: Keys.enableDesktopWidgets) }
    }
    @Published var enableWidgetInteraction: Bool {
        didSet { defaults.set(enableWidgetInteraction, forKey: Keys.enableWidgetInteraction) }
    }
    @Published var useLoginShellForWidgets: Bool {
        didSet { defaults.set(useLoginShellForWidgets, forKey: Keys.useLoginShellForWidgets) }
    }
    @Published var widgetDirectoryPath: String {
        didSet { defaults.set(widgetDirectoryPath, forKey: Keys.widgetDirectoryPath) }
    }
    @Published var disabledWidgetIDs: Set<String> {
        didSet { defaults.set(Array(disabledWidgetIDs), forKey: Keys.disabledWidgetIDs) }
    }
    /// Maps widgetID -> SHA-256 hex digest of the widget file that the user explicitly approved to run shell commands.
    /// If a widget file is modified on disk, its digest no longer matches and shell execution is automatically blocked until re-approved.
    @Published var approvedShellWidgetHashes: [String: String] {
        didSet { defaults.set(approvedShellWidgetHashes, forKey: Keys.approvedShellWidgetHashes) }
    }
    /// Maps widgetID -> WidgetScreenPlacement rawValue ("All Displays" or "Main Display").
    @Published var widgetScreenPlacements: [String: String] {
        didSet { defaults.set(widgetScreenPlacements, forKey: Keys.widgetScreenPlacements) }
    }

    // MARK: - Desktop Mascots (Screen Pets & Mochi Sprite Packs)
    @Published var enableMascots: Bool {
        didSet { defaults.set(enableMascots, forKey: Keys.enableMascots) }
    }
    @Published var enabledMascotIDs: Set<String> {
        didSet { defaults.set(Array(enabledMascotIDs), forKey: Keys.enabledMascotIDs) }
    }
    @Published var mascotBehaviorMode: MascotBehaviorMode {
        didSet { defaults.set(mascotBehaviorMode.rawValue, forKey: Keys.mascotBehaviorMode) }
    }
    @Published var mascotSize: Double {
        didSet { defaults.set(mascotSize, forKey: Keys.mascotSize) }
    }
    @Published var mascotSpeed: Double {
        didSet { defaults.set(mascotSpeed, forKey: Keys.mascotSpeed) }
    }
    @Published var mascotAlwaysOnTop: Bool {
        didSet { defaults.set(mascotAlwaysOnTop, forKey: Keys.mascotAlwaysOnTop) }
    }
    @Published var mascotClickThrough: Bool {
        didSet { defaults.set(mascotClickThrough, forKey: Keys.mascotClickThrough) }
    }
    @Published var hideMascotsInFullscreen: Bool {
        didSet { defaults.set(hideMascotsInFullscreen, forKey: Keys.hideMascotsInFullscreen) }
    }
    @Published var mascotPixelCrisp: Bool {
        didSet { defaults.set(mascotPixelCrisp, forKey: Keys.mascotPixelCrisp) }
    }
    @Published var mascotDirectoryPath: String {
        didSet { defaults.set(mascotDirectoryPath, forKey: Keys.mascotDirectoryPath) }
    }

    // MARK: - Power & Battery Optimization
    @Published var powerProfile: PowerProfile {
        didSet { defaults.set(powerProfile.rawValue, forKey: Keys.powerProfile) }
    }
    @Published var pauseWidgetsInFullscreen: Bool {
        didSet { defaults.set(pauseWidgetsInFullscreen, forKey: Keys.pauseWidgetsInFullscreen) }
    }
    @Published var pauseWidgetsInLowPowerMode: Bool {
        didSet { defaults.set(pauseWidgetsInLowPowerMode, forKey: Keys.pauseWidgetsInLowPowerMode) }
    }
    @Published var batteryRefreshMultiplier: Double {
        didSet { defaults.set(batteryRefreshMultiplier, forKey: Keys.batteryRefreshMultiplier) }
    }

    private enum Keys {
        static let enableDynamicIsland = "lunanotch.enableDynamicIsland"
        static let showNotchOnAllDisplays = "lunanotch.showNotchOnAllDisplays"
        static let hideNotchInFullscreen = "lunanotch.hideNotchInFullscreen"
        static let hideFromScreenRecording = "lunanotch.hideFromScreenRecording"
        static let enableGlobalHotkey = "lunanotch.enableGlobalHotkey"
        static let hasCompletedOnboarding = "lunanotch.hasCompletedOnboarding"
        static let enableCalendarInNotch = "lunanotch.enableCalendarInNotch"
        static let enableShelf = "lunanotch.enableShelf"
        static let enableQuickShare = "lunanotch.enableQuickShare"
        static let enableClipboard = "lunanotch.enableClipboard"
        static let enableCameraMirror = "lunanotch.enableCameraMirror"
        static let enableHUDReplacement = "lunanotch.enableHUDReplacement"
        static let enableLyrics = "lunanotch.enableLyrics"

        static let enableDesktopWidgets = "lunanotch.enableDesktopWidgets"
        static let enableWidgetInteraction = "lunanotch.enableWidgetInteraction"
        static let useLoginShellForWidgets = "lunanotch.useLoginShellForWidgets"
        static let widgetDirectoryPath = "lunanotch.widgetDirectoryPath"
        static let disabledWidgetIDs = "lunanotch.disabledWidgetIDs"
        static let approvedShellWidgetHashes = "lunanotch.approvedShellWidgetHashes"
        static let widgetScreenPlacements = "lunanotch.widgetScreenPlacements"

        static let enableMascots = "lunanotch.enableMascots"
        static let enabledMascotIDs = "lunanotch.enabledMascotIDs"
        static let mascotBehaviorMode = "lunanotch.mascotBehaviorMode"
        static let mascotSize = "lunanotch.mascotSize"
        static let mascotSpeed = "lunanotch.mascotSpeed"
        static let mascotAlwaysOnTop = "lunanotch.mascotAlwaysOnTop"
        static let mascotClickThrough = "lunanotch.mascotClickThrough"
        static let hideMascotsInFullscreen = "lunanotch.hideMascotsInFullscreen"
        static let mascotPixelCrisp = "lunanotch.mascotPixelCrisp"
        static let mascotDirectoryPath = "lunanotch.mascotDirectoryPath"

        static let powerProfile = "lunanotch.powerProfile"
        static let pauseWidgetsInFullscreen = "lunanotch.pauseWidgetsInFullscreen"
        static let pauseWidgetsInLowPowerMode = "lunanotch.pauseWidgetsInLowPowerMode"
        static let batteryRefreshMultiplier = "lunanotch.batteryRefreshMultiplier"
    }

    static var defaultWidgetsDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport.appendingPathComponent("LunaNotch/Widgets", isDirectory: true)
    }

    var widgetsDirectoryURL: URL {
        URL(fileURLWithPath: widgetDirectoryPath, isDirectory: true)
    }

    static var defaultMascotsDirectory: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport.appendingPathComponent("LunaNotch/Mascots", isDirectory: true)
    }

    var mascotsDirectoryURL: URL {
        URL(fileURLWithPath: mascotDirectoryPath, isDirectory: true)
    }

    private init() {
        defaults.register(defaults: [
            Keys.enableDynamicIsland: true,
            Keys.showNotchOnAllDisplays: false,
            Keys.hideNotchInFullscreen: true,
            Keys.hideFromScreenRecording: false,
            Keys.enableGlobalHotkey: true,
            Keys.hasCompletedOnboarding: false,
            Keys.enableCalendarInNotch: false, // opt-in for Calendar permission
            Keys.enableShelf: true,
            Keys.enableQuickShare: true,
            Keys.enableClipboard: true,
            Keys.enableCameraMirror: false,    // opt-in for Camera permission
            Keys.enableHUDReplacement: false,  // opt-in for Accessibility permission
            Keys.enableLyrics: true,

            Keys.enableDesktopWidgets: false,  // opt-in so first launch stays lightweight
            Keys.enableWidgetInteraction: true,
            Keys.useLoginShellForWidgets: false,
            Keys.widgetDirectoryPath: Self.defaultWidgetsDirectory.path,
            Keys.disabledWidgetIDs: [String](),
            Keys.approvedShellWidgetHashes: [String: String](),
            Keys.widgetScreenPlacements: [String: String](),

            Keys.enableMascots: false,
            Keys.enabledMascotIDs: ["builtin.hamster"],
            Keys.mascotBehaviorMode: MascotBehaviorMode.roamDesktop.rawValue,
            Keys.mascotSize: 88.0,
            Keys.mascotSpeed: 1.0,
            Keys.mascotAlwaysOnTop: true,
            Keys.mascotClickThrough: false,
            Keys.hideMascotsInFullscreen: true,
            Keys.mascotPixelCrisp: true,
            Keys.mascotDirectoryPath: Self.defaultMascotsDirectory.path,

            Keys.powerProfile: PowerProfile.automatic.rawValue,
            Keys.pauseWidgetsInFullscreen: true,
            Keys.pauseWidgetsInLowPowerMode: true,
            Keys.batteryRefreshMultiplier: 2.0
        ])

        self.enableDynamicIsland = defaults.bool(forKey: Keys.enableDynamicIsland)
        self.showNotchOnAllDisplays = defaults.bool(forKey: Keys.showNotchOnAllDisplays)
        self.hideNotchInFullscreen = defaults.bool(forKey: Keys.hideNotchInFullscreen)
        self.hideFromScreenRecording = defaults.bool(forKey: Keys.hideFromScreenRecording)
        self.enableGlobalHotkey = defaults.bool(forKey: Keys.enableGlobalHotkey)
        self.hasCompletedOnboarding = defaults.bool(forKey: Keys.hasCompletedOnboarding)
        self.enableCalendarInNotch = defaults.bool(forKey: Keys.enableCalendarInNotch)
        self.enableShelf = defaults.bool(forKey: Keys.enableShelf)
        self.enableQuickShare = defaults.bool(forKey: Keys.enableQuickShare)
        self.enableClipboard = defaults.bool(forKey: Keys.enableClipboard)
        self.enableCameraMirror = defaults.bool(forKey: Keys.enableCameraMirror)
        self.enableHUDReplacement = defaults.bool(forKey: Keys.enableHUDReplacement)
        self.enableLyrics = defaults.bool(forKey: Keys.enableLyrics)

        self.enableDesktopWidgets = defaults.bool(forKey: Keys.enableDesktopWidgets)
        self.enableWidgetInteraction = defaults.bool(forKey: Keys.enableWidgetInteraction)
        self.useLoginShellForWidgets = defaults.bool(forKey: Keys.useLoginShellForWidgets)
        self.widgetDirectoryPath = defaults.string(forKey: Keys.widgetDirectoryPath) ?? Self.defaultWidgetsDirectory.path
        self.disabledWidgetIDs = Set(defaults.stringArray(forKey: Keys.disabledWidgetIDs) ?? [])
        self.approvedShellWidgetHashes = defaults.dictionary(forKey: Keys.approvedShellWidgetHashes) as? [String: String] ?? [:]
        self.widgetScreenPlacements = defaults.dictionary(forKey: Keys.widgetScreenPlacements) as? [String: String] ?? [:]

        self.enableMascots = defaults.bool(forKey: Keys.enableMascots)
        self.enabledMascotIDs = Set(defaults.stringArray(forKey: Keys.enabledMascotIDs) ?? ["builtin.hamster"])
        let behaviorStr = defaults.string(forKey: Keys.mascotBehaviorMode) ?? MascotBehaviorMode.roamDesktop.rawValue
        self.mascotBehaviorMode = MascotBehaviorMode(rawValue: behaviorStr) ?? .roamDesktop
        let savedMascotSize = defaults.double(forKey: Keys.mascotSize)
        self.mascotSize = savedMascotSize > 0 ? savedMascotSize : 88.0
        let savedMascotSpeed = defaults.double(forKey: Keys.mascotSpeed)
        self.mascotSpeed = savedMascotSpeed > 0 ? savedMascotSpeed : 1.0
        self.mascotAlwaysOnTop = defaults.bool(forKey: Keys.mascotAlwaysOnTop)
        self.mascotClickThrough = defaults.bool(forKey: Keys.mascotClickThrough)
        self.hideMascotsInFullscreen = defaults.bool(forKey: Keys.hideMascotsInFullscreen)
        self.mascotPixelCrisp = defaults.bool(forKey: Keys.mascotPixelCrisp)
        self.mascotDirectoryPath = defaults.string(forKey: Keys.mascotDirectoryPath) ?? Self.defaultMascotsDirectory.path

        let profileStr = defaults.string(forKey: Keys.powerProfile) ?? PowerProfile.automatic.rawValue
        self.powerProfile = PowerProfile(rawValue: profileStr) ?? .automatic
        self.pauseWidgetsInFullscreen = defaults.bool(forKey: Keys.pauseWidgetsInFullscreen)
        self.pauseWidgetsInLowPowerMode = defaults.bool(forKey: Keys.pauseWidgetsInLowPowerMode)
        let mult = defaults.double(forKey: Keys.batteryRefreshMultiplier)
        self.batteryRefreshMultiplier = mult > 0 ? mult : 2.0
    }

    func isWidgetEnabled(_ id: String) -> Bool {
        !disabledWidgetIDs.contains(id)
    }

    func setWidgetEnabled(_ id: String, enabled: Bool) {
        if enabled {
            disabledWidgetIDs.remove(id)
        } else {
            disabledWidgetIDs.insert(id)
        }
    }

    func isShellApproved(widgetID: String, contentHash: String) -> Bool {
        approvedShellWidgetHashes[widgetID] == contentHash
    }

    func approveShell(widgetID: String, contentHash: String) {
        approvedShellWidgetHashes[widgetID] = contentHash
    }

    func revokeShell(widgetID: String) {
        approvedShellWidgetHashes.removeValue(forKey: widgetID)
    }

    func screenPlacement(for widgetID: String) -> WidgetScreenPlacement {
        if let raw = widgetScreenPlacements[widgetID], let p = WidgetScreenPlacement(rawValue: raw) {
            return p
        }
        return .allScreens
    }

    func setScreenPlacement(_ placement: WidgetScreenPlacement, for widgetID: String) {
        widgetScreenPlacements[widgetID] = placement.rawValue
    }

    func isMascotEnabled(_ id: String) -> Bool {
        enabledMascotIDs.contains(id)
    }

    func setMascotEnabled(_ id: String, enabled: Bool) {
        if enabled {
            enabledMascotIDs.insert(id)
        } else {
            enabledMascotIDs.remove(id)
        }
    }

    static func sha256Hex(of data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}
