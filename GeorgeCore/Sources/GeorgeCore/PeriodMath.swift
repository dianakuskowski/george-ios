import Foundation

/// A reporting period chosen on the export screen.
public enum ReportPeriod: Equatable, Sendable {
    case day(Date)
    case week(containing: Date)
    case month(containing: Date)
    /// Both days are included.
    case custom(start: Date, end: Date)
}

/// A half-open stretch of time: `start` is included, `end` is not.
/// Both are local midnights (or the first instant of the day where midnight does not exist).
public struct DateSpan: Equatable, Sendable {
    public let start: Date
    public let end: Date

    public init(start: Date, end: Date) {
        self.start = start
        self.end = end
    }

    public func contains(_ date: Date) -> Bool {
        date >= start && date < end
    }

    /// The last calendar day inside the span.
    public func lastDay(calendar: Calendar) -> Date {
        // One second before the end is always inside the last day, even across clock changes.
        calendar.startOfDay(for: end.addingTimeInterval(-1))
    }
}

public enum PeriodMath {
    /// Day and period boundaries always come from the calendar passed in (the device's local
    /// calendar in the app), never from fixed 24-hour arithmetic, so 23- and 25-hour days work.
    public static func span(for period: ReportPeriod, calendar: Calendar) -> DateSpan {
        switch period {
        case .day(let date):
            return daySpan(from: date, through: date, calendar: calendar)
        case .week(let date):
            if let interval = calendar.dateInterval(of: .weekOfYear, for: date) {
                return DateSpan(start: interval.start, end: interval.end)
            }
            return daySpan(from: date, through: date, calendar: calendar)
        case .month(let date):
            if let interval = calendar.dateInterval(of: .month, for: date) {
                return DateSpan(start: interval.start, end: interval.end)
            }
            return daySpan(from: date, through: date, calendar: calendar)
        case .custom(let a, let b):
            return daySpan(from: min(a, b), through: max(a, b), calendar: calendar)
        }
    }

    static func daySpan(from first: Date, through last: Date, calendar: Calendar) -> DateSpan {
        let start = calendar.startOfDay(for: first)
        let lastStart = calendar.startOfDay(for: last)
        let end = calendar.dateInterval(of: .day, for: lastStart)?.end
            ?? calendar.date(byAdding: .day, value: 1, to: lastStart)
            ?? lastStart.addingTimeInterval(86_400)
        return DateSpan(start: start, end: end)
    }

    /// The default export period: the most recent month that has completely finished.
    public static func lastFullMonth(before now: Date, calendar: Calendar) -> ReportPeriod {
        let thisMonthStart = calendar.dateInterval(of: .month, for: now)?.start ?? now
        let previous = calendar.date(byAdding: .month, value: -1, to: thisMonthStart) ?? now
        return .month(containing: previous)
    }

    /// Start of the local day an instant falls in. Used to group history by day.
    public static func dayStart(of date: Date, calendar: Calendar) -> Date {
        calendar.startOfDay(for: date)
    }

    public static func isSameDay(_ a: Date, _ b: Date, calendar: Calendar) -> Bool {
        calendar.isDate(a, inSameDayAs: b)
    }

    // MARK: Names

    /// "2026-11-05"
    public static func isoDay(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// "George 2026-11.pdf", "George 2026-11-05.pdf" or "George 2026-11-02 to 2026-11-08.pdf".
    public static func fileName(for period: ReportPeriod, calendar: Calendar, prefix: String = "George", ext: String = "pdf") -> String {
        "\(prefix) \(fileStem(for: period, calendar: calendar)).\(ext)"
    }

    static func fileStem(for period: ReportPeriod, calendar: Calendar) -> String {
        let span = span(for: period, calendar: calendar)
        switch period {
        case .day:
            return isoDay(span.start, calendar: calendar)
        case .month:
            let parts = calendar.dateComponents([.year, .month], from: span.start)
            return String(format: "%04d-%02d", parts.year ?? 0, parts.month ?? 0)
        case .week, .custom:
            let first = isoDay(span.start, calendar: calendar)
            let last = isoDay(span.lastDay(calendar: calendar), calendar: calendar)
            return first == last ? first : "\(first) to \(last)"
        }
    }

    /// Human wording for the PDF header, e.g. "Nov 1, 2026 to Nov 30, 2026".
    public static func description(of period: ReportPeriod, calendar: Calendar, locale: Locale) -> String {
        let span = span(for: period, calendar: calendar)
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = locale
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        let first = formatter.string(from: span.start)
        let last = formatter.string(from: span.lastDay(calendar: calendar))
        return first == last ? first : "\(first) to \(last)"
    }
}

/// The dates the export screen starts with: the last full month, as the anchor for Day/Week/Month
/// and as the first and last day for a custom range.
public struct ExportDates: Equatable, Sendable {
    public var anchor: Date
    public var firstDay: Date
    public var lastDay: Date

    public init(anchor: Date, firstDay: Date, lastDay: Date) {
        self.anchor = anchor
        self.firstDay = firstDay
        self.lastDay = lastDay
    }

    /// The default for `now` in the device's calendar and time zone.
    public static func lastFullMonth(now: Date, calendar: Calendar) -> ExportDates {
        let span = PeriodMath.span(for: PeriodMath.lastFullMonth(before: now, calendar: calendar), calendar: calendar)
        let lastDay = span.lastDay(calendar: calendar)
        return ExportDates(anchor: span.start, firstDay: span.start, lastDay: lastDay)
    }

    /// The screen can stay in memory for weeks, and the time zone can change under it. This moves
    /// any date she has not touched (still equal to the default it was given) to the new default,
    /// and leaves anything she chose alone.
    public static func refreshed(current: ExportDates, applied: ExportDates, fresh: ExportDates) -> ExportDates {
        var result = current
        if current.anchor == applied.anchor { result.anchor = fresh.anchor }
        if current.firstDay == applied.firstDay && current.lastDay == applied.lastDay {
            result.firstDay = fresh.firstDay
            result.lastDay = fresh.lastDay
        }
        return result
    }
}
