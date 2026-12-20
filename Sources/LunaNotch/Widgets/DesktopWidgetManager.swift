import AppKit
import Combine
import Foundation
import WebKit

/// Borderless, transparent desktop-layer window hosting LunaNotch's desktop widgets.
final class DesktopWidgetWindow: NSWindow {
    private let interactive: Bool

    init(frame: NSRect, interactive: Bool) {
        self.interactive = interactive
        super.init(
            contentRect: frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isRestorable = false
        disableSnapshotRestoration()
        collectionBehavior = [.stationary, .canJoinAllSpaces, .ignoresCycle]
        level = NSWindow.Level(rawValue: Int(interactive ? (CGWindowLevelForKey(.normalWindow) - 1) : CGWindowLevelForKey(.desktopWindow)))
        ignoresMouseEvents = true
    }

    override var canBecomeKey: Bool { interactive }
    override var canBecomeMain: Bool { false }
}

/// Zero-Node.js Desktop Widget Engine for LunaNotch.
/// - Discovers `.js`, `.jsx`, `.html`, and `*.widget/` bundles in `~/Library/Application Support/LunaNotch/Widgets`
/// - Watches for changes via kernel `DispatchSourceFileSystemObject` (0% idle CPU)
/// - Lazily creates per-display `WKWebView` windows ONLY when at least one web widget is enabled
/// - Enforces SHA-256 shell approval before executing any widget command
/// - Automatically freezes all widgets & cancels in-flight commands when displays sleep, screen locks, or fullscreen apps cover the desktop
final class DesktopWidgetManager: NSObject, ObservableObject, WKScriptMessageHandler {
    @Published private(set) var widgets: [DesktopWidgetItem] = []

    private let settings: LunaNotchSettings
    private let powerGovernor: PowerGovernor
    private let shellRunner = WidgetShellRunner()
    private let locationBridge = WidgetLocationBridge()

    private var windows: [CGDirectDisplayID: (window: DesktopWidgetWindow, webView: WKWebView)] = [:]
    private var dirWatcher: DispatchSourceFileSystemObject?
    private var dirFD: Int32 = -1
    private var reloadDebounce: DispatchWorkItem?
    private var cancellables = Set<AnyCancellable>()

    init(settings: LunaNotchSettings = .shared, powerGovernor: PowerGovernor) {
        self.settings = settings
        self.powerGovernor = powerGovernor
        super.init()

        ensureWidgetsDirectoryAndStarter()
        scanWidgets()
        startDirectoryWatcher()
        bindPowerAndSettings()
        syncWindows()
    }

    deinit {
        shutdown()
    }

