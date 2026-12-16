import Foundation
import Testing
@testable import EkibenCore

@Suite struct CalendarTests {
    let calendar = Calendar.current
    func at(_ hour: Int, _ minute: Int = 0, day: Int = 0) -> Date {
        let today = calendar.startOfDay(for: Date(timeIntervalSince1970: 1_797_400_000))
        return calendar.date(byAdding: DateComponents(day: day, hour: hour, minute: minute), to: today)!
    }

    @Test func eventsSayWhatIsOnNowAndWhatIsNext() {
        let now = at(10)
        let events = [
            CalendarSource.Event(title: "Earlier", start: at(8), end: at(9), allDay: false),
            CalendarSource.Event(title: "Standup", start: at(9, 45), end: at(10, 15), allDay: false),
            CalendarSource.Event(title: "Review", start: at(14), end: at(15), allDay: false),
            CalendarSource.Event(title: "Holiday", start: at(0), end: at(0, day: 1), allDay: true),
            CalendarSource.Event(title: "Planning", start: at(9, day: 1), end: at(10, day: 1), allDay: false),
        ]
        let out = CalendarSource.events(events, now: now)
        #expect(out.state == "Now: Standup")
        #expect(out.value == "2" && out.unit == "left today", "the event on now and the review")
        #expect(out.rows?.map(\.label) == ["Holiday", "Standup", "Review", "Planning"], "past events are gone, all-day first")
        #expect(out.rows?[0].value == "All day")
        #expect(out.rows?[1].value.hasPrefix("Until ") == true)
        #expect(out.rows?[3].value.contains(" ") == true, "tomorrow's event names its day")

        let soon = CalendarSource.events(events, now: at(13, 40))
        #expect(soon.state == "Next in 20 min" && soon.value == "1" && soon.pin?.hasPrefix("Review ") == true)
        let evening = CalendarSource.events(events, now: at(20))
        #expect(evening.value == nil, "no count of zero")
        #expect(evening.state?.hasPrefix("Next ") == true && evening.state?.contains(" at ") == false, "the next event is tomorrow's")
        #expect(CalendarSource.events(events, now: at(11)).state?.hasPrefix("Next at ") == true)
        #expect(CalendarSource.events([], now: now).state == "Nothing else today")
        #expect(CalendarSource.events([], now: now).status == .ok)
    }

    @Test func remindersPutOverdueFirstAndWarn() {
        let now = at(12)
        let reminders = [
            CalendarSource.Reminder(title: "Call back", due: at(17), timed: true),
            CalendarSource.Reminder(title: "Pay rent", due: at(0, day: -1), timed: false),
            CalendarSource.Reminder(title: "Water plants", due: at(0), timed: false),
            CalendarSource.Reminder(title: "Send report", due: at(9), timed: true),
        ]
        let out = CalendarSource.reminders(reminders, now: now)
        #expect(out.value == "4" && out.unit == "due")
        #expect(out.status == .warn && out.state == "2 overdue")
        #expect(out.rows?.map(\.label) == ["Pay rent", "Send report", "Water plants", "Call back"])
        #expect(out.rows?.prefix(2).allSatisfy { $0.value == "Overdue" && $0.status == .warn } == true)
        #expect(out.rows?[2].value == "Today")
        let none = CalendarSource.reminders([], now: now)
        #expect(none.value == nil && none.state == "Nothing due today" && none.status == .ok)
    }

    @Test func calendarWidgetsRoundTripStayPrivateAndExplainMistakes() throws {
        let json = #"{"id":"cal","title":"Calendar","source":{"type":"calendar","show":"reminders","calendars":["Home"]}}"#
        let widget = try JSONDecoder().decode(Widget.self, from: Data(json.utf8))
        #expect(widget.source == .calendar(show: .reminders, calendars: ["Home"]))
        #expect(!widget.sharedWithAgents, "calendar data is private by default")
        #expect(widget.problems().isEmpty)
        let again = try JSONDecoder().decode(Widget.self, from: JSONEncoder().encode(widget))
        #expect(again == widget)
        let plain = try JSONDecoder().decode(Widget.self, from: Data(#"{"id":"c","title":"C","source":{"type":"calendar"}}"#.utf8))
        #expect(plain.source == .calendar(show: .events, calendars: nil))
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode(Widget.self, from: Data(#"{"id":"c","title":"C","source":{"type":"calendar","show":"todos"}}"#.utf8))
        }
        var empty = plain; empty.source = .calendar(show: .events, calendars: [])
        #expect(!empty.problems().isEmpty)
        let preset = try #require(Preset.all.first { $0.id == "reminders" })
        #expect(try preset.make(["lists": "Home, Work"]).source == .calendar(show: .reminders, calendars: ["Home", "Work"]))
        #expect(try preset.make([:]).source == .calendar(show: .reminders, calendars: nil))
    }

    @Test func withoutTheUsageTextItSaysSoInsteadOfAsking() async {
        // Tests run without Ekiben.app's Info.plist, so macOS must never be asked from here.
        let out = await CalendarSource().output(.events, calendars: nil)
        #expect(out.state == "Unavailable" && out.status == .muted)
    }

    @Test func noAccessIsNotReportedAsARead() {
        let widget = Widget(id: "cal", title: "Calendar", source: .calendar(show: .events, calendars: nil))
        let denied = Sample.output(CalendarSource.noAccess("Calendars"))
        let report = RunReport(widget: widget, startedAt: Date(), sample: denied, approval: .notRequired)
        #expect(report.outcome == .noAccess && report.message?.contains("System Settings") == true)
        let read = RunReport(widget: widget, startedAt: Date(), sample: .output(CalendarSource.notAsked("Calendars")), approval: .notRequired)
        #expect(read.outcome == .success)
    }

    @Test func noAccessNeverCountsAsGoodData() {
        let widget = Widget(id: "cal", title: "Calendar", source: .calendar(show: .events, calendars: nil))
        func run(_ output: Output) -> SamplingRun {
            let sample = Sample.output(output)
            return SamplingRun(sample: sample, report: RunReport(widget: widget, startedAt: Date(), sample: sample, approval: .notRequired))
        }
        let denied = run(CalendarSource.noAccess("Calendars"))
        let earlier = Date(timeIntervalSince1970: 1_797_400_000)

        // Denied before any read: no good data and no read time, and no failure backoff.
        var fresh = Engine.State()
        fresh.record(denied, for: "cal", readAt: Date())
        #expect(fresh.lastGood["cal"] == nil && fresh.lastSuccess["cal"] == nil && fresh.failures["cal"] == nil)
        #expect(fresh.reports["cal"]?.outcome == .noAccess)

        // Denied after a good read: the earlier data and its time stay.
        var read = Engine.State()
        let good = CalendarSource.events([], now: earlier)
        read.record(run(good), for: "cal", readAt: earlier)
        read.record(denied, for: "cal", readAt: Date())
        #expect(read.lastGood["cal"] == good && read.lastSuccess["cal"] == earlier)
    }
}
