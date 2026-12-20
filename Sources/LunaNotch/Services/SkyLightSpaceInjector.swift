import AppKit
import CoreGraphics
import Darwin
import Foundation

/// Interfaces with macOS's private `SkyLight.framework` (WindowServer) via dynamic `dlopen`/`dlsym`
/// to create an unmanaged high-level space at `kSLSSpaceAbsoluteLevelNotificationCenterAtScreenLock` (400)
/// and inject LunaNotch's interactive lock-screen windows directly above `loginwindow`'s password screen.
///
/// Key properties:
/// - Zero link-time dependency on private frameworks (loads dynamically at runtime).
/// - Uses `@convention(c)` function pointers matching the exact ARM64/x86_64 CGS/SLS ABI.
/// - Tracks injected windows and cleanly ejects + destroys the custom SkyLight space on unlock or quit.
final class SkyLightSpaceInjector {
    static let shared = SkyLightSpaceInjector()

    /// Known SkyLight absolute space levels (from CGS/SkyLight internals).
    enum SpaceAbsoluteLevel: Int32 {
        case `default` = 0
        case setupAssistant = 100
        case securityAgent = 200
        case screenLock = 300
        /// Sits directly above macOS `loginwindow` lock screen & screen saver,
        /// while staying below VoiceOver (600) and BootProgress (500).
        case notificationCenterAtScreenLock = 400
    }

    // MARK: - Private C Function Pointer Types

    private typealias SLSMainConnectionIDFn = @convention(c) () -> Int32
    private typealias SLSSpaceCreateFn = @convention(c) (Int32, Int32, CFDictionary?) -> UInt64
    private typealias SLSSpaceSetAbsoluteLevelFn = @convention(c) (Int32, UInt64, Int32) -> Int32
    private typealias SLSShowSpacesFn = @convention(c) (Int32, CFArray) -> Int32
    private typealias SLSHideSpacesFn = @convention(c) (Int32, CFArray) -> Int32
    private typealias SLSSpaceDestroyFn = @convention(c) (Int32, UInt64) -> Int32
    private typealias SLSSpaceAddWindowsAndRemoveFromSpacesFn = @convention(c) (Int32, UInt64, CFArray, Int32) -> Int32
    private typealias SLSAddWindowsToSpacesFn = @convention(c) (Int32, CFArray, CFArray) -> Void
    private typealias SLSRemoveWindowsFromSpacesFn = @convention(c) (Int32, CFArray, CFArray) -> Void

    // MARK: - Loaded Symbols

    private var frameworkHandle: UnsafeMutableRawPointer?
    private var fnMainConnectionID: SLSMainConnectionIDFn?
    private var fnSpaceCreate: SLSSpaceCreateFn?
    private var fnSpaceSetAbsoluteLevel: SLSSpaceSetAbsoluteLevelFn?
    private var fnShowSpaces: SLSShowSpacesFn?
    private var fnHideSpaces: SLSHideSpacesFn?
    private var fnSpaceDestroy: SLSSpaceDestroyFn?
    private var fnSpaceAddWindowsAndRemoveFromSpaces: SLSSpaceAddWindowsAndRemoveFromSpacesFn?
    private var fnAddWindowsToSpaces: SLSAddWindowsToSpacesFn?
    private var fnRemoveWindowsFromSpaces: SLSRemoveWindowsFromSpacesFn?

    // MARK: - Active Lock-Screen Space State

    private(set) var isAvailable: Bool = false
    private(set) var activeSpaceID: UInt64?
    private var injectedWindowNumbers = Set<Int>()

    private init() {
        loadSkyLightSymbols()
    }

    deinit {
        teardown()
        if let handle = frameworkHandle {
            dlclose(handle)
        }
    }

    // MARK: - Dynamic Symbol Resolution

