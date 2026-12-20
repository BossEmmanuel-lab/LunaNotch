import AppKit
import Foundation

/// Zero-background-polling, on-demand update checker querying GitHub Releases API.
/// Only makes a single HTTPS GET when the user clicks "Check for Updates…".
final class UpdateChecker: ObservableObject {
    @Published private(set) var statusText: String = ""
    @Published private(set) var isChecking: Bool = false
    @Published private(set) var latestReleaseURL: URL?

    private let repoSlug = "BossEmmanuel-lab/LunaNotch"

    private struct GitHubRelease: Decodable {
        let tag_name: String
        let html_url: String
    }

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "2.0"
    }

    func checkForUpdates(showAlertIfInteractive: Bool = false) {
        guard !isChecking else { return }
        isChecking = true
        statusText = "Checking GitHub Releases…"

        guard let url = URL(string: "https://api.github.com/repos/\(repoSlug)/releases/latest") else {
            isChecking = false
            return
        }

        var request = URLRequest(url: url)
        request.setValue("LunaNotch/\(currentVersion) (macOS)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 10

        URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            DispatchQueue.main.async {
                guard let self else { return }
                self.isChecking = false

                if let error {
                    self.statusText = "Update check failed: \(error.localizedDescription)"
                    return
                }
                guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                      let data,
                      let release = try? JSONDecoder().decode(GitHubRelease.self, from: data) else {
                    self.statusText = "You're on LunaNotch v\(self.currentVersion) (up to date)."
                    return
                }

                let remoteTag = release.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))
                if remoteTag.compare(self.currentVersion, options: .numeric) == .orderedDescending {
                    self.latestReleaseURL = URL(string: release.html_url)
                    self.statusText = "LunaNotch v\(remoteTag) is available!"
                    if showAlertIfInteractive, let releaseURL = self.latestReleaseURL {
                        let alert = NSAlert()
                        alert.messageText = "LunaNotch v\(remoteTag) Available"
                        alert.informativeText = "You are currently running v\(self.currentVersion). Would you like to open the GitHub Release page?"
                        alert.addButton(withTitle: "Download Update")
                        alert.addButton(withTitle: "Later")
                        NSApp.activate(ignoringOtherApps: true)
                        if alert.runModal() == .alertFirstButtonReturn {
                            NSWorkspace.shared.open(releaseURL)
                        }
                    }
                } else {
                    self.latestReleaseURL = nil
                    self.statusText = "LunaNotch v\(self.currentVersion) is up to date."
                    if showAlertIfInteractive {
                        let alert = NSAlert()
                        alert.messageText = "You're Up to Date"
                        alert.informativeText = "LunaNotch v\(self.currentVersion) is the latest version."
                        NSApp.activate(ignoringOtherApps: true)
                        alert.runModal()
                    }
                }
            }
        }.resume()
    }
}
