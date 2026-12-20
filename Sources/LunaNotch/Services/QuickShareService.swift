import AppKit
import Combine
import Darwin
import Foundation

struct QuickShareDevice: Identifiable, Equatable {
    let id: String
    let name: String
    let ip: String
    let port: String
    let deviceType: String

    var address: String { "\(ip):\(port)" }

    var iconName: String {
        switch deviceType.lowercased() {
        case "phone": return "iphone"
        case "tablet": return "ipad"
        case "laptop": return "laptopcomputer"
        default: return "smartphone"
        }
    }
}

struct QuickShareTransfer: Identifiable, Equatable {
    let id: String
    let isInbound: Bool
    let state: String
    let sender: String
    let pin: String
    let files: [String]
    let text: String
    let totalBytes: UInt64
    let ackBytes: UInt64
    let destination: String

    var progress: Double {
        guard totalBytes > 0 else { return 0 }
        return min(max(Double(ackBytes) / Double(totalBytes), 0), 1)
    }

    var isWaitingConsent: Bool { state == "WaitingForUserConsent" }
    var isActiveTransfer: Bool { state == "ReceivingFiles" || state == "SendingFiles" }
    var isFinished: Bool { state == "Finished" }
    var isTerminal: Bool {
        state == "Finished" || state == "Rejected" || state == "Cancelled" || state == "Disconnected"
    }

    var summaryLabel: String {
        if !files.isEmpty {
            return files.count == 1 ? files[0] : "\(files.count) files"
        }
        if !text.isEmpty {
            return String(text.prefix(40))
        }
        return "Incoming transfer"
    }
}

/// Battery-conscious Swift bridge to the bundled `lunanotch-quickshare` Rust engine (rqs_lib).
/// - Zero CPU & zero RAM when `settings.enableQuickShare == false` (helper process is not spawned)
/// - Communicates strictly over private stdin/stdout JSON-Lines (zero localhost IPC ports)
/// - Automatically sets visibility to Invisible and stops discovery when display sleeps or screen locks
final class QuickShareService: NSObject, ObservableObject, NetServiceBrowserDelegate, NetServiceDelegate {
    @Published private(set) var isRunning: Bool = false
    @Published private(set) var isVisible: Bool = true
    @Published private(set) var isScanning: Bool = false
    @Published private(set) var discoveredDevices: [QuickShareDevice] = []
    @Published private(set) var activeTransfer: QuickShareTransfer?
    @Published private(set) var statusMessage: String?

    private let settings: LunaNotchSettings
    private let powerGovernor: PowerGovernor
    private let ioQueue = DispatchQueue(label: "com.lunanotch.quickshare.io", qos: .utility)

    private var process: Process?
    private var stdinPipe: Pipe?
    private var readBuffer = Data()
    private var dismissWorkItem: DispatchWorkItem?
    private var cancellables = Set<AnyCancellable>()

    // Native macOS Bonjour browser (bypasses macOS Firewall UDP 5353 blocks via mDNSResponder)
    private var bonjourBrowser: NetServiceBrowser?
    private var resolvingServices: [NetService] = []
    private var serviceNameToID: [String: String] = [:]

    private var helperBinaryURL: URL? {
        if let resURL = Bundle.main.resourceURL?.appendingPathComponent("lunanotch-quickshare"),
           FileManager.default.isExecutableFile(atPath: resURL.path) {
            return resURL
        }
        // Development fallback when running via `swift run` from the repo root
        let devURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("QuickShareHelper/target/release/lunanotch-quickshare")
        if FileManager.default.isExecutableFile(atPath: devURL.path) {
            return devURL
        }
        return nil
    }

    var isHelperAvailable: Bool { helperBinaryURL != nil }

