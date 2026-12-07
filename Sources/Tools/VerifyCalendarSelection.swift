import Foundation

@main
struct VerifyCalendarSelection {
    static func main() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        func local(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
            calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
        }
        let now = local(2026, 12, 7, 8, 30)
        func event(_ id: String, _ title: String, _ start: Date, _ end: Date, allDay: Bool = false) -> NightCalendarEvent {
            NightCalendarEvent(id: id, title: title, start: start, end: end, isAllDay: allDay)
        }
        func select(_ values: [NightCalendarEvent], at date: Date? = nil, limit: Int = 5) -> [NightCalendarEvent] {
            NightCalendarEvent.upcoming(values, at: date ?? now, calendar: calendar, limit: limit)
        }
        var checks = 0
        func require(_ value: @autoclosure () -> Bool, _ message: String) {
            guard value() else { fputs("FAIL: \(message)\n", stderr); exit(1) }
            checks += 1
        }

        let outOfOffice = event("ooo", "Out of office", local(2026, 11, 29, 21), local(2026, 12, 7, 21))
        let holiday = event("holiday-a", "Festival (3rd day)", local(2026, 12, 7), local(2026, 12, 8), allDay: true)
        let duplicate = event("holiday-b", "  FESTIVAL  (3rd day) ", local(2026, 12, 7), local(2026, 12, 8).addingTimeInterval(-1), allDay: true)
        let wordingVariant = event("holiday-c", "Festival (Day 3)", local(2026, 12, 7), local(2026, 12, 8), allDay: true)
        let meetingA = event("meeting-a", "Morning meeting", local(2026, 12, 7, 11), local(2026, 12, 7, 11, 30))
        let meetingB = event("meeting-b", "Afternoon meeting", local(2026, 12, 7, 13), local(2026, 12, 7, 14))
        let meetingC = event("meeting-c", "Tomorrow's meeting", local(2026, 12, 8, 10), local(2026, 12, 8, 11))
        let raw = [outOfOffice, holiday, duplicate, wordingVariant, meetingA, meetingB, meetingC]
        let cached = select(raw)
        let displayed = select(cached, limit: 3)
        require(Array(displayed.prefix(2).map(\.id)) == [meetingA.id, meetingB.id], "Two upcoming meetings precede current background entries")
        require(displayed.count == 3 && displayed[2].isAllDay, "One current context row accompanies the meetings")
        require(!displayed.contains(where: { $0.id == outOfOffice.id }), "Weeklong timed absence does not take a meeting slot")
        require(select([holiday, duplicate]).count == 1, "All-day copies normalize case, whitespace and inclusive/exclusive date ranges")
        require(select(raw, limit: 20).filter { $0.start <= now && $0.end > now }.count == 1, "At most one active context survives even with a larger cache limit")
        require(displayed == select(raw, limit: 3), "Caching five and displaying three preserves selection")
        require(select(Array(raw.reversed()), limit: 3).map(\.title) == displayed.map(\.title), "Meeting order and chosen context are stable for reversed source order")
        require(select(cached, at: local(2026, 12, 7, 12), limit: 3).prefix(2).map(\.id) == [meetingB.id, meetingC.id], "Expired meeting rolls forward to the next cached meeting")

        let futureA = event("future-a", holiday.title, local(2026, 12, 9), local(2026, 12, 10), allDay: true)
        let futureB = event("future-b", wordingVariant.title, local(2026, 12, 9), local(2026, 12, 10), allDay: true)
        require(select([futureA, futureB]).count == 2, "Different holiday wording is not semantically merged")
        let simultaneous = event("another-id", meetingA.title, meetingA.start, meetingA.end)
        require(select([meetingA, simultaneous]).count == 2, "Distinct timed meetings with the same title and time remain distinct")
        var recurring = meetingC
        recurring.id = meetingA.id
        require(select([meetingA, recurring]).count == 2, "Recurring instances sharing an identifier remain distinct")
        require(select([meetingA, meetingA]).count == 1, "Duplicate identical timed instances are removed")
        require(select([outOfOffice, holiday, duplicate, wordingVariant]).count == 1, "An all-context day does not repeat current holiday variants")
        require(select([outOfOffice, meetingA], limit: 1).first?.id == meetingA.id, "One-row layouts preserve the actual meeting")
        require(select(raw, limit: 0).isEmpty && select(raw, limit: -2).isEmpty, "Empty and negative limits are safe")
        require(select([]).isEmpty, "Empty calendars remain empty")

        let expired = event("expired", "Ended at midnight", local(2026, 12, 6), local(2026, 12, 7), allDay: true)
        let point = event("point", "Instant reminder", local(2026, 12, 7, 9), local(2026, 12, 7, 9))
        let horizon = event("horizon", "Outside the seven-day window", local(2026, 12, 14, 8, 30), local(2026, 12, 14, 9))
        let invalid = event("invalid", "Invalid interval", meetingA.end, meetingA.start)
        require(select([expired, point, horizon, invalid]).map(\.id) == [point.id], "Exclusive end, zero duration, horizon and invalid intervals retain their boundaries")
        require(select([point], at: point.start.addingTimeInterval(1)).isEmpty, "Instant reminder expires after its start")

        let springStart = local(2026, 3, 8)
        let springEnd = local(2026, 3, 9)
        require(springEnd.timeIntervalSince(springStart) == 23 * 3600, "DST fixture really is a 23-hour day")
        let springNow = local(2026, 3, 8, 8)
        let springContext = event("spring-context", "Full local day with timed dates", springStart, springEnd)
        let springMeetingA = event("spring-a", "DST morning", local(2026, 3, 8, 9), local(2026, 3, 8, 10))
        let springMeetingB = event("spring-b", "DST afternoon", local(2026, 3, 8, 13), local(2026, 3, 8, 14))
        require(select([springContext, springMeetingA, springMeetingB], at: springNow, limit: 3).map(\.id) == [springMeetingA.id, springMeetingB.id, springContext.id], "A 23-hour local day is context rather than a meeting")
        require(select([springContext], at: springEnd).isEmpty, "DST context expires at the actual exclusive end")
        print("Passed \(checks) calendar selection checks.")
    }
}
