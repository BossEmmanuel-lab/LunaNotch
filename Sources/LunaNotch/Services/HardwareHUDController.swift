import AppKit
import AudioToolbox
import Combine
import CoreAudio
import Foundation
import IOKit.graphics

enum SystemHUDMetric: Equatable {
    case volume(level: Float, isMuted: Bool)
    case brightness(level: Float)
    case keyboardBrightness(level: Float)
}

/// Opt-in hardware Volume & Display Brightness HUD replacement.
/// Strictly intercepts only `NX_SYSDEFINED` (subtype 8) media keys via `CGEventTap` —
/// NEVER taps or inspects regular keyboard keystrokes. Zero polling timers.
final class HardwareHUDController: ObservableObject {
    @Published private(set) var activeHUD: SystemHUDMetric?
    @Published private(set) var hasAccessibilityPermission: Bool = false

    private let settings: LunaNotchSettings
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var dismissWorkItem: DispatchWorkItem?
    private var cancellables = Set<AnyCancellable>()

    private typealias DisplayServicesGetBrightnessFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias DisplayServicesSetBrightnessFn = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private var displayServicesHandle: UnsafeMutableRawPointer?
    private var dsGetBrightness: DisplayServicesGetBrightnessFn?
    private var dsSetBrightness: DisplayServicesSetBrightnessFn?
    private var keyboardClient: NSObject?

    init(settings: LunaNotchSettings = .shared) {
        self.settings = settings
        self.hasAccessibilityPermission = AXIsProcessTrusted()
        loadDisplayServicesIfAvailable()
        loadCoreBrightnessIfAvailable()

        settings.$enableHUDReplacement
            .receive(on: DispatchQueue.main)
            .sink { [weak self] enabled in
                if enabled {
                    self?.startIntercepting(promptIfNeeded: true)
                } else {
                    self?.stopIntercepting()
                }
            }
            .store(in: &cancellables)
    }

    deinit {
        stopIntercepting()
        if let handle = displayServicesHandle {
            dlclose(handle)
        }
    }

    func startIntercepting(promptIfNeeded: Bool) {
        stopIntercepting()
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: promptIfNeeded] as CFDictionary
        let trusted = AXIsProcessTrustedWithOptions(opts)
        hasAccessibilityPermission = trusted
        guard trusted else { return }

