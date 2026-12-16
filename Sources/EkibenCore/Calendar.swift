import EventKit
import Foundation

/// What a calendar widget shows: the next events, or the reminders due today.
public enum CalendarShow: String, Sendable, CaseIterable {
    case events, reminders
}

/// Upcoming events and due reminders, read with EventKit after macOS asks the user once. No script, nothing sent.
/// Calendar data is private: these widgets are not shared with agents unless the owner turns that on.
public actor CalendarSource {
    public struct Event: Sendable, Equatable {
        public var title: String, start: Date, end: Date, allDay: Bool
        public init(title: String, start: Date, end: Date, allDay: Bool) {
            (self.title, self.start, self.end, self.allDay) = (title, start, end, allDay)
        }
    }

    public struct Reminder: Sendable, Equatable {
        /// `timed` is false for a reminder due on a day without a time.
        public var title: String, due: Date, timed: Bool
        public init(title: String, due: Date, timed: Bool) { (self.title, self.due, self.timed) = (title, due, timed) }
    }

    private let store = EKEventStore()
    /// The last permission request. Requests wait for it: two prompts at once stack, and a click meant for one
    /// answers the other.
    private var asking: Task<Bool, Never>?

    public init() {}

    /// The state of a card that has no access; diagnostics tell it apart from a successful read.
    public static let noAccessState = "No access"

    /// `asks` false (a preview while choosing a template) never brings up the macOS prompt: it asks on Add.
    public func output(_ show: CalendarShow, calendars names: [String]?, now: Date = Date(), asks: Bool = true) async -> Output {
        let type: EKEntityType = show == .events ? .event : .reminder
        let place = show == .events ? "Calendars" : "Reminders"
        // Without the usage description (swift run, tests) macOS would end the process instead of asking.
        let key = show == .events ? "NSCalendarsFullAccessUsageDescription" : "NSRemindersFullAccessUsageDescription"
        guard Bundle.main.object(forInfoDictionaryKey: key) != nil else {
            return Self.unavailable("Run Ekiben.app to read \(place)")
        }
        switch EKEventStore.authorizationStatus(for: type) {
        case .fullAccess: break
        case .notDetermined:
            guard asks else { return Self.notAsked(place) }
            guard await ask(type) else { return Self.noAccess(place) }
        case .writeOnly: return Self.noAccess(place, writeOnly: true)
        default: return Self.noAccess(place)
        }
        let all = store.calendars(for: type)
        let chosen = names.map { names in all.filter { names.contains($0.title) } } ?? all
        if let names, chosen.isEmpty {
            return Self.unavailable("No \(show == .events ? "calendar" : "list") named \(names.joined(separator: ", "))")
        }
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        switch show {
        case .events:
            let end = calendar.date(byAdding: .day, value: 2, to: today)!
            let predicate = store.predicateForEvents(withStart: today, end: end, calendars: chosen)
            let events = store.events(matching: predicate).map {
                Event(title: $0.title ?? "", start: $0.startDate, end: $0.endDate, allDay: $0.isAllDay)
            }
            return Self.events(events, now: now)
        case .reminders:
            let end = calendar.date(byAdding: .day, value: 1, to: today)!
            let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: end, calendars: chosen)
            let reminders: [Reminder] = await withCheckedContinuation { done in
                store.fetchReminders(matching: predicate) { found in
                    done.resume(returning: (found ?? []).compactMap { item in
                        guard let parts = item.dueDateComponents, let due = calendar.date(from: parts) else { return nil }
                        return Reminder(title: item.title ?? "", due: due, timed: parts.hour != nil)
                    })
                }
            }
            return Self.reminders(reminders, now: now)
        }
    }

    private func ask(_ type: EKEntityType) async -> Bool {
        let previous = asking
        let request = Task {
            _ = await previous?.value
            if EKEventStore.authorizationStatus(for: type) == .notDetermined {
                _ = try? await (type == .event ? store.requestFullAccessToEvents() : store.requestFullAccessToReminders())
                store.reset()
            }
            return EKEventStore.authorizationStatus(for: type) == .fullAccess
        }
        asking = request
        return await request.value
    }

    static func unavailable(_ why: String) -> Output {
        var out = Output(); out.status = .muted; out.state = "Unavailable"; out.subtitle = why; return out
    }

    static func notAsked(_ place: String) -> Output {
        var out = Output(); out.status = .muted; out.state = "Asks when added"
        out.subtitle = "macOS asks once for access to \(place). Ekiben reads it on this Mac only."
        return out
    }

    static func noAccess(_ place: String, writeOnly: Bool = false) -> Output {
        var out = Output(); out.status = .warn; out.state = noAccessState
        out.subtitle = writeOnly
            ? "Ekiben may only add events. Choose Full Access in System Settings › Privacy & Security › \(place)"
            : "Allow Ekiben in System Settings › Privacy & Security › \(place)"
        return out
    }

    /// What is on now, what is next, and the rest of today and tomorrow.
    public static func events(_ events: [Event], now: Date, calendar: Calendar = .current) -> Output {
        let ahead = events.filter { $0.end > now }.sorted { ($0.allDay ? 0 : 1, $0.start) < ($1.allDay ? 0 : 1, $1.start) }
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))!
        let timed = ahead.filter { !$0.allDay }
        let current = timed.first { $0.start <= now }
        let next = timed.first { $0.start > now }
        let leftToday = timed.filter { $0.start < tomorrow }.count
        var out = Output()
        out.status = .ok
        if leftToday > 0 { out.value = String(leftToday); out.unit = "left today" }
        if let current {
            out.state = "Now: \(current.title)"
            out.pin = current.title
        } else if let next {
            let minutes = Int(next.start.timeIntervalSince(now) / 60)
            // Short enough for a half card; the title is in the rows and the pin.
            out.state = minutes < 60 && next.start < tomorrow
                ? "Next in \(max(minutes, 1)) min"
                : "Next " + (next.start < tomorrow ? "at " : "") + time(next.start, now: now, calendar: calendar)
            out.pin = "\(next.title) \(time(next.start, now: now, calendar: calendar))"
        } else {
            out.state = "Nothing else today"
        }
        let rows = ahead.prefix(6).map { event -> Row in
            if event.allDay { return Row(label: event.title, value: event.start < tomorrow ? "All day" : "Tomorrow") }
            if event.start <= now { return Row(label: event.title, value: "Until " + time(event.end, now: now, calendar: calendar)) }
            return Row(label: event.title, value: time(event.start, now: now, calendar: calendar))
        }
        if !rows.isEmpty { out.rows = Array(rows) }
        return out
    }

    /// Reminders due today, overdue ones first and marked.
    public static func reminders(_ reminders: [Reminder], now: Date, calendar: Calendar = .current) -> Output {
        let today = calendar.startOfDay(for: now)
        func overdue(_ r: Reminder) -> Bool { r.timed ? r.due < now : r.due < today }
        let sorted = reminders.sorted { (overdue($0) ? 0 : 1, $0.due) < (overdue($1) ? 0 : 1, $1.due) }
        let late = sorted.filter(overdue).count
        var out = Output()
        out.status = late > 0 ? .warn : .ok
        if sorted.isEmpty { out.state = "Nothing due today"; return out }
        out.value = String(sorted.count); out.unit = "due"
        if late > 0 { out.state = "\(late) overdue" }
        out.rows = sorted.prefix(6).map { r in
            if overdue(r) { return Row(label: r.title, value: "Overdue", status: .warn) }
            return Row(label: r.title, value: r.timed ? time(r.due, now: now, calendar: calendar) : "Today")
        }
        return out
    }

    /// "14:30" today, "Tue 09:00" on another day, in the user's own clock style.
    static func time(_ date: Date, now: Date, calendar: Calendar) -> String {
        let clock = date.formatted(.dateTime.hour().minute())
        return calendar.isDate(date, inSameDayAs: now) ? clock : date.formatted(.dateTime.weekday(.abbreviated)) + " " + clock
    }
}
