import AppKit
import SwiftUI

enum LunaNotchSettingsTab: Hashable {
    case notch
    case widgets
    case mascots
    case power
    case security
}

/// Lazily creates and releases LunaNotch's native Settings window (0 MB overhead when closed).
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var uiState: SettingsUIState?
    private let settings: LunaNotchSettings
    private let powerGovernor: PowerGovernor
    private let widgetManager: DesktopWidgetManager
    private let mascotManager: MascotManager
    private let hudController: HardwareHUDController
    private let launchAtLogin: LaunchAtLoginManager
    private let updateChecker: UpdateChecker
    private let onShowOnboarding: () -> Void

    init(
        settings: LunaNotchSettings,
        powerGovernor: PowerGovernor,
        widgetManager: DesktopWidgetManager,
        mascotManager: MascotManager,
        hudController: HardwareHUDController,
        launchAtLogin: LaunchAtLoginManager,
        updateChecker: UpdateChecker,
        onShowOnboarding: @escaping () -> Void
    ) {
        self.settings = settings
        self.powerGovernor = powerGovernor
        self.widgetManager = widgetManager
        self.mascotManager = mascotManager
        self.hudController = hudController
        self.launchAtLogin = launchAtLogin
        self.updateChecker = updateChecker
        self.onShowOnboarding = onShowOnboarding
        super.init()
    }

    func show(tab: LunaNotchSettingsTab = .notch) {
        if let existing = window {
            uiState?.selectedTab = tab
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let state = SettingsUIState(launchEnabled: launchAtLogin.isEnabled, selectedTab: tab)
        self.uiState = state

        let view = LunaNotchSettingsView(
            settings: settings,
            powerGovernor: powerGovernor,
            widgetManager: widgetManager,
            mascotManager: mascotManager,
            hudController: hudController,
            launchAtLogin: launchAtLogin,
            updateChecker: updateChecker,
            onShowOnboarding: onShowOnboarding,
            uiState: state
        )

        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 610, height: 500),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.title = "LunaNotch Settings"
        win.center()
        win.isReleasedWhenClosed = false
        win.delegate = self
        win.contentView = NSHostingView(rootView: view)

        self.window = win
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        // Release SwiftUI hosting view hierarchy when closed to keep memory minimal
        window?.contentView = nil
        window = nil
        uiState = nil
    }
}

private final class SettingsUIState: ObservableObject {
    @Published var launchEnabled: Bool
    @Published var selectedTab: LunaNotchSettingsTab

    init(launchEnabled: Bool, selectedTab: LunaNotchSettingsTab = .notch) {
        self.launchEnabled = launchEnabled
        self.selectedTab = selectedTab
    }
}

private struct LunaNotchSettingsView: View {
    @ObservedObject var settings: LunaNotchSettings
    @ObservedObject var powerGovernor: PowerGovernor
    @ObservedObject var widgetManager: DesktopWidgetManager
    @ObservedObject var mascotManager: MascotManager
    @ObservedObject var hudController: HardwareHUDController
    let launchAtLogin: LaunchAtLoginManager
    @ObservedObject var updateChecker: UpdateChecker
    let onShowOnboarding: () -> Void
    @ObservedObject var uiState: SettingsUIState

    var body: some View {
        TabView(selection: $uiState.selectedTab) {
            notchTab
                .tabItem { Label("Notch", systemImage: "menubar.rectangle") }
                .tag(LunaNotchSettingsTab.notch)

            widgetsTab
                .tabItem { Label("Widgets", systemImage: "square.grid.2x2") }
                .tag(LunaNotchSettingsTab.widgets)

            mascotsTab
                .tabItem { Label("Mascots", systemImage: "pawprint.fill") }
                .tag(LunaNotchSettingsTab.mascots)

            powerTab
                .tabItem { Label("Power", systemImage: "bolt.batteryblock") }
                .tag(LunaNotchSettingsTab.power)

            securityTab
                .tabItem { Label("Security", systemImage: "lock.shield") }
                .tag(LunaNotchSettingsTab.security)
        }
        .padding(18)
        .frame(width: 610, height: 500)
        .onAppear {
            uiState.launchEnabled = launchAtLogin.isEnabled
        }
    }

    // MARK: - Notch Tab

