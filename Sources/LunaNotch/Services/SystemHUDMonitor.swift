import AppKit
import Combine
import CoreAudio
import CoreWLAN
import Foundation
import IOBluetooth
import IOKit.hid
import IOKit.ps
import Network

struct AudioOutputDevice: Identifiable, Equatable {
    let id: AudioDeviceID
    let name: String
    let iconName: String
    let isBluetooth: Bool
    let isAirPlay: Bool
}

enum BluetoothDeviceKind: Equatable {
    case headphones
    case speaker
    case gamepad
    case mouse
    case keyboard
    case accessory
    case audioOutput
}

enum IslandAlert: Equatable {
    case charging(percent: Int, isPluggedIn: Bool)
    case bluetoothConnected(name: String, iconName: String, kind: BluetoothDeviceKind)
    case wifi(connected: Bool, networkName: String)
}

/// Pure event-driven system hardware monitor (0% idle CPU):
/// - IOKit power source run-loop callback for charging transitions
/// - IOBluetooth connect notifications for headphones, speakers, and gamepads
/// - CoreAudio property listeners for audio output device changes & 1-click switching
final class SystemHUDMonitor: NSObject, ObservableObject {
    @Published private(set) var activeAudioDevice: AudioOutputDevice?
    @Published private(set) var outputDevices: [AudioOutputDevice] = []
    @Published private(set) var activeAlert: IslandAlert?
    @Published private(set) var isMicMuted: Bool = false

    private var powerRunLoopSource: CFRunLoopSource?
    private var bluetoothNotification: IOBluetoothUserNotification?
    private var hidManager: IOHIDManager?
    private var wifiMonitor: NWPathMonitor?
    private var defaultOutputListener: AudioObjectPropertyListenerBlock?
    private var devicesListListener: AudioObjectPropertyListenerBlock?
    private var alertDismissWorkItem: DispatchWorkItem?

    private var isPluggedIn: Bool = false
    private var hasInitializedPower: Bool = false
    private var hasInitializedAudio: Bool = false
    private var hasInitializedWifi: Bool = false
    private var hasInitializedHID: Bool = false
    private var lastWifiConnected: Bool = false
    private var lastWifiSSID: String = ""
    private var lastBluetoothAlertName: String = ""
    private var lastBluetoothAlertTime: Date = .distantPast

    override init() {
        super.init()
        readBatteryState(triggerAlert: false)
        hasInitializedPower = true
        setupPowerNotification()

        readAudioDevices(triggerAlert: false)
        hasInitializedAudio = true
        setupAudioListeners()
        syncMicMuteState()

        setupBluetoothConnectNotifications()
        setupBluetoothHIDMonitor()
        setupWifiMonitor()
    }