    func shutdown() {
        stopDirectoryWatcher()
        shellRunner.cancelAll()
        teardownAllWindows()
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Public Controls

    func reloadWidgets() {
        scanWidgets()
        syncWindows()
        if let url = URL(string: "\(WidgetSchemeHandler.scheme)://host/index.html") {
            for (_, pair) in windows {
                pair.webView.load(URLRequest(url: url))
            }
        }
    }

    func toggleWidget(_ id: String) {
        let next = !settings.isWidgetEnabled(id)
        settings.setWidgetEnabled(id, enabled: next)
        reloadWidgets()
    }

    func approveShellForWidget(_ id: String) {
        guard let widget = widgets.first(where: { $0.id == id }) else { return }
        settings.approveShell(widgetID: id, contentHash: widget.contentHash)
        reloadWidgets()
    }

    func revokeShellForWidget(_ id: String) {
        settings.revokeShell(widgetID: id)
        reloadWidgets()
    }

    func setScreenPlacement(_ placement: WidgetScreenPlacement, for widgetID: String) {
        settings.setScreenPlacement(placement, for: widgetID)
        reloadWidgets()
    }

    /// Push-refreshes a specific widget (or all widgets if `widgetID` is nil) without full WebView reload.
    func refreshWidget(id widgetID: String? = nil) {
        let arg = widgetID.map { jsonLiteral($0) } ?? "null"
        let js = "window.__lunaNotchRefreshWidget && window.__lunaNotchRefreshWidget(\(arg));"
        for (_, pair) in windows {
            pair.webView.evaluateJavaScript(js, completionHandler: nil)
        }
    }

    /// Opens WebKit's native Web Inspector for the main display's widget WebView (zero private C headers needed).
    func openDebugConsole() {
        let targetWebView: WKWebView? = {
            if let mainID = NSScreen.main?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
               let pair = windows[mainID] {
                return pair.webView
            }
            return windows.values.first?.webView
        }()
        guard let webView = targetWebView else { return }
        let inspectorSel = NSSelectorFromString("_inspector")
        if webView.responds(to: inspectorSel),
           let inspector = webView.perform(inspectorSel)?.takeUnretainedValue() as? NSObject {
            let showSel = NSSelectorFromString("show")
            let detachSel = NSSelectorFromString("detach")
            if inspector.responds(to: showSel) {
                NSApp.activate(ignoringOtherApps: true)
                inspector.perform(showSel)
                if inspector.responds(to: detachSel) {
                    inspector.perform(detachSel)
                }
            }
        }
    }

    func openWidgetsFolder() {
        ensureWidgetsDirectoryAndStarter()
        NSWorkspace.shared.open(settings.widgetsDirectoryURL)
    }

    // MARK: - Discovery

    private func ensureWidgetsDirectoryAndStarter() {
        let dir = settings.widgetsDirectoryURL
        let fm = FileManager.default
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let starterURL = dir.appendingPathComponent("LunaNotchClock.js")
            let starterCode = """
            // LunaNotch Starter Desktop Widget (Übersicht-compatible, zero shell commands, ultra-low power)
            export const refreshFrequency = 30000;

            export const className = `
              top: 64px;
              left: 40px;
              color: rgba(255, 255, 255, 0.92);
              text-shadow: 0 2px 16px rgba(0, 0, 0, 0.35);
            `;

            export const render = () => {
              const now = new Date();
              const time = now.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' });
              const date = now.toLocaleDateString([], { weekday: 'long', month: 'short', day: 'numeric' });
              return React.createElement('div', { style: { display: 'flex', flexDirection: 'column', gap: '2px' } },
                React.createElement('div', { style: { fontSize: '52px', fontWeight: '300', letterSpacing: '-1.5px', lineHeight: '1' } }, time),
                React.createElement('div', { style: { fontSize: '14px', fontWeight: '500', opacity: '0.75', letterSpacing: '0.4px' } }, date)
              );
            };
            """
            try? starterCode.write(to: starterURL, atomically: true, encoding: .utf8)
        }
    }

    private func scanWidgets() {
        let root = settings.widgetsDirectoryURL
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            widgets = []
            return
        }

        var discovered: [DesktopWidgetItem] = []

        for entry in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let isDir = (try? entry.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            let ext = entry.pathExtension.lowercased()

            var targetFile: URL?
            var kind: WidgetKind?

            if isDir && ext == "widget" {
                for candidate in ["index.js", "index.jsx", "index.html"] {
                    let cURL = entry.appendingPathComponent(candidate)
                    if fm.fileExists(atPath: cURL.path) {
                        targetFile = cURL
                        kind = candidate.hasSuffix(".html") ? .html : .uebersichtJS
                        break
                    }
                }
            } else if !isDir && (ext == "js" || ext == "jsx") {
                targetFile = entry
                kind = .uebersichtJS
            } else if !isDir && ext == "html" {
                targetFile = entry
                kind = .html
            }

            guard let fileURL = targetFile, let widgetKind = kind,
                  let data = try? Data(contentsOf: fileURL) else {
                continue
            }

            let relativePath = fileURL.path.replacingOccurrences(of: root.path + "/", with: "")
            let id = relativePath
            let name = entry.deletingPathExtension().lastPathComponent
            let hash = LunaNotchSettings.sha256Hex(of: data)
            let sourceText = String(data: data, encoding: .utf8) ?? ""
            let requestsShell = sourceText.contains("export const command")
                || sourceText.contains("export let command")
                || sourceText.contains("run(")

            discovered.append(DesktopWidgetItem(
                id: id,
                name: name,
                kind: widgetKind,
                entryFileURL: fileURL,
                relativeEntryPath: relativePath,
                contentHash: hash,
                requestsShell: requestsShell,
                isEnabled: settings.isWidgetEnabled(id),
                isShellApproved: settings.isShellApproved(widgetID: id, contentHash: hash)
            ))
        }

