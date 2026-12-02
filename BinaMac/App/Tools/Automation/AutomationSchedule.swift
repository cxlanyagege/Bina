import Foundation

/// A recurring local-time interval whose weekday is the day on which it starts.
struct AutomationSchedule: Codable, Equatable, Sendable {
    struct Hours: Codable, Equatable, Sendable {
        var startMinute: Int
        var endMinute: Int

        var isValid: Bool {
            (0..<1440).contains(startMinute) && (0..<1440).contains(endMinute) && startMinute != endMinute
        }

        var spansMidnight: Bool { endMinute < startMinute }
    }

    var weekdays: Set<AutomationWeekday>
    /// A missing time range covers the full selected day, including daylight saving transitions.
    var hours: Hours?

    var isValid: Bool { !weekdays.isEmpty && (hours?.isValid ?? true) }

    func contains(_ date: Date, calendar: Calendar) -> Bool {
        let offsets = hours?.spansMidnight == true ? [-1, 0] : [0]
        return offsets.contains { offset in
            guard let interval = interval(onDayOffset: offset, from: date, calendar: calendar) else { return false }
            return interval.start <= date && date < interval.end
        }
    }

    func nextBoundary(after date: Date, calendar: Calendar) -> Date? {
        let boundary = (-1...7).lazy
            .compactMap { interval(onDayOffset: $0, from: date, calendar: calendar) }
            .flatMap { [$0.start, $0.end] }
            .filter { $0 > date }
            .min()
        // A transition can collapse the only selected window this week.
        return boundary ?? calendar.dateInterval(of: .day, for: date)?.end
    }

    private func interval(onDayOffset offset: Int, from date: Date, calendar: Calendar) -> DateInterval? {
        guard let day = calendar.dateInterval(of: .day, for: date),
            let shifted = calendar.date(byAdding: .day, value: offset, to: day.start),
            let startDay = calendar.dateInterval(of: .day, for: shifted),
            let weekday = AutomationWeekday(rawValue: calendar.component(.weekday, from: startDay.start)),
            weekdays.contains(weekday)
        else { return nil }

        guard let hours else { return startDay }
        let endDay = hours.spansMidnight ? calendar.dateInterval(of: .day, for: startDay.end) : startDay
        guard let endDay,
            let start = time(hours.startMinute, on: startDay, calendar: calendar),
            let end = time(hours.endMinute, on: endDay, calendar: calendar),
            start < end
        else { return nil }
        return DateInterval(start: start, end: end)
    }

    private func time(_ minute: Int, on day: DateInterval, calendar: Calendar) -> Date? {
        // A skipped wall time advances to the next valid instant. A repeated time uses its first occurrence.
        let matching = DateComponents(hour: minute / 60, minute: minute % 60, second: 0)
        guard
            let date = calendar.nextDate(
                after: day.start.addingTimeInterval(-1), matching: matching,
                matchingPolicy: .nextTime, repeatedTimePolicy: .first, direction: .forward),
            date < day.end
        else { return nil }
        return date
    }
}
