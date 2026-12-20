import AppKit
import SwiftUI

private final class OnboardingState: ObservableObject {
    @Published var step: Int = 0
}

/// Clean, skippable first-launch Onboarding Wizard (lazy-created, released on close).
final class OnboardingWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let settings: LunaNotchSettings
    private let hudController: HardwareHUDController

    init(settings: LunaNotchSettings, hudController: HardwareHUDController) {
        self.settings = settings
        self.hudController = hudController
        super.init()
    }

    func show() {
        if let existing = window {
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let state = OnboardingState()
        let view = OnboardingView(
            settings: settings,
            hudController: hudController,
            state: state,
            onFinish: { [weak self] in
                self?.settings.hasCompletedOnboarding = true
                self?.window?.close()
            }
        )

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 370),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        win.title = "Welcome to LunaNotch"
        win.center()
        win.isReleasedWhenClosed = false
        win.delegate = self
        win.contentView = NSHostingView(rootView: view)

        self.window = win
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        settings.hasCompletedOnboarding = true
        window?.contentView = nil
        window = nil
    }
}

private struct OnboardingView: View {
    @ObservedObject var settings: LunaNotchSettings
    @ObservedObject var hudController: HardwareHUDController
    @ObservedObject var state: OnboardingState
    let onFinish: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 4)

            if state.step == 0 {
                Image(systemName: "waveform.circle.fill")
                    .font(.system(size: 52))
                    .foregroundStyle(.tint)
                Text("Welcome to LunaNotch")
                    .font(.system(size: 22, weight: .bold))
                Text("Dynamic Island hub, Lock Screen ambient player, and zero-Node.js desktop widgets — engineered for 0% idle CPU and maximum battery life.")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
            } else if state.step == 1 {
                Text("Choose Your Notch Features")
                    .font(.system(size: 18, weight: .bold))
                VStack(alignment: .leading, spacing: 10) {
                    Toggle("File Shelf, AirDrop, Quick Look & Image Converter", isOn: $settings.enableShelf)
                    Toggle("Calendar & Reminders (EventKit)", isOn: $settings.enableCalendarInNotch)
                    Toggle("Camera Mirror (Live preview only, never records)", isOn: $settings.enableCameraMirror)
                    Toggle("Replace Volume, Display & Keyboard Backlight HUD", isOn: $settings.enableHUDReplacement)
                    Toggle("Show Notch on All Displays", isOn: $settings.showNotchOnAllDisplays)
                    Toggle("Hide Notch from Screen Recordings", isOn: $settings.hideFromScreenRecording)
                }
                .padding(.horizontal, 28)
            } else {
                Text("Battery & Security Ready")
                    .font(.system(size: 18, weight: .bold))
                VStack(alignment: .leading, spacing: 8) {
                    Label("Widgets automatically freeze on sleep, lock, and fullscreen.", systemImage: "bolt.batteryblock.fill")
                    Label("Zero localhost TCP ports & SHA-256 shell approval.", systemImage: "lock.shield.fill")
                    Label("Press Control + Option + N (⌃⌥N) anytime to toggle the notch.", systemImage: "keyboard")
                }
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 24)
            }

            Spacer()

            HStack {
                if state.step > 0 {
                    Button("Back") { state.step -= 1 }
                } else {
                    Button("Skip") { onFinish() }
                }
                Spacer()
                if state.step < 2 {
                    Button("Continue") { state.step += 1 }
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Get Started") { onFinish() }
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 16)
        }
        .frame(width: 480, height: 370)
    }
}
