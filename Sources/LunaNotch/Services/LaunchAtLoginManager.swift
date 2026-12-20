import Foundation
import ServiceManagement

/// Manages auto-launching LunaNotch on macOS reboot and login.
/// Uses Apple's native `SMAppService.mainApp` first (System Settings -> Login Items)
/// and falls back cleanly to a user LaunchAgent plist (`~/Library/LaunchAgents/`)
/// when running an ad-hoc / unsigned local build.
final class LaunchAtLoginManager {
    private static let preferenceKey = "lunanotch.launchAtLoginEnabled"
    private static let agentLabel = "com.lunanotch.desktop"

    private var launchAgentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
            .appendingPathComponent("\(Self.agentLabel).plist")
    }

    var isEnabled: Bool {
        get {
            if SMAppService.mainApp.status == .enabled {
                return true
            }
            if FileManager.default.fileExists(atPath: launchAgentURL.path) {
                return true
            }
            return UserDefaults.standard.object(forKey: Self.preferenceKey) as? Bool ?? true
        }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.preferenceKey)
            apply(enabled: newValue)
        }
    }

    /// Ensures Launch at Login is registered automatically on first launch (default: enabled).
    func syncOnStartup() {
        let shouldEnable = UserDefaults.standard.object(forKey: Self.preferenceKey) as? Bool ?? true
        UserDefaults.standard.set(shouldEnable, forKey: Self.preferenceKey)
        apply(enabled: shouldEnable)
    }

    private func apply(enabled: Bool) {
        if enabled {
            enable()
        } else {
            disable()
        }
    }

    private func enable() {
        // 1. Prefer native SMAppService (shows cleanly in System Settings -> Login Items)
        do {
            if SMAppService.mainApp.status != .enabled {
                try SMAppService.mainApp.register()
            }
            if SMAppService.mainApp.status == .enabled {
                removeLaunchAgentPlist()
                return
            }
        } catch {
            // Fall through to user LaunchAgent for unsigned / local builds
        }

        // 2. Fallback: standard user LaunchAgent plist (runs automatically on every login/reboot)
        writeLaunchAgentPlist()
    }

    private func disable() {
        if SMAppService.mainApp.status == .enabled || SMAppService.mainApp.status == .requiresApproval {
            try? SMAppService.mainApp.unregister()
        }
        removeLaunchAgentPlist()
    }

    private func writeLaunchAgentPlist() {
        let bundlePath = Bundle.main.bundlePath
        let executablePath = Bundle.main.executablePath ?? bundlePath

        let programArgs: [String]
        if bundlePath.hasSuffix(".app") {
            programArgs = ["/usr/bin/open", "-a", bundlePath]
        } else {
            programArgs = [executablePath]
        }

        let plist: [String: Any] = [
            "Label": Self.agentLabel,
            "ProgramArguments": programArgs,
            "RunAtLoad": true,
            "KeepAlive": false,
            "ProcessType": "Interactive"
        ]

        let dir = launchAgentURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
            try? data.write(to: launchAgentURL, options: .atomic)
        }
    }

    private func removeLaunchAgentPlist() {
        if FileManager.default.fileExists(atPath: launchAgentURL.path) {
            try? FileManager.default.removeItem(at: launchAgentURL)
        }
    }
}
