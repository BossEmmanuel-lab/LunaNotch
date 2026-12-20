import AppKit
import Foundation

/// Ultra-low-power Focus / Pomodoro Timer for the notch.
/// 0% idle CPU when stopped; ticks strictly at 1 Hz (with 0.2s tolerance) only while running.
final class FocusTimerService: ObservableObject {
    @Published private(set) var remainingSeconds: Int = 25 * 60
    @Published private(set) var totalSeconds: Int = 25 * 60
    @Published private(set) var isRunning: Bool = false
    @Published private(set) var isCompleted: Bool = false

    private var endDate: Date?
    private var timer: Timer?

    var formattedRemaining: String {
        let mins = remainingSeconds / 60
        let secs = remainingSeconds % 60
        return String(format: "%02d:%02d", mins, secs)
    }

    var progress: Double {
        guard totalSeconds > 0 else { return 0 }
        return 1.0 - (Double(remainingSeconds) / Double(totalSeconds))
    }

    func selectPreset(minutes: Int) {
        stopTimer()
        let secs = max(60, minutes * 60)
        totalSeconds = secs
        remainingSeconds = secs
        isCompleted = false
    }

    func startOrPause() {
        if isRunning {
            pause()
        } else {
            start()
        }
    }

    func start() {
        if remainingSeconds <= 0 {
            remainingSeconds = totalSeconds
        }
        isCompleted = false
        isRunning = true
        endDate = Date().addingTimeInterval(TimeInterval(remainingSeconds))
        scheduleTimer()
    }

    func pause() {
        updateRemaining()
        stopTimer()
        isRunning = false
    }

    func reset() {
        stopTimer()
        isRunning = false
        isCompleted = false
        remainingSeconds = totalSeconds
    }

    private func scheduleTimer() {
        timer?.invalidate()
        let t = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.tick()
        }
        t.tolerance = 0.2
        timer = t
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
        endDate = nil
    }

    private func tick() {
        updateRemaining()
        if remainingSeconds <= 0 {
            stopTimer()
            isRunning = false
            isCompleted = true
            NSSound(named: NSSound.Name("Glass"))?.play()
        }
    }

    private func updateRemaining() {
        guard let endDate else { return }
        remainingSeconds = max(0, Int(ceil(endDate.timeIntervalSinceNow)))
    }
}