        // Only NX_SYSDEFINED (rawValue 14) — never regular keyDown/keyUp events
        let mask: CGEventMask = (1 << 14)
        let refcon = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())

        guard let tap = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, cgEvent, refcon in
                guard let refcon else { return Unmanaged.passUnretained(cgEvent) }
                let controller = Unmanaged<HardwareHUDController>.fromOpaque(refcon).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    if let tap = controller.eventTap {
                        CGEvent.tapEnable(tap: tap, enable: true)
                    }
                    return Unmanaged.passUnretained(cgEvent)
                }
                if controller.handleSystemDefinedEvent(cgEvent) {
                    return nil // Suppress default macOS bezel
                }
                return Unmanaged.passUnretained(cgEvent)
            },
            userInfo: refcon
        ) else {
            return
        }

        eventTap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    func stopIntercepting() {
        dismissWorkItem?.cancel()
        if let tap = eventTap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        eventTap = nil
        runLoopSource = nil
        activeHUD = nil
    }

    private func handleSystemDefinedEvent(_ cgEvent: CGEvent) -> Bool {
        guard let nsEvent = NSEvent(cgEvent: cgEvent),
              nsEvent.type == .systemDefined,
              nsEvent.subtype.rawValue == 8 else {
            return false
        }

        let data1 = nsEvent.data1
        let keyCode = Int32((data1 & 0xFFFF0000) >> 16)
        let keyFlags = data1 & 0x0000FFFF
        let keyState = (keyFlags & 0xFF00) >> 8
        let isKeyDown = (keyState == 0x0A)
        guard isKeyDown else { return false }

        let step: Float = (nsEvent.modifierFlags.contains([.option, .shift])) ? (1.0 / 64.0) : (1.0 / 16.0)

        switch keyCode {
        case 0: // NX_KEYTYPE_SOUND_UP
            adjustVolume(delta: step)
            return true
        case 1: // NX_KEYTYPE_SOUND_DOWN
            adjustVolume(delta: -step)
            return true
        case 7: // NX_KEYTYPE_MUTE
            toggleMute()
            return true
        case 2: // NX_KEYTYPE_BRIGHTNESS_UP
            if adjustBrightness(delta: step) { return true }
            return false
        case 3: // NX_KEYTYPE_BRIGHTNESS_DOWN
            if adjustBrightness(delta: -step) { return true }
            return false
        case 21: // NX_KEYTYPE_ILLUMINATION_UP
            if adjustKeyboardBrightness(delta: step) { return true }
            return false
        case 22: // NX_KEYTYPE_ILLUMINATION_DOWN
            if adjustKeyboardBrightness(delta: -step) { return true }
            return false
        default:
            return false
        }
    }

    private func showTransientHUD(_ metric: SystemHUDMetric) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.dismissWorkItem?.cancel()
            self.activeHUD = metric
            let work = DispatchWorkItem { [weak self] in
                self?.activeHUD = nil
            }
            self.dismissWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.8, execute: work)
        }
    }

    // MARK: - CoreAudio Volume

    private func defaultOutputDevice() -> AudioDeviceID {
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &deviceID)
        return deviceID
    }

    private func adjustVolume(delta: Float) {
        let dev = defaultOutputDevice()
        guard dev != 0 else { return }

        var vol: Float32 = 0.5
        var size = UInt32(MemoryLayout<Float32>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &vol) == noErr else { return }

        let next = min(max(vol + delta, 0.0), 1.0)
        var mutableNext = next
        AudioObjectSetPropertyData(dev, &addr, 0, nil, size, &mutableNext)

        if next > 0 { setMuted(false, device: dev) }
        showTransientHUD(.volume(level: next, isMuted: next == 0))
    }

    private func toggleMute() {
        let dev = defaultOutputDevice()
        guard dev != 0 else { return }

        var muted: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &muted)
        let nextMuted = (muted == 0)
        setMuted(nextMuted, device: dev)

        var vol: Float32 = 0.5
        var volSize = UInt32(MemoryLayout<Float32>.size)
        var volAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectGetPropertyData(dev, &volAddr, 0, nil, &volSize, &vol)
        showTransientHUD(.volume(level: vol, isMuted: nextMuted))
    }

    private func setMuted(_ muted: Bool, device: AudioDeviceID) {
        var val: UInt32 = muted ? 1 : 0
        let size = UInt32(MemoryLayout<UInt32>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectSetPropertyData(device, &addr, 0, nil, size, &val)
    }

    // MARK: - Display Brightness (DisplayServices)

    private func loadDisplayServicesIfAvailable() {
        let path = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"
        guard let handle = dlopen(path, RTLD_LAZY) else { return }
        displayServicesHandle = handle
        if let getSym = dlsym(handle, "DisplayServicesGetBrightness") {
            dsGetBrightness = unsafeBitCast(getSym, to: DisplayServicesGetBrightnessFn.self)
        }
        if let setSym = dlsym(handle, "DisplayServicesSetBrightness") {
            dsSetBrightness = unsafeBitCast(setSym, to: DisplayServicesSetBrightnessFn.self)
        }
    }

    private func adjustBrightness(delta: Float) -> Bool {
        guard let getFn = dsGetBrightness, let setFn = dsSetBrightness else { return false }
        let displayID = CGMainDisplayID()
        var current: Float = 0.5
        guard getFn(displayID, &current) == 0 else { return false }
        let next = min(max(current + delta, 0.0), 1.0)
        guard setFn(displayID, next) == 0 else { return false }
        showTransientHUD(.brightness(level: next))
        return true
    }

    // MARK: - Keyboard Backlight Brightness (CoreBrightness)

    private func loadCoreBrightnessIfAvailable() {
        let path = "/System/Library/PrivateFrameworks/CoreBrightness.framework"
        guard let bundle = Bundle(path: path), bundle.load(),
              let cls = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type else {
            return
        }
        keyboardClient = cls.init()
    }

    private func adjustKeyboardBrightness(delta: Float) -> Bool {
        guard let client = keyboardClient else { return false }
        let getSel = NSSelectorFromString("brightnessForKeyboard:")
        let setSel = NSSelectorFromString("setBrightness:forKeyboard:")
        guard client.responds(to: getSel), client.responds(to: setSel) else { return false }

        typealias GetIMP = @convention(c) (AnyObject, Selector, UInt64) -> Float
        typealias SetIMP = @convention(c) (AnyObject, Selector, Float, UInt64) -> Bool

        let getFn = unsafeBitCast(client.method(for: getSel), to: GetIMP.self)
        let setFn = unsafeBitCast(client.method(for: setSel), to: SetIMP.self)

        let kbID: UInt64 = 1
        let current = getFn(client, getSel, kbID)
        let next = min(max(current + delta, 0.0), 1.0)
        guard setFn(client, setSel, next, kbID) else { return false }
        showTransientHUD(.keyboardBrightness(level: next))
        return true
    }
}
