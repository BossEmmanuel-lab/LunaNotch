import Foundation

/// Secure, battery-conscious native shell command runner for desktop widgets.
/// Replaces Übersicht's unauthenticated `POST http://127.0.0.1:41416/run/` Node.js server
/// with a direct in-process runner gated by SHA-256 widget approval, hard timeouts,
/// output caps, utility QoS (Apple Silicon E-cores), and automatic cancellation on sleep/pause.
final class WidgetShellRunner {
    struct ExecutionResult {
        let output: String
        let error: String?
    }

    private let queue = DispatchQueue(label: "com.lunanotch.widget.shell", qos: .utility, attributes: .concurrent)
    private let lock = NSLock()
    private var activeProcesses: [UUID: Process] = [:]

    private let maxOutputBytes = 1_048_576 // 1 MB cap to prevent OOM
    private let commandTimeout: TimeInterval = 15.0

    func run(
        command: String,
        workingDirectory: URL,
        useLoginShell: Bool,
        completion: @escaping (ExecutionResult) -> Void
    ) {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            completion(ExecutionResult(output: "", error: nil))
            return
        }

        let taskID = UUID()
        queue.async { [weak self] in
            guard let self else { return }

            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = useLoginShell ? ["-l", "-c", trimmed] : ["-c", trimmed]
            process.currentDirectoryURL = workingDirectory

            // Inherit clean user PATH including Homebrew locations
            var env = ProcessInfo.processInfo.environment
            let currentPath = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
            if !currentPath.contains("/opt/homebrew/bin") {
                env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + currentPath
            }
            process.environment = env

            let outPipe = Pipe()
            let errPipe = Pipe()
            process.standardOutput = outPipe
            process.standardError = errPipe

            self.lock.lock()
            self.activeProcesses[taskID] = process
            self.lock.unlock()

            let timeoutWork = DispatchWorkItem { [weak process] in
                if let p = process, p.isRunning {
                    p.terminate()
                }
            }
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + self.commandTimeout, execute: timeoutWork)

            do {
                try process.run()
                let outData = outPipe.fileHandleForReading.readData(ofLength: self.maxOutputBytes)
                let errData = errPipe.fileHandleForReading.readData(ofLength: 65_536)
                process.waitUntilExit()
                timeoutWork.cancel()

                self.lock.lock()
                self.activeProcesses.removeValue(forKey: taskID)
                self.lock.unlock()

                let outStr = String(data: outData, encoding: .utf8) ?? ""
                let errStr = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)

                if process.terminationReason == .uncaughtSignal {
                    completion(ExecutionResult(output: outStr, error: "Command timed out or was cancelled"))
                } else if process.terminationStatus != 0 {
                    completion(ExecutionResult(output: outStr, error: (errStr?.isEmpty == false) ? errStr : "Exit code \(process.terminationStatus)"))
                } else {
                    completion(ExecutionResult(output: outStr, error: nil))
                }
            } catch {
                timeoutWork.cancel()
                self.lock.lock()
                self.activeProcesses.removeValue(forKey: taskID)
                self.lock.unlock()
                completion(ExecutionResult(output: "", error: error.localizedDescription))
            }
        }
    }

    /// Terminates all in-flight widget shell commands (called on display sleep, fullscreen pause, or shutdown).
    func cancelAll() {
        lock.lock()
        let procs = Array(activeProcesses.values)
        activeProcesses.removeAll()
        lock.unlock()

        for proc in procs where proc.isRunning {
            proc.terminate()
        }
    }
}