    deinit {
        alertDismissWorkItem?.cancel()
        bluetoothNotification?.unregister()
        if let mgr = hidManager {
            IOHIDManagerUnscheduleFromRunLoop(mgr, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
            IOHIDManagerClose(mgr, IOOptionBits(kIOHIDOptionsTypeNone))
        }
        wifiMonitor?.cancel()
        if let src = powerRunLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .defaultMode)
        }
        removeAudioListeners()
    }

    // MARK: - Public Audio Output Switching

    func selectOutputDevice(_ device: AudioOutputDevice) {
        var deviceID = device.id
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectSetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            size,
            &deviceID
        )
        if status == noErr {
            DispatchQueue.main.async { [weak self] in
                self?.activeAudioDevice = device
            }
        }
    }

    // MARK: - Global Microphone Mute (CoreAudio Default Input Device)

    func syncMicMuteState() {
        let inputID = fetchDefaultInputDeviceID()
        guard inputID != 0 else { return }
        var muted: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectGetPropertyData(inputID, &addr, 0, nil, &size, &muted) == noErr {
            DispatchQueue.main.async { self.isMicMuted = (muted != 0) }
        }
    }

    func toggleMicMute() {
        let inputID = fetchDefaultInputDeviceID()
        guard inputID != 0 else { return }
        let nextMuted = !isMicMuted
        var val: UInt32 = nextMuted ? 1 : 0
        let size = UInt32(MemoryLayout<UInt32>.size)
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectSetPropertyData(inputID, &addr, 0, nil, size, &val) == noErr {
            DispatchQueue.main.async { self.isMicMuted = nextMuted }
        } else {
            // Fallback: mute via input scalar volume = 0 if device doesn't expose mute property
            var vol: Float32 = nextMuted ? 0.0 : 1.0
            let vSize = UInt32(MemoryLayout<Float32>.size)
            var vAddr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyVolumeScalar,
                mScope: kAudioDevicePropertyScopeInput,
                mElement: kAudioObjectPropertyElementMain
            )
            if AudioObjectSetPropertyData(inputID, &vAddr, 0, nil, vSize, &vol) == noErr {
                DispatchQueue.main.async { self.isMicMuted = nextMuted }
            }
        }
    }

    private func fetchDefaultInputDeviceID() -> AudioDeviceID {
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceID)
        return deviceID
    }

    private func showTransientAlert(_ alert: IslandAlert, duration: TimeInterval = 3.4) {
        alertDismissWorkItem?.cancel()
        activeAlert = alert
        let item = DispatchWorkItem { [weak self] in
            self?.activeAlert = nil
        }
        alertDismissWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: item)
    }

    // MARK: - Wi-Fi Connection Monitor (Event-Driven NWPathMonitor)

    private func setupWifiMonitor() {
        let monitor = NWPathMonitor(requiredInterfaceType: .wifi)
        monitor.pathUpdateHandler = { [weak self] path in
            let connected = (path.status == .satisfied)
            let ssid = CWWiFiClient.shared().interface()?.ssid()?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            DispatchQueue.main.async {
                guard let self else { return }
                if !self.hasInitializedWifi {
                    self.hasInitializedWifi = true
                    self.lastWifiConnected = connected
                    self.lastWifiSSID = ssid
                    return
                }
                let changed = (connected != self.lastWifiConnected)
                    || (connected && !ssid.isEmpty && ssid != self.lastWifiSSID)
                self.lastWifiConnected = connected
                self.lastWifiSSID = ssid

                if changed {
                    let label = ssid.isEmpty ? "Wi-Fi" : ssid
                    self.showTransientAlert(.wifi(connected: connected, networkName: label), duration: 2.8)
                }
            }
        }
        monitor.start(queue: DispatchQueue(label: "com.lunanotch.wifi", qos: .utility))
        wifiMonitor = monitor
    }

    // MARK: - BLE / Bluetooth HID Monitor (Mice, Keyboards, Trackpads, Gamepads)

    private func setupBluetoothHIDMonitor() {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
        let matching: [[String: Any]] = [
            [kIOHIDDeviceUsagePageKey as String: kHIDPage_GenericDesktop, kIOHIDDeviceUsageKey as String: kHIDUsage_GD_Mouse],
            [kIOHIDDeviceUsagePageKey as String: kHIDPage_GenericDesktop, kIOHIDDeviceUsageKey as String: kHIDUsage_GD_Pointer],
            [kIOHIDDeviceUsagePageKey as String: kHIDPage_GenericDesktop, kIOHIDDeviceUsageKey as String: kHIDUsage_GD_Keyboard],
            [kIOHIDDeviceUsagePageKey as String: kHIDPage_GenericDesktop, kIOHIDDeviceUsageKey as String: kHIDUsage_GD_GamePad],
            [kIOHIDDeviceUsagePageKey as String: kHIDPage_GenericDesktop, kIOHIDDeviceUsageKey as String: kHIDUsage_GD_Joystick]
        ]
        IOHIDManagerSetDeviceMatchingMultiple(manager, matching as CFArray)

        let context = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { ctx, _, _, device in
            guard let ctx else { return }
            let monitor = Unmanaged<SystemHUDMonitor>.fromOpaque(ctx).takeUnretainedValue()
            monitor.handleHIDDeviceMatched(device)
        }, context)

        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.defaultMode.rawValue)
        IOHIDManagerOpen(manager, IOOptionBits(kIOHIDOptionsTypeNone))
        hidManager = manager

        // Skip initial enumeration of already-connected devices at app launch
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            self?.hasInitializedHID = true
        }
    }

    private func handleHIDDeviceMatched(_ device: IOHIDDevice) {
        guard hasInitializedHID else { return }

        let transport = (IOHIDDeviceGetProperty(device, kIOHIDTransportKey as CFString) as? String ?? "").lowercased()
        // Only trigger for wireless/Bluetooth/BLE HID devices (skip built-in laptop trackpad/keyboard)
        guard transport.contains("bluetooth") else { return }

        let product = (IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !product.isEmpty else { return }

        let usage = (IOHIDDeviceGetProperty(device, kIOHIDPrimaryUsageKey as CFString) as? Int) ?? 0
        let classified = classifyHIDDevice(name: product, primaryUsage: usage)

        DispatchQueue.main.async { [weak self] in
            self?.emitBluetoothAlertIfNew(name: product, icon: classified.icon, kind: classified.kind)
        }
    }

    private func classifyHIDDevice(name: String, primaryUsage: Int) -> (kind: BluetoothDeviceKind, icon: String) {
        let lower = name.lowercased()
        if lower.contains("magic mouse") { return (.mouse, "magicmouse.fill") }
        if lower.contains("mouse") || primaryUsage == kHIDUsage_GD_Mouse || primaryUsage == kHIDUsage_GD_Pointer {
            return (.mouse, "computermouse.fill")
        }
        if lower.contains("trackpad") { return (.mouse, "rectangle.and.hand.point.up.left.filled") }
        if lower.contains("keyboard") || primaryUsage == kHIDUsage_GD_Keyboard {
            return (.keyboard, "keyboard.fill")
        }
        if primaryUsage == kHIDUsage_GD_GamePad || primaryUsage == kHIDUsage_GD_Joystick
            || lower.contains("controller") || lower.contains("dualsense") || lower.contains("xbox") {
            return (.gamepad, "gamecontroller.fill")
        }
        return (.accessory, "dot.radiowaves.left.and.right")
    }

    private func emitBluetoothAlertIfNew(name: String, icon: String, kind: BluetoothDeviceKind) {
        let normalized = name.lowercased()
        if normalized == lastBluetoothAlertName && Date().timeIntervalSince(lastBluetoothAlertTime) < 4.0 {
            return
        }
        lastBluetoothAlertName = normalized
        lastBluetoothAlertTime = Date()
        showTransientAlert(.bluetoothConnected(name: name, iconName: icon, kind: kind), duration: 3.2)
    }

    // MARK: - IOBluetooth Connect Monitor (Headphones, Speakers, Gamepads, Mice, Keyboards)

    private func setupBluetoothConnectNotifications() {
        bluetoothNotification = IOBluetoothDevice.register(
            forConnectNotifications: self,
            selector: #selector(handleBluetoothConnect(_:device:))
        )
    }

    @objc private func handleBluetoothConnect(_ notification: IOBluetoothUserNotification?, device: IOBluetoothDevice?) {
        guard let device else { return }
        let name = (device.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }

        let classified = classifyBluetoothDevice(device: device, name: name)
        DispatchQueue.main.async { [weak self] in
            self?.emitBluetoothAlertIfNew(name: name, icon: classified.icon, kind: classified.kind)
        }
    }

    private func classifyBluetoothDevice(device: IOBluetoothDevice, name: String) -> (kind: BluetoothDeviceKind, icon: String) {
        let lower = name.lowercased()
        let major = device.deviceClassMajor
        let minor = device.deviceClassMinor

        // 1. Gamepads / Controllers
        let isGamepadClass = (major == BluetoothDeviceClassMajor(kBluetoothDeviceClassMajorPeripheral))
            && ((minor & 0x0F) == 0x01 || (minor & 0x0F) == 0x02)
        let isGamepadName = lower.contains("controller")
            || lower.contains("dualsense")
            || lower.contains("dualshock")
            || lower.contains("xbox")
            || lower.contains("joy-con")
            || lower.contains("8bitdo")
            || lower.contains("gamepad")
            || lower.contains("backbone")
            || lower.contains("stadia")
            || lower.contains("nimbus")
        if isGamepadClass || isGamepadName {
            return (.gamepad, "gamecontroller.fill")
        }

        // 2. Mice & Trackpads
        if lower.contains("magic mouse") { return (.mouse, "magicmouse.fill") }
        let isMouseClass = (major == BluetoothDeviceClassMajor(kBluetoothDeviceClassMajorPeripheral))
            && ((minor & 0x20) != 0)
        if lower.contains("mouse") || lower.contains("mx master") || lower.contains("mx anywhere") || isMouseClass {
            return (.mouse, "computermouse.fill")
        }
        if lower.contains("trackpad") {
            return (.mouse, "rectangle.and.hand.point.up.left.filled")
        }

        // 3. Keyboards
        let isKeyboardClass = (major == BluetoothDeviceClassMajor(kBluetoothDeviceClassMajorPeripheral))
            && ((minor & 0x10) != 0)
        if lower.contains("keyboard") || lower.contains("keychron") || isKeyboardClass {
            return (.keyboard, "keyboard.fill")
        }

        // 4. Headphones / AirPods / Earbuds
        if lower.contains("airpods max") { return (.headphones, "airpodsmax") }
        if lower.contains("airpods pro") { return (.headphones, "airpodspro") }
        if lower.contains("airpods") { return (.headphones, "airpods") }
        if lower.contains("beats") || lower.contains("headphone") || lower.contains("buds")
            || lower.contains("wh-") || lower.contains("wf-") || lower.contains("qc") || lower.contains("earbud") {
            return (.headphones, "headphones")
        }

        // 5. Bluetooth Speakers
        if lower.contains("homepod") { return (.speaker, "homepod.fill") }
        if lower.contains("speaker") || lower.contains("jbl") || lower.contains("boom")
            || lower.contains("soundlink") || lower.contains("soundcore") || lower.contains("marshall")
            || lower.contains("sonos") || lower.contains("pill") || lower.contains("flip") || lower.contains("charge") {
            return (.speaker, "hifispeaker.fill")
        }

        // 6. Generic Bluetooth Audio class
        if major == BluetoothDeviceClassMajor(kBluetoothDeviceClassMajorAudio) {
            if minor == BluetoothDeviceClassMinor(kBluetoothDeviceClassMinorAudioLoudspeaker)
                || minor == BluetoothDeviceClassMinor(kBluetoothDeviceClassMinorAudioHiFi)
                || minor == 0x07 {
                return (.speaker, "hifispeaker.fill")
            }
            return (.headphones, "headphones")
        }

        // 7. Fallback for any other Bluetooth accessory
        return (.accessory, "dot.radiowaves.left.and.right")
    }

    // MARK: - IOKit Charging Monitor (Event-Driven)

    private func setupPowerNotification() {
        let context = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())
        guard let source = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            let monitor = Unmanaged<SystemHUDMonitor>.fromOpaque(ctx).takeUnretainedValue()
            DispatchQueue.main.async {
                monitor.readBatteryState(triggerAlert: true)
            }
        }, context)?.takeRetainedValue() else { return }

        powerRunLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
    }

    private func readBatteryState(triggerAlert: Bool) {
        guard let snapshot = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(snapshot)?.takeRetainedValue() as? [CFTypeRef] else {
            return
        }

        for ps in list {
            guard let desc = IOPSGetPowerSourceDescription(snapshot, ps)?.takeUnretainedValue() as? [String: Any],
                  let type = desc[kIOPSTypeKey] as? String,
                  type == kIOPSInternalBatteryType else {
                continue
            }

            let capacity = desc[kIOPSCurrentCapacityKey] as? Int ?? 100
            let maxCap = max(desc[kIOPSMaxCapacityKey] as? Int ?? 100, 1)
            let percent = min(max(Int(round(Double(capacity) / Double(maxCap) * 100.0)), 0), 100)
            let stateStr = desc[kIOPSPowerSourceStateKey] as? String ?? ""
            let plugged = (stateStr == kIOPSACPowerValue)

            let pluggedChanged = hasInitializedPower && (plugged != isPluggedIn)
            isPluggedIn = plugged

            if triggerAlert && pluggedChanged {
                showTransientAlert(.charging(percent: percent, isPluggedIn: plugged), duration: 3.4)
            }
            return
        }
    }

    // MARK: - CoreAudio Output Monitor (Event-Driven)

    private func setupAudioListeners() {
        var defaultAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let defaultBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            DispatchQueue.main.async {
                self?.readAudioDevices(triggerAlert: true)
            }
        }
        defaultOutputListener = defaultBlock
        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &defaultAddr,
            DispatchQueue.main,
            defaultBlock
        )

        var listAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let listBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            DispatchQueue.main.async {
                self?.readAudioDevices(triggerAlert: false)
            }
        }
        devicesListListener = listBlock
        AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &listAddr,
            DispatchQueue.main,
            listBlock
        )
    }

    private func removeAudioListeners() {
        if let block = defaultOutputListener {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, DispatchQueue.main, block)
        }
        if let block = devicesListListener {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDevices,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, DispatchQueue.main, block)
        }
    }

    private func readAudioDevices(triggerAlert: Bool) {
        let allOutput = fetchAllOutputDevices()
        let defaultID = fetchDefaultOutputDeviceID()
        let current = allOutput.first(where: { $0.id == defaultID })

        let deviceChanged = hasInitializedAudio && (current?.id != activeAudioDevice?.id)

        outputDevices = allOutput
        activeAudioDevice = current

        if triggerAlert && deviceChanged, let current {
            // Avoid double-flashing if IOBluetooth just fired for this exact device within 3s
            let recentlyShown = current.name.lowercased() == lastBluetoothAlertName
                && Date().timeIntervalSince(lastBluetoothAlertTime) < 3.0
            if !recentlyShown {
                let kind: BluetoothDeviceKind
                if current.iconName == "hifispeaker.fill" || current.iconName == "homepod.fill" {
                    kind = .speaker
                } else if current.isBluetooth || current.iconName.contains("airpods") || current.iconName == "headphones" {
                    kind = .headphones
                } else {
                    kind = .audioOutput
                }
                showTransientAlert(
                    .bluetoothConnected(name: current.name, iconName: current.iconName, kind: kind),
                    duration: 3.4
                )
            }
        }
    }

    private func fetchDefaultOutputDeviceID() -> AudioDeviceID {
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceID)
        return deviceID
    }

    private func fetchAllOutputDevices() -> [AudioOutputDevice] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var dataSize: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &dataSize) == noErr,
              dataSize > 0 else {
            return []
        }

        let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &dataSize, &ids) == noErr else {
            return []
        }

        var devices: [AudioOutputDevice] = []
        for id in ids {
            guard hasOutputChannels(deviceID: id),
                  let name = deviceName(deviceID: id),
                  !name.isEmpty else { continue }

            let transport = deviceTransportType(deviceID: id)
            let isBT = (transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE)
            let isAirPlay = (transport == kAudioDeviceTransportTypeAirPlay)
            let icon = iconForDevice(name: name, transport: transport)

            devices.append(AudioOutputDevice(
                id: id,
                name: name,
                iconName: icon,
                isBluetooth: isBT,
                isAirPlay: isAirPlay
            ))
        }
        return devices
    }

    private func hasOutputChannels(deviceID: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &size) == noErr, size > 0 else {
            return false
        }
        let rawPtr = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { rawPtr.deallocate() }
        let bufferList = rawPtr.bindMemory(to: AudioBufferList.self, capacity: 1)
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, bufferList) == noErr else {
            return false
        }
        let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
        return buffers.reduce(0) { $0 + Int($1.mNumberChannels) } > 0
    }

    private func deviceName(deviceID: AudioDeviceID) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioObjectPropertyName,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &name) == noErr else {
            return nil
        }
        return name?.takeRetainedValue() as String?
    }

    private func deviceTransportType(deviceID: AudioDeviceID) -> UInt32 {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyTransportType,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var transport: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &transport)
        return transport
    }

    private func iconForDevice(name: String, transport: UInt32) -> String {
        let lower = name.lowercased()
        if lower.contains("airpods max") { return "airpodsmax" }
        if lower.contains("airpods pro") { return "airpodspro" }
        if lower.contains("airpods") { return "airpods" }
        if lower.contains("homepod") { return "homepod.fill" }
        if lower.contains("speaker") || lower.contains("jbl") || lower.contains("soundlink")
            || lower.contains("soundcore") || lower.contains("marshall") || lower.contains("sonos") {
            return "hifispeaker.fill"
        }
        if lower.contains("beats") || lower.contains("headphone") || lower.contains("buds") || lower.contains("wh-") || lower.contains("bose") {
            return "headphones"
        }
        if transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE {
            return "headphones"
        }
        if transport == kAudioDeviceTransportTypeAirPlay {
            return "airplayaudio"
        }
        if transport == kAudioDeviceTransportTypeHDMI || transport == kAudioDeviceTransportTypeDisplayPort {
            return "display"
        }
        if lower.contains("macbook") || lower.contains("speakers") {
            return "laptopcomputer"
        }
        return "speaker.wave.2.fill"
    }
}
