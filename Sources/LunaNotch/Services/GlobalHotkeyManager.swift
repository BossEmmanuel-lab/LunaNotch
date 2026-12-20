import Carbon
import Combine
import Foundation

/// Zero-CPU, zero-Accessibility global hotkey listener using Carbon `RegisterEventHotKey`.
/// Registers Control+Option+N (`⌃⌥N`) to toggle the Dynamic Island notch open/closed from anywhere.
final class GlobalHotkeyManager {
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandler: EventHandlerRef?
    private let onTrigger: () -> Void
    private var cancellables = Set<AnyCancellable>()

    init(settings: LunaNotchSettings = .shared, onTrigger: @escaping () -> Void) {
        self.onTrigger = onTrigger
        settings.$enableGlobalHotkey
            .receive(on: DispatchQueue.main)
            .sink { [weak self] enabled in
                if enabled {
                    self?.register()
                } else {
                    self?.unregister()
                }
            }
            .store(in: &cancellables)
    }

    deinit {
        unregister()
    }

    func register() {
        unregister()

        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let refcon = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())

        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, userData in
                guard let userData else { return noErr }
                let mgr = Unmanaged<GlobalHotkeyManager>.fromOpaque(userData).takeUnretainedValue()
                DispatchQueue.main.async { mgr.onTrigger() }
                return noErr
            },
            1,
            &eventSpec,
            refcon,
            &eventHandler
        )
        guard status == noErr else { return }

        // Keycode 45 = 'N', modifiers = Control + Option (⌃⌥N)
        let hotKeyID = EventHotKeyID(signature: OSType(0x4C554E41), id: 1) // 'LUNA'
        let modifiers = UInt32(controlKey | optionKey)
        RegisterEventHotKey(UInt32(kVK_ANSI_N), modifiers, hotKeyID, GetApplicationEventTarget(), 0, &hotKeyRef)
    }

    func unregister() {
        if let hk = hotKeyRef {
            UnregisterEventHotKey(hk)
            hotKeyRef = nil
        }
        if let handler = eventHandler {
            RemoveEventHandler(handler)
            eventHandler = nil
        }
    }
}