    init(settings: LunaNotchSettings = .shared, powerGovernor: PowerGovernor) {
        self.settings = settings
        self.powerGovernor = powerGovernor
        super.init()

        settings.$enableQuickShare
            .receive(on: DispatchQueue.main)
            .sink { [weak self] enabled in
                if enabled {
                    self?.startHelper()
                } else {
                    self?.stopHelper()
                }
            }
            .store(in: &cancellables)

        Publishers.CombineLatest(
            powerGovernor.$isDisplayAsleep,
            powerGovernor.$isScreenLocked
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] asleep, locked in
            guard let self, self.isRunning else { return }
            if asleep || locked {
                self.stopDiscovery()
                self.sendJSON(["cmd": "visibility", "visible": false])
            } else if self.isVisible {
                self.sendJSON(["cmd": "visibility", "visible": true])
            }
        }
        .store(in: &cancellables)
    }

    deinit {
        stopHelper()
    }

    // MARK: - Lifecycle

    func startHelper() {
        guard process == nil else { return }
        guard let binary = helperBinaryURL else {
            statusMessage = "Quick Share helper not bundled"
            return
        }

        let proc = Process()
        proc.executableURL = binary
        var env = ProcessInfo.processInfo.environment
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first?.path
            ?? (NSHomeDirectory() + "/Downloads")
        env["LUNANOTCH_QS_DOWNLOAD_DIR"] = downloads
        proc.environment = env

        let inPipe = Pipe()
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        readBuffer.removeAll(keepingCapacity: true)
        outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            self?.ioQueue.async {
                self?.consumeChunk(chunk)
            }
        }

        proc.terminationHandler = { [weak self] _ in
            outPipe.fileHandleForReading.readabilityHandler = nil
            DispatchQueue.main.async {
                self?.process = nil
                self?.stdinPipe = nil
                self?.isRunning = false
                self?.isScanning = false
            }
        }

        do {
            try proc.run()
            self.process = proc
            self.stdinPipe = inPipe
            self.isRunning = true
            self.statusMessage = nil
        } catch {
            self.statusMessage = "Failed to start Quick Share: \(error.localizedDescription)"
        }
    }

    func stopHelper() {
        dismissWorkItem?.cancel()
        if process != nil {
            sendJSON(["cmd": "quit"])
        }
        if let proc = process, proc.isRunning {
            proc.terminate()
        }
        process = nil
        stdinPipe = nil
        isRunning = false
        isScanning = false
        discoveredDevices.removeAll()
        activeTransfer = nil
    }

    // MARK: - Public Actions

    func setVisible(_ visible: Bool) {
        isVisible = visible
        sendJSON(["cmd": "visibility", "visible": visible])
    }

    func startDiscovery() {
        if !isRunning { startHelper() }
        guard isRunning else { return }
        isScanning = true
        sendJSON(["cmd": "start_discovery"])
        startBonjourBrowser()
    }

    func stopDiscovery() {
        stopBonjourBrowser()
        guard isScanning else { return }
        isScanning = false
        sendJSON(["cmd": "stop_discovery"])
    }

    // MARK: - Native macOS Bonjour Discovery (mDNSResponder — Immune to UDP 5353 Firewall Blocks)

    private func startBonjourBrowser() {
        stopBonjourBrowser()
        let browser = NetServiceBrowser()
        browser.delegate = self
        browser.searchForServices(ofType: "_FC9F5ED42C8A._tcp.", inDomain: "local.")
        bonjourBrowser = browser
    }

    private func stopBonjourBrowser() {
        bonjourBrowser?.stop()
        bonjourBrowser?.delegate = nil
        bonjourBrowser = nil
        for svc in resolvingServices {
            svc.stop()
            svc.delegate = nil
        }
        resolvingServices.removeAll()
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        service.delegate = self
        resolvingServices.append(service)
        service.resolve(withTimeout: 5.0)
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
        if let id = serviceNameToID.removeValue(forKey: service.name) {
            DispatchQueue.main.async {
                self.discoveredDevices.removeAll { $0.id == id }
            }
        }
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        let port = sender.port
        guard port > 0 else { return }

        let txtDict: [String: Data] = sender.txtRecordData().map { NetService.dictionary(fromTXTRecord: $0) } ?? [:]

        // Extract IPv4 from resolved sockaddr or TXT IPv4 field
        var ip: String? = extractIPv4(from: sender.addresses)
        if ip == nil, let ipData = txtDict["IPv4"], let ipStr = String(data: ipData, encoding: .utf8), !ipStr.isEmpty {
            ip = ipStr
        }
        guard let resolvedIP = ip, !Self.localIPv4Addresses().contains(resolvedIP) else {
            return // Skip our own MacBook
        }

        let endpointID = Self.parseEndpointID(fromInstanceName: sender.name)
        let (parsedName, parsedType) = Self.parseTXTRecord(txtDict["n"])
        let fallbackHost = (sender.hostName ?? "")
            .replacingOccurrences(of: ".local.", with: "")
            .replacingOccurrences(of: ".local", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        let displayName = parsedName ?? (fallbackHost.isEmpty ? "Android Device" : fallbackHost)

        let dev = QuickShareDevice(
            id: endpointID,
            name: displayName,
            ip: resolvedIP,
            port: String(port),
            deviceType: parsedType
        )

        serviceNameToID[sender.name] = endpointID
        DispatchQueue.main.async {
            if let idx = self.discoveredDevices.firstIndex(where: { $0.id == dev.id || $0.ip == dev.ip }) {
                self.discoveredDevices[idx] = dev
            } else {
                self.discoveredDevices.append(dev)
            }
        }
    }

    private func extractIPv4(from addresses: [Data]?) -> String? {
        guard let addresses else { return nil }
        for data in addresses {
            var ipStr: String?
            data.withUnsafeBytes { raw in
                guard let base = raw.baseAddress, data.count >= MemoryLayout<sockaddr_in>.size else { return }
                let sa = base.assumingMemoryBound(to: sockaddr.self).pointee
                if sa.sa_family == sa_family_t(AF_INET) {
                    var addr = base.assumingMemoryBound(to: sockaddr_in.self).pointee.sin_addr
                    var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                    if inet_ntop(AF_INET, &addr, &buf, socklen_t(INET_ADDRSTRLEN)) != nil {
                        ipStr = String(cString: buf)
                    }
                }
            }
            if let ipStr, !ipStr.hasPrefix("127.") {
                return ipStr
            }
        }
        return nil
    }

    private static func base64URLDecode(_ input: String) -> Data? {
        var b64 = input.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        let rem = b64.count % 4
        if rem > 0 { b64 += String(repeating: "=", count: 4 - rem) }
        return Data(base64Encoded: b64)
    }

    private static func parseEndpointID(fromInstanceName name: String) -> String {
        if let raw = base64URLDecode(name), raw.count >= 5,
           let idStr = String(data: raw.subdata(in: 1..<5), encoding: .utf8),
           !idStr.isEmpty {
            return idStr
        }
        return String(name.prefix(8))
    }

    private static func parseTXTRecord(_ nData: Data?) -> (name: String?, deviceType: String) {
        guard let nData, let b64 = String(data: nData, encoding: .utf8),
              let raw = base64URLDecode(b64), !raw.isEmpty else {
            return (nil, "Phone")
        }
        let typeBits = (raw[0] >> 1) & 0x07
        let deviceType: String
        switch typeBits {
        case 1: deviceType = "Phone"
        case 2: deviceType = "Tablet"
        case 3: deviceType = "Laptop"
        default: deviceType = "Phone"
        }
        // Plaintext Nearby Share v1 name sits at byte 17 (length) + bytes 18..<(18+len)
        if raw.count > 18 {
            let len = Int(raw[17])
            if len > 0 && raw.count >= 18 + len,
               let name = String(data: raw.subdata(in: 18..<(18 + len)), encoding: .utf8),
               !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return (name, deviceType)
            }
        }
        return (nil, deviceType)
    }

    private static func localIPv4Addresses() -> Set<String> {
        var result = Set<String>()
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return result }
        defer { freeifaddrs(ifaddr) }
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let cur = ptr {
            if let sa = cur.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) {
                var addr = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
                var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                if inet_ntop(AF_INET, &addr, &buf, socklen_t(INET_ADDRSTRLEN)) != nil {
                    result.insert(String(cString: buf))
                }
            }
            ptr = cur.pointee.ifa_next
        }
        return result
    }

    func acceptTransfer(_ transfer: QuickShareTransfer) {
        sendJSON(["cmd": "accept", "id": transfer.id])
    }

    func declineTransfer(_ transfer: QuickShareTransfer) {
        sendJSON(["cmd": "reject", "id": transfer.id])
        activeTransfer = nil
    }

    func cancelTransfer(_ transfer: QuickShareTransfer) {
        sendJSON(["cmd": "cancel", "id": transfer.id])
        activeTransfer = nil
    }

    func sendFiles(_ urls: [URL], to device: QuickShareDevice) {
        let paths = urls.map { $0.standardizedFileURL.path }
        guard !paths.isEmpty else { return }
        if !isRunning { startHelper() }
        sendJSON([
            "cmd": "send",
            "id": device.id,
            "name": device.name,
            "addr": device.address,
            "files": paths
        ])
    }

    func pickAndSendFiles(to device: QuickShareDevice) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Quick Share to \(device.name)"
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK {
            sendFiles(panel.urls, to: device)
        }
    }

    // MARK: - JSON-Lines Protocol

    private func sendJSON(_ dict: [String: Any]) {
        guard let pipe = stdinPipe,
              var data = try? JSONSerialization.data(withJSONObject: dict) else { return }
        data.append(0x0A)
        ioQueue.async {
            try? pipe.fileHandleForWriting.write(contentsOf: data)
        }
    }

    private func consumeChunk(_ chunk: Data) {
        readBuffer.append(chunk)
        let nl = Data([0x0A])
        while let range = readBuffer.range(of: nl) {
            let lineData = readBuffer.subdata(in: 0..<range.lowerBound)
            readBuffer.removeSubrange(0..<range.upperBound)
            guard !lineData.isEmpty else { continue }
            handleEventLine(lineData)
        }
    }

    private func handleEventLine(_ data: Data) {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let event = obj["event"] as? String else { return }

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            switch event {
            case "ready":
                self.isRunning = true
                self.statusMessage = nil

            case "error":
                self.statusMessage = obj["message"] as? String

            case "endpoint":
                let id = obj["id"] as? String ?? ""
                let present = obj["present"] as? Bool ?? true
                guard !id.isEmpty else { return }
                if !present {
                    self.discoveredDevices.removeAll { $0.id == id }
                    return
                }
                let dev = QuickShareDevice(
                    id: id,
                    name: obj["name"] as? String ?? "Android Device",
                    ip: obj["ip"] as? String ?? "",
                    port: obj["port"] as? String ?? "",
                    deviceType: obj["device_type"] as? String ?? "Phone"
                )
                guard !dev.ip.isEmpty, !dev.port.isEmpty else { return }
                if let idx = self.discoveredDevices.firstIndex(where: { $0.id == id }) {
                    self.discoveredDevices[idx] = dev
                } else {
                    self.discoveredDevices.append(dev)
                }

            case "transfer":
                let transfer = QuickShareTransfer(
                    id: obj["id"] as? String ?? UUID().uuidString,
                    isInbound: (obj["rtype"] as? String ?? "Inbound") == "Inbound",
                    state: obj["state"] as? String ?? "Initial",
                    sender: obj["sender"] as? String ?? "Nearby Device",
                    pin: obj["pin"] as? String ?? "",
                    files: obj["files"] as? [String] ?? [],
                    text: obj["text"] as? String ?? "",
                    totalBytes: (obj["total_bytes"] as? NSNumber)?.uint64Value ?? 0,
                    ackBytes: (obj["ack_bytes"] as? NSNumber)?.uint64Value ?? 0,
                    destination: obj["destination"] as? String ?? ""
                )
                // Only surface meaningful user-facing states in the Dynamic Island
                if transfer.isWaitingConsent || transfer.isActiveTransfer || transfer.isFinished || transfer.state == "Rejected" || transfer.state == "Cancelled" {
                    self.dismissWorkItem?.cancel()
                    self.activeTransfer = transfer
                    if transfer.isTerminal {
                        let work = DispatchWorkItem { [weak self] in
                            if self?.activeTransfer?.id == transfer.id {
                                self?.activeTransfer = nil
                            }
                        }
                        self.dismissWorkItem = work
                        DispatchQueue.main.asyncAfter(deadline: .now() + 3.2, execute: work)
                    }
                }

            default:
                break
            }
        }
    }
}