    private var notchTab: some View {
        Form {
            Section("Dynamic Island") {
                Toggle("Enable Dynamic Island", isOn: $settings.enableDynamicIsland)
                Toggle("Show Notch on All Displays", isOn: $settings.showNotchOnAllDisplays)
                Toggle("Hide Notch in Fullscreen Apps", isOn: $settings.hideNotchInFullscreen)
                Toggle("Hide Notch from Screen Recordings", isOn: $settings.hideFromScreenRecording)
                Toggle("Global Toggle Hotkey (⌃⌥N)", isOn: $settings.enableGlobalHotkey)
                Toggle("Launch LunaNotch at Login", isOn: Binding(
                    get: { uiState.launchEnabled },
                    set: { newVal in
                        uiState.launchEnabled = newVal
                        launchAtLogin.isEnabled = newVal
                    }
                ))
            }

            Section("Notch Modules (Lazy-Loaded — 0% CPU When Off)") {
                Toggle("File Shelf, Quick Look, AirDrop & Converter", isOn: $settings.enableShelf)
                Toggle("Clipboard History (10 Recent + Pinned)", isOn: $settings.enableClipboard)
                Toggle("Quick Share (Android & Windows Nearby Share)", isOn: $settings.enableQuickShare)
                Toggle("Calendar & Reminders (EventKit)", isOn: $settings.enableCalendarInNotch)
                Toggle("Camera Mirror Tab (Live Preview Only)", isOn: $settings.enableCameraMirror)
                Toggle("Replace Volume, Brightness & Keyboard HUD", isOn: $settings.enableHUDReplacement)
                Toggle("Synced Lyrics (lrclib.net)", isOn: $settings.enableLyrics)
            }

            Section("Updates & Setup") {
                HStack {
                    Button(updateChecker.isChecking ? "Checking…" : "Check for Updates") {
                        updateChecker.checkForUpdates(showAlertIfInteractive: false)
                    }
                    .disabled(updateChecker.isChecking)

                    if let url = updateChecker.latestReleaseURL {
                        Button("Download") { NSWorkspace.shared.open(url) }
                    }
                    Spacer()
                    Button("Run Setup Guide") { onShowOnboarding() }
                }
                if !updateChecker.statusText.isEmpty {
                    Text(updateChecker.statusText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if settings.enableHUDReplacement && !hudController.hasAccessibilityPermission {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.yellow)
                    Text("Grant Accessibility permission in System Settings to intercept volume/brightness keys.")
                        .font(.caption)
                    Spacer()
                    Button("Check Again") {
                        hudController.startIntercepting(promptIfNeeded: true)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Widgets Tab (Zero-Node Übersicht Engine)

    private var widgetsTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Toggle("Enable Desktop Widgets", isOn: $settings.enableDesktopWidgets)
                Spacer()
                Toggle("Interactive", isOn: $settings.enableWidgetInteraction)
                Toggle("Login Shell", isOn: $settings.useLoginShellForWidgets)
            }

            HStack(spacing: 8) {
                Button("Open Widgets Folder") { widgetManager.openWidgetsFolder() }
                Button("Reload All") { widgetManager.reloadWidgets() }
                Button("Debug Console") { widgetManager.openDebugConsole() }
                Spacer()
            }

            List {
                if widgetManager.widgets.isEmpty {
                    Text("No widgets found in ~/Library/Application Support/LunaNotch/Widgets")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(widgetManager.widgets) { widget in
                        HStack(spacing: 10) {
                            Toggle("", isOn: Binding(
                                get: { widget.isEnabled },
                                set: { _ in widgetManager.toggleWidget(widget.id) }
                            ))
                            .labelsHidden()

                            VStack(alignment: .leading, spacing: 2) {
                                Text(widget.name)
                                    .font(.system(size: 13, weight: .medium))
                                Text(widget.relativeEntryPath)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }

                            Spacer()

                            Picker("", selection: Binding(
                                get: { settings.screenPlacement(for: widget.id) },
                                set: { widgetManager.setScreenPlacement($0, for: widget.id) }
                            )) {
                                ForEach(WidgetScreenPlacement.allCases) { p in
                                    Text(p.rawValue).tag(p)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 112)
                            .controlSize(.small)

                            if widget.requestsShell {
                                if widget.isShellApproved {
                                    Label("Shell Approved", systemImage: "checkmark.shield.fill")
                                        .font(.caption2)
                                        .foregroundStyle(.green)
                                    Button("Revoke") {
                                        widgetManager.revokeShellForWidget(widget.id)
                                    }
                                    .controlSize(.small)
                                } else {
                                    Label("Shell Blocked", systemImage: "exclamationmark.shield.fill")
                                        .font(.caption2)
                                        .foregroundStyle(.orange)
                                    Button("Approve Shell") {
                                        widgetManager.approveShellForWidget(widget.id)
                                    }
                                    .controlSize(.small)
                                }
                            } else {
                                Label("Sandboxed JS", systemImage: "lock.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .frame(maxHeight: .infinity)
        }
    }

    // MARK: - Mascots Tab (Desktop Screen Pets & Mochi Sprite Packs)

    private var mascotsTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Toggle("Enable Desktop Mascots", isOn: $settings.enableMascots)
                    .font(.headline)
                Spacer()
                Picker("Behavior", selection: $settings.mascotBehaviorMode) {
                    ForEach(MascotBehaviorMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .frame(width: 210)
            }

            HStack(spacing: 16) {
                HStack(spacing: 6) {
                    Text("Size")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Slider(value: $settings.mascotSize, in: 44...148, step: 4)
                    Text("\(Int(settings.mascotSize))pt")
                        .font(.caption)
                        .monospacedDigit()
                        .frame(width: 34, alignment: .trailing)
                }

                HStack(spacing: 6) {
                    Text("Speed")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Slider(value: $settings.mascotSpeed, in: 0.4...2.0, step: 0.1)
                    Text(String(format: "%.1fx", settings.mascotSpeed))
                        .font(.caption)
                        .monospacedDigit()
                        .frame(width: 30, alignment: .trailing)
                }
            }

            HStack(spacing: 14) {
                Toggle("Always on Top", isOn: $settings.mascotAlwaysOnTop)
                Toggle("Click-Through", isOn: $settings.mascotClickThrough)
                Toggle("Hide in Fullscreen", isOn: $settings.hideMascotsInFullscreen)
                Toggle("Crisp Pixels", isOn: $settings.mascotPixelCrisp)
            }
            .controlSize(.small)

            HStack(spacing: 8) {
                Button("Import Mascot…") { mascotManager.importMascotFromPanel() }
                Button("Open Mascots Folder") { mascotManager.openMascotsFolder() }
                Button("Reload") { mascotManager.reloadMascots() }
                Spacer()
            }

            if mascotManager.activeCount > 0 {
                HStack(spacing: 8) {
                    Text("Interact:")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("Pet ♥") { mascotManager.petAll() }
                    Button("Feed 🌻") { mascotManager.feedAll() }
                    Button("Roll 🌀") { mascotManager.rollAll() }
                    Button("Groom ✨") { mascotManager.groomAll() }
                    Spacer()
                }
                .controlSize(.small)
            }

            if !mascotManager.lastImportStatus.isEmpty {
                Text(mascotManager.lastImportStatus)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            List {
                ForEach(mascotManager.availableMascots) { pack in
                    HStack(spacing: 10) {
                        Toggle("", isOn: Binding(
                            get: { settings.isMascotEnabled(pack.id) },
                            set: { _ in mascotManager.toggleMascot(pack.id) }
                        ))
                        .labelsHidden()

                        Group {
                            if let preview = pack.previewImage {
                                Image(nsImage: preview)
                                    .interpolation(pack.isPixelArt ? .none : .high)
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                            } else {
                                Image(systemName: "pawprint.fill")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .frame(width: 32, height: 32)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 6))

                        VStack(alignment: .leading, spacing: 2) {
                            Text(pack.name)
                                .font(.system(size: 13, weight: .medium))
                            Text(pack.subtitle)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        Text("\(pack.availableStates.count) state\(pack.availableStates.count == 1 ? "" : "s")")
                            .font(.caption2)
                            .foregroundStyle(.secondary)

                        if pack.source.isCustom {
                            Button(role: .destructive) {
                                mascotManager.deleteCustomMascot(pack)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                            .help("Move custom mascot to Trash")
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
            .frame(maxHeight: .infinity)

            Text("Supports Mochi / Aseprite JSON + PNG sprite sheets, multi-state folders, animated GIFs, and PNG strips. Click to pet, double-click to feed a sunflower seed, drag to pick up, or right-click for more interactions.")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Power Tab

    private var powerTab: some View {
        Form {
            Section("Live Power Status") {
                LabeledContent("Governor State", value: powerGovernor.powerStatusSummary)
                LabeledContent("Power Source", value: powerGovernor.isOnBattery ? "Battery" : "AC Adapter")
                LabeledContent("Low Power Mode", value: powerGovernor.isLowPowerMode ? "Active" : "Off")
                LabeledContent("Effective Widget Refresh Scale", value: String(format: "%.1fx", powerGovernor.widgetRefreshMultiplier))
            }

            Section("Battery Optimization Policy") {
                Picker("Power Profile", selection: $settings.powerProfile) {
                    ForEach(PowerProfile.allCases) { profile in
                        Text(profile.rawValue).tag(profile)
                    }
                }
                Toggle("Freeze Desktop Widgets in Fullscreen Apps", isOn: $settings.pauseWidgetsInFullscreen)
                Toggle("Freeze Desktop Widgets in macOS Low Power Mode", isOn: $settings.pauseWidgetsInLowPowerMode)
                HStack {
                    Text("Battery Refresh Coalescing")
                    Slider(value: $settings.batteryRefreshMultiplier, in: 1.0...4.0, step: 0.5)
                    Text(String(format: "%.1fx", settings.batteryRefreshMultiplier))
                        .monospacedDigit()
                        .frame(width: 34)
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Security Tab

    private var securityTab: some View {
        Form {
            Section("Zero-Port Widget Architecture") {
                Text("Unlike Übersicht, LunaNotch runs zero Node.js servers and opens zero localhost TCP ports. Widgets load over a private in-process `lunanotch-widget://` WebKit scheme.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Cryptographic Shell Approval") {
                Text("Widgets cannot run bash commands until you explicitly approve them. LunaNotch stores the SHA-256 hash of each approved widget—if a widget file is modified on disk, shell access is automatically revoked.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Privacy Guarantees") {
                Text("• Zero analytics, telemetry, or crash tracking.\n• Camera Mirror never records or captures frames and shuts down immediately on collapse.\n• Hardware HUD tap listens strictly to NX_SYSDEFINED media keys—never regular keystrokes.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