    private func loadSkyLightSymbols() {
        let candidatePaths = [
            "/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight",
            "/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight"
        ]

        var handle: UnsafeMutableRawPointer?
        for path in candidatePaths {
            if let opened = dlopen(path, RTLD_NOW | RTLD_LOCAL) {
                handle = opened
                break
            }
        }
        guard let handle else {
            isAvailable = false
            return
        }
        frameworkHandle = handle

        fnMainConnectionID = resolve(handle, "SLSMainConnectionID", as: SLSMainConnectionIDFn.self)
            ?? resolve(handle, "_CGSDefaultConnection", as: SLSMainConnectionIDFn.self)
        fnSpaceCreate = resolve(handle, "SLSSpaceCreate", as: SLSSpaceCreateFn.self)
            ?? resolve(handle, "CGSSpaceCreate", as: SLSSpaceCreateFn.self)
        fnSpaceSetAbsoluteLevel = resolve(handle, "SLSSpaceSetAbsoluteLevel", as: SLSSpaceSetAbsoluteLevelFn.self)
            ?? resolve(handle, "CGSSpaceSetAbsoluteLevel", as: SLSSpaceSetAbsoluteLevelFn.self)
        fnShowSpaces = resolve(handle, "SLSShowSpaces", as: SLSShowSpacesFn.self)
            ?? resolve(handle, "CGSShowSpaces", as: SLSShowSpacesFn.self)
        fnHideSpaces = resolve(handle, "SLSHideSpaces", as: SLSHideSpacesFn.self)
            ?? resolve(handle, "CGSHideSpaces", as: SLSHideSpacesFn.self)
        fnSpaceDestroy = resolve(handle, "SLSSpaceDestroy", as: SLSSpaceDestroyFn.self)
            ?? resolve(handle, "CGSSpaceDestroy", as: SLSSpaceDestroyFn.self)
        fnSpaceAddWindowsAndRemoveFromSpaces = resolve(
            handle,
            "SLSSpaceAddWindowsAndRemoveFromSpaces",
            as: SLSSpaceAddWindowsAndRemoveFromSpacesFn.self
        )
        fnAddWindowsToSpaces = resolve(handle, "SLSAddWindowsToSpaces", as: SLSAddWindowsToSpacesFn.self)
            ?? resolve(handle, "CGSAddWindowsToSpaces", as: SLSAddWindowsToSpacesFn.self)
        fnRemoveWindowsFromSpaces = resolve(handle, "SLSRemoveWindowsFromSpaces", as: SLSRemoveWindowsFromSpacesFn.self)
            ?? resolve(handle, "CGSRemoveWindowsFromSpaces", as: SLSRemoveWindowsFromSpacesFn.self)

        let hasAssignment = (fnSpaceAddWindowsAndRemoveFromSpaces != nil) || (fnAddWindowsToSpaces != nil)
        isAvailable = (fnMainConnectionID != nil)
            && (fnSpaceCreate != nil)
            && (fnSpaceSetAbsoluteLevel != nil)
            && (fnShowSpaces != nil)
            && hasAssignment
    }

    private func resolve<T>(_ handle: UnsafeMutableRawPointer, _ name: String, as type: T.Type) -> T? {
        guard let sym = dlsym(handle, name) else { return nil }
        return unsafeBitCast(sym, to: T.self)
    }

    // MARK: - Public Injection API

    /// Ensures the unmanaged SkyLight lock-screen space exists and is raised to the lock-screen security layer.
    @discardableResult
    private func ensureLockScreenSpace(level: SpaceAbsoluteLevel = .notificationCenterAtScreenLock) -> (cid: Int32, spaceID: UInt64)? {
        guard isAvailable,
              let mainConn = fnMainConnectionID,
              let spaceCreate = fnSpaceCreate,
              let setLevel = fnSpaceSetAbsoluteLevel,
              let showSpaces = fnShowSpaces else {
            return nil
        }

        let cid = mainConn()
        if let existing = activeSpaceID, existing != 0 {
            _ = setLevel(cid, existing, level.rawValue)
            let spaceArray = [NSNumber(value: existing)] as CFArray
            _ = showSpaces(cid, spaceArray)
            return (cid, existing)
        }

        // Create unmanaged space (type = 1)
        let newSpaceID = spaceCreate(cid, 1, nil)
        guard newSpaceID != 0 else { return nil }

        _ = setLevel(cid, newSpaceID, level.rawValue)
        let spaceArray = [NSNumber(value: newSpaceID)] as CFArray
        _ = showSpaces(cid, spaceArray)

        activeSpaceID = newSpaceID
        return (cid, newSpaceID)
    }