        if Thread.isMainThread {
            self.widgets = discovered
        } else {
            DispatchQueue.main.sync {
                self.widgets = discovered
            }
        }
    }

    // MARK: - Power & Settings Binding

    private func bindPowerAndSettings() {
        Publishers.CombineLatest4(
            powerGovernor.$isDisplayAsleep,
            powerGovernor.$isScreenLocked,
            powerGovernor.$isFullscreenAppActive,
            powerGovernor.$isLowPowerMode
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _, _, _, _ in
            self?.pushPowerStateToWebViews()
        }
        .store(in: &cancellables)

        powerGovernor.$isOnBattery
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.pushPowerStateToWebViews()
            }
            .store(in: &cancellables)

        Publishers.CombineLatest(
            settings.$enableDesktopWidgets,
            settings.$enableWidgetInteraction
        )
        .dropFirst()
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _, _ in
            self?.teardownAllWindows()
            self?.syncWindows()
        }
        .store(in: &cancellables)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleScreenChange),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
    }

    @objc private func handleScreenChange() {
        syncWindows()
    }

    private func pushPowerStateToWebViews() {
        let paused = powerGovernor.shouldPauseDesktopWidgets
        let mult = powerGovernor.widgetRefreshMultiplier

        if paused {
            shellRunner.cancelAll()
        }

        let js = """
        if (window.__lunaNotchPower) {
          window.__lunaNotchPower.setMultiplier(\(mult));
          window.__lunaNotchPower.setPaused(\(paused ? "true" : "false"));
        }
        """
        for (_, pair) in windows {
            pair.webView.evaluateJavaScript(js, completionHandler: nil)
        }
    }

    // MARK: - Lazy Window Management (0 MB WebKit when no web widgets are active)

    private func syncWindows() {
        let hasActiveWebWidgets = settings.enableDesktopWidgets && widgets.contains(where: { $0.isEnabled && $0.kind != .nativeClock })
        guard hasActiveWebWidgets else {
            teardownAllWindows()
            return
        }

        var activeDisplayIDs = Set<CGDirectDisplayID>()
        for screen in NSScreen.screens {
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else {
                continue
            }
            activeDisplayIDs.insert(id)

            if let existing = windows[id] {
                existing.window.setFrame(screen.frame, display: true)
            } else {
                let pair = createWindowForScreen(screen)
                windows[id] = pair
            }
        }

        for (id, pair) in windows where !activeDisplayIDs.contains(id) {
            cleanupHandlers(for: pair.webView)
            pair.window.close()
            windows.removeValue(forKey: id)
        }

        pushPowerStateToWebViews()
    }

    private func cleanupHandlers(for webView: WKWebView) {
        let ucc = webView.configuration.userContentController
        ucc.removeScriptMessageHandler(forName: "lunaNotchShell")
        ucc.removeScriptMessageHandler(forName: "lunaNotchInteraction")
        ucc.removeScriptMessageHandler(forName: "lunaNotchFetch")
        ucc.removeScriptMessageHandler(forName: "lunaNotchLocation")
    }

    private func createWindowForScreen(_ screen: NSScreen) -> (DesktopWidgetWindow, WKWebView) {
        let isMain = (screen == NSScreen.screens.first)
        let config = WKWebViewConfiguration()
        config.preferences.setValue(true, forKey: "developerExtrasEnabled")
        let schemeHandler = WidgetSchemeHandler(
            isMainScreen: isMain,
            widgetsDirectoryProvider: { [weak self] in self?.settings.widgetsDirectoryURL ?? LunaNotchSettings.defaultWidgetsDirectory },
            activeWidgetsProvider: { [weak self] in self?.widgets ?? [] },
            placementProvider: { [weak self] id in self?.settings.screenPlacement(for: id) ?? .allScreens }
        )
        config.setURLSchemeHandler(schemeHandler, forURLScheme: WidgetSchemeHandler.scheme)

        let ucc = WKUserContentController()
        ucc.add(self, name: "lunaNotchShell")
        ucc.add(self, name: "lunaNotchInteraction")
        ucc.add(self, name: "lunaNotchFetch")
        ucc.add(self, name: "lunaNotchLocation")
        config.userContentController = ucc

        let webView = WKWebView(frame: NSRect(origin: .zero, size: screen.frame.size), configuration: config)
        webView.autoresizingMask = [.width, .height]
        webView.setValue(false, forKey: "drawsBackground")
        webView.isInspectable = true

        let window = DesktopWidgetWindow(frame: screen.frame, interactive: settings.enableWidgetInteraction)
        window.contentView = webView
        window.orderFront(nil)

        if let url = URL(string: "\(WidgetSchemeHandler.scheme)://host/index.html") {
            webView.load(URLRequest(url: url))
        }

        return (window, webView)
    }

    private func teardownAllWindows() {
        for (_, pair) in windows {
            cleanupHandlers(for: pair.webView)
            pair.window.close()
        }
        windows.removeAll()
    }

    // MARK: - WKScriptMessageHandler (Shell, Hover, CORS-Free Fetch, CoreLocation)

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.name == "lunaNotchInteraction" {
            guard settings.enableWidgetInteraction,
                  let action = message.body as? String,
                  let win = message.webView?.window else { return }
            win.ignoresMouseEvents = (action != "enter")
            return
        }

        if message.name == "lunaNotchLocation" {
            guard let body = message.body as? [String: Any],
                  let callId = body["callId"] as? String,
                  let webView = message.webView else { return }
            locationBridge.requestCurrentPosition { [weak self, weak webView] payload, error in
                guard let self, let webView else { return }
                let idJSON = self.jsonLiteral(callId)
                let errJSON = error.map { self.jsonLiteral($0) } ?? "null"
                let payloadJSON: String
                if let payload, let data = try? JSONSerialization.data(withJSONObject: payload),
                   let str = String(data: data, encoding: .utf8) {
                    payloadJSON = str
                } else {
                    payloadJSON = "null"
                }
                webView.evaluateJavaScript("window.__lunaNotchLocationResolve(\(idJSON), \(payloadJSON), \(errJSON));", completionHandler: nil)
            }
            return
        }

        if message.name == "lunaNotchFetch" {
            guard let body = message.body as? [String: Any],
                  let callId = body["callId"] as? String,
                  let urlStr = body["url"] as? String,
                  let url = URL(string: urlStr),
                  let scheme = url.scheme?.lowercased(), (scheme == "https" || scheme == "http"),
                  let webView = message.webView else { return }

            var req = URLRequest(url: url)
            req.httpMethod = (body["method"] as? String) ?? "GET"
            req.httpShouldHandleCookies = false
            req.timeoutInterval = 10
            if let headers = body["headers"] as? [String: String] {
                for (k, v) in headers {
                    if k.lowercased() == "cookie" { continue }
                    req.setValue(v, forHTTPHeaderField: k)
                }
            }
            if let reqBody = body["body"] as? String, !reqBody.isEmpty {
                req.httpBody = Data(reqBody.utf8)
            }

            URLSession.shared.dataTask(with: req) { [weak self, weak webView] data, response, error in
                DispatchQueue.main.async {
                    guard let self, let webView else { return }
                    let idJSON = self.jsonLiteral(callId)
                    if let error {
                        webView.evaluateJavaScript("window.__lunaNotchFetchResolve(\(idJSON), 0, \"\", \(self.jsonLiteral(error.localizedDescription)));", completionHandler: nil)
                        return
                    }
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 200
                    let capped = (data ?? Data()).prefix(2_097_152) // 2 MB cap
                    let text = String(data: capped, encoding: .utf8) ?? ""
                    webView.evaluateJavaScript("window.__lunaNotchFetchResolve(\(idJSON), \(status), \(self.jsonLiteral(text)), null);", completionHandler: nil)
                }
            }.resume()
            return
        }

        if message.name == "lunaNotchShell" {
            guard let body = message.body as? [String: Any],
                  let callId = body["callId"] as? String,
                  let widgetId = body["widgetId"] as? String,
                  let command = body["command"] as? String,
                  let webView = message.webView else { return }

            // Refuse shell execution if paused for power savings
            guard !powerGovernor.shouldPauseDesktopWidgets else {
                resolveShellCall(in: webView, callId: callId, output: "", error: "Paused for power savings")
                return
            }

            // Enforce SHA-256 widget shell approval
            guard let widget = widgets.first(where: { $0.id == widgetId }),
                  settings.isShellApproved(widgetID: widget.id, contentHash: widget.contentHash) else {
                resolveShellCall(
                    in: webView,
                    callId: callId,
                    output: "",
                    error: "Shell access not approved. Open LunaNotch Settings → Widgets to approve \"\(widgetId)\"."
                )
                return
            }

            shellRunner.run(
                command: command,
                workingDirectory: settings.widgetsDirectoryURL,
                useLoginShell: settings.useLoginShellForWidgets
            ) { [weak self, weak webView] result in
                guard let self, let webView else { return }
                DispatchQueue.main.async {
                    self.resolveShellCall(in: webView, callId: callId, output: result.output, error: result.error)
                }
            }
        }
    }

    private func resolveShellCall(in webView: WKWebView, callId: String, output: String, error: String?) {
        let outJSON = jsonLiteral(output)
        let errJSON = error.map { jsonLiteral($0) } ?? "null"
        let idJSON = jsonLiteral(callId)
        webView.evaluateJavaScript("window.__lunaNotchShellResolve(\(idJSON), \(outJSON), \(errJSON));", completionHandler: nil)
    }

    private func jsonLiteral(_ value: String) -> String {
        if let data = try? JSONEncoder().encode(value),
           let str = String(data: data, encoding: .utf8) {
            return str
        }
        return "\"\""
    }

    // MARK: - Directory Watcher (Kernel DispatchSource, 0% Idle CPU)

    private func startDirectoryWatcher() {
        stopDirectoryWatcher()
        let path = settings.widgetsDirectoryURL.path
        dirFD = open(path, O_EVTONLY)
        guard dirFD >= 0 else { return }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: dirFD,
            eventMask: [.write, .delete, .rename, .extend],
            queue: DispatchQueue.global(qos: .utility)
        )
        source.setEventHandler { [weak self] in
            DispatchQueue.main.async {
                self?.reloadDebounce?.cancel()
                let work = DispatchWorkItem { [weak self] in
                    self?.reloadWidgets()
                }
                self?.reloadDebounce = work
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
            }
        }
        source.setCancelHandler { [weak self] in
            if let fd = self?.dirFD, fd >= 0 {
                close(fd)
                self?.dirFD = -1
            }
        }
        dirWatcher = source
        source.resume()
    }

    private func stopDirectoryWatcher() {
        reloadDebounce?.cancel()
        dirWatcher?.cancel()
        dirWatcher = nil
    }
}
