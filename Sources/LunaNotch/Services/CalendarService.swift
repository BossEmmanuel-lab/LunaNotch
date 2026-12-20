import Combine
import EventKit
import Foundation

struct LunaNotchCalendarEvent: Identifiable, Equatable {
    let id: String
    let title: String
    let startDate: Date
    let endDate: Date
    let isAllDay: Bool
    let calendarTitle: String
    let meetingURL: URL?

    var minutesUntilStart: Int {
        max(0, Int(ceil(startDate.timeIntervalSinceNow / 60.0)))
    }
}

struct LunaNotchReminderItem: Identifiable, Equatable {
    let id: String
    let title: String
    let dueDate: Date?
    let isCompleted: Bool
}

/// Pure event-driven Calendar & Reminders provider using EventKit (0% idle CPU).
/// Only requests permission and subscribes to `EKEventStoreChanged` when enabled in Settings.
final class CalendarService: ObservableObject {
    @Published private(set) var upcomingEvents: [LunaNotchCalendarEvent] = []
    @Published private(set) var todayReminders: [LunaNotchReminderItem] = []
    @Published private(set) var imminentMeeting: LunaNotchCalendarEvent?
    @Published private(set) var isAuthorized: Bool = false

    private let store = EKEventStore()
    private let settings: LunaNotchSettings
    private var cancellables = Set<AnyCancellable>()
    private var isObservingStore = false
    private var meetingAlertWorkItem: DispatchWorkItem?

    init(settings: LunaNotchSettings = .shared) {
        self.settings = settings
        settings.$enableCalendarInNotch
            .receive(on: DispatchQueue.main)
            .sink { [weak self] enabled in
                if enabled {
                    self?.activate()
                } else {
                    self?.deactivate()
                }
            }
            .store(in: &cancellables)
    }

    deinit {
        deactivate()
    }

    func activate() {
        let calStatus = EKEventStore.authorizationStatus(for: .event)
        if calStatus == .fullAccess {
            isAuthorized = true
            startObservingIfNeeded()
            refresh()
        } else if calStatus == .notDetermined {
            store.requestFullAccessToEvents { [weak self] granted, _ in
                DispatchQueue.main.async {
                    self?.isAuthorized = granted
                    if granted {
                        self?.startObservingIfNeeded()
                        self?.refresh()
                    }
                }
            }
            store.requestFullAccessToReminders { [weak self] _, _ in
                DispatchQueue.main.async { self?.refresh() }
            }
        }
    }

    func deactivate() {
        meetingAlertWorkItem?.cancel()
        meetingAlertWorkItem = nil
        if isObservingStore {
            NotificationCenter.default.removeObserver(self, name: .EKEventStoreChanged, object: store)
            NotificationCenter.default.removeObserver(self, name: .NSCalendarDayChanged, object: nil)
            isObservingStore = false
        }
        upcomingEvents = []
        todayReminders = []
        imminentMeeting = nil
    }

    func dismissImminentMeeting() {
        imminentMeeting = nil
    }

    func toggleReminderCompletion(id: String) {
        guard let item = store.calendarItem(withIdentifier: id) as? EKReminder else { return }
        item.isCompleted.toggle()
        try? store.save(item, commit: true)
        refresh()
    }

    private func startObservingIfNeeded() {
        guard !isObservingStore else { return }
        isObservingStore = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleStoreChanged),
            name: .EKEventStoreChanged,
            object: store
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleStoreChanged),
            name: .NSCalendarDayChanged,
            object: nil
        )
    }

    @objc private func handleStoreChanged() {
        refresh()
    }

    func refresh() {
        guard settings.enableCalendarInNotch, isAuthorized else { return }

        let now = Date()
        let endOfDay = Calendar.current.date(byAdding: .hour, value: 24, to: now) ?? now.addingTimeInterval(86400)
        let predicate = store.predicateForEvents(withStart: now, end: endOfDay, calendars: nil)
        let events = store.events(matching: predicate)
            .sorted { $0.startDate < $1.startDate }
            .prefix(5)
            .map { ev in
                LunaNotchCalendarEvent(
                    id: ev.eventIdentifier ?? UUID().uuidString,
                    title: ev.title ?? "Untitled",
                    startDate: ev.startDate,
                    endDate: ev.endDate,
                    isAllDay: ev.isAllDay,
                    calendarTitle: ev.calendar?.title ?? "",
                    meetingURL: Self.extractMeetingURL(from: ev)
                )
            }

        DispatchQueue.main.async {
            let arr = Array(events)
            self.upcomingEvents = arr
            self.scheduleImminentMeetingCheck(for: arr)
        }

        let remStatus = EKEventStore.authorizationStatus(for: .reminder)
        if remStatus == .fullAccess {
            let remPred = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: endOfDay, calendars: nil)
            store.fetchReminders(matching: remPred) { [weak self] reminders in
                let mapped = (reminders ?? []).prefix(4).map { r in
                    LunaNotchReminderItem(
                        id: r.calendarItemIdentifier,
                        title: r.title ?? "Reminder",
                        dueDate: r.dueDateComponents?.date,
                        isCompleted: r.isCompleted
                    )
                }
                DispatchQueue.main.async {
                    self?.todayReminders = Array(mapped)
                }
            }
        }
    }

    /// Zero-polling one-shot scheduler: wakes once 5 minutes before the next timed event.
    private func scheduleImminentMeetingCheck(for events: [LunaNotchCalendarEvent]) {
        meetingAlertWorkItem?.cancel()
        meetingAlertWorkItem = nil

        guard let next = events.first(where: { !$0.isAllDay && $0.endDate > Date() }) else {
            imminentMeeting = nil
            return
        }

        let leadTime = next.startDate.timeIntervalSinceNow
        if leadTime <= 300 && leadTime >= -120 {
            imminentMeeting = next
            // Auto-clear 2 minutes after start
            let clearDelay = max(15, leadTime + 120)
            let work = DispatchWorkItem { [weak self] in
                if self?.imminentMeeting?.id == next.id {
                    self?.imminentMeeting = nil
                }
            }
            meetingAlertWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + clearDelay, execute: work)
        } else if leadTime > 300 {
            imminentMeeting = nil
            let delay = leadTime - 300
            let work = DispatchWorkItem { [weak self] in
                self?.refresh()
            }
            meetingAlertWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        } else {
            imminentMeeting = nil
        }
    }

    private static func extractMeetingURL(from event: EKEvent) -> URL? {
        let meetingHosts = ["zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com", "webex.com", "whereby.com", "facetime.apple.com", "meet.jit.si"]
        if let u = event.url, let host = u.host?.lowercased(), meetingHosts.contains(where: { host.contains($0) }) {
            return u
        }
        let haystack = [event.location, event.notes].compactMap { $0 }.joined(separator: " ")
        guard !haystack.isEmpty,
              let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else {
            return event.url
        }
        let range = NSRange(haystack.startIndex..<haystack.endIndex, in: haystack)
        for match in detector.matches(in: haystack, options: [], range: range) {
            if let u = match.url, let host = u.host?.lowercased(),
               meetingHosts.contains(where: { host.contains($0) }) {
                return u
            }
        }
        return event.url
    }
}