    /// Injects an `NSWindow` (which must already be realized/ordered so `windowNumber > 0`)
    /// into the private SkyLight lock-screen security space so it renders and accepts clicks
    /// directly above macOS's `loginwindow` password screen.
    @discardableResult
    func inject(_ window: NSWindow, level: SpaceAbsoluteLevel = .notificationCenterAtScreenLock) -> Bool {
        let windowNumber = window.windowNumber
        guard windowNumber > 0 else { return false }
        guard let (cid, spaceID) = ensureLockScreenSpace(level: level) else { return false }

        // Ensure the window's CGWindowLevel is also elevated to screenSaver/shielding tier
        let shieldingLevel = max(
            Int(CGWindowLevelForKey(.screenSaverWindow)),
            Int(CGShieldingWindowLevel())
        )
        window.level = NSWindow.Level(rawValue: shieldingLevel)

        let windowArray = [NSNumber(value: windowNumber)] as CFArray
        let spaceArray = [NSNumber(value: spaceID)] as CFArray

        if let moveFn = fnSpaceAddWindowsAndRemoveFromSpaces {
            // Flag 0x7 adds the window to our unmanaged space and detaches it from standard user spaces
            _ = moveFn(cid, spaceID, windowArray, 0x7)
        } else if let addFn = fnAddWindowsToSpaces {
            addFn(cid, windowArray, spaceArray)
        }

        if let showSpaces = fnShowSpaces {
            _ = showSpaces(cid, spaceArray)
        }

        injectedWindowNumbers.insert(windowNumber)
        return true
    }

    /// Re-asserts visibility of the lock-screen space (useful after display wake while still locked).
    func refreshLockScreenSpace() {
        guard isAvailable,
              let spaceID = activeSpaceID,
              let mainConn = fnMainConnectionID,
              let showSpaces = fnShowSpaces else {
            return
        }
        let cid = mainConn()
        if let setLevel = fnSpaceSetAbsoluteLevel {
            _ = setLevel(cid, spaceID, SpaceAbsoluteLevel.notificationCenterAtScreenLock.rawValue)
        }
        let spaceArray = [NSNumber(value: spaceID)] as CFArray
        _ = showSpaces(cid, spaceArray)
    }

    /// Ejects a previously injected window from the SkyLight lock-screen space.
    /// When no injected windows remain, hides and destroys the custom space cleanly.
    func eject(_ window: NSWindow) {
        let windowNumber = window.windowNumber
        injectedWindowNumbers.remove(windowNumber)

        guard let spaceID = activeSpaceID,
              let mainConn = fnMainConnectionID else {
            return
        }
        let cid = mainConn()
        let spaceArray = [NSNumber(value: spaceID)] as CFArray

        if windowNumber > 0, let removeFn = fnRemoveWindowsFromSpaces {
            let windowArray = [NSNumber(value: windowNumber)] as CFArray
            removeFn(cid, windowArray, spaceArray)
        }

        if injectedWindowNumbers.isEmpty {
            destroyActiveSpace(cid: cid, spaceID: spaceID)
        }
    }

    /// Tears down all injected windows and destroys the custom SkyLight space.
    func teardown() {
        guard let spaceID = activeSpaceID,
              let mainConn = fnMainConnectionID else {
            injectedWindowNumbers.removeAll()
            return
        }
        let cid = mainConn()
        let spaceArray = [NSNumber(value: spaceID)] as CFArray

        if !injectedWindowNumbers.isEmpty, let removeFn = fnRemoveWindowsFromSpaces {
            let windowArray = injectedWindowNumbers.map { NSNumber(value: $0) } as CFArray
            removeFn(cid, windowArray, spaceArray)
        }
        injectedWindowNumbers.removeAll()
        destroyActiveSpace(cid: cid, spaceID: spaceID)
    }

    private func destroyActiveSpace(cid: Int32, spaceID: UInt64) {
        let spaceArray = [NSNumber(value: spaceID)] as CFArray
        if let hideSpaces = fnHideSpaces {
            _ = hideSpaces(cid, spaceArray)
        }
        if let destroySpace = fnSpaceDestroy {
            _ = destroySpace(cid, spaceID)
        }
        activeSpaceID = nil
    }
}
