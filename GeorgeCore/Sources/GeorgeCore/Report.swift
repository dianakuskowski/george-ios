import Foundation

/// The text of a PDF report, with no drawing. The app's PDF renderer lays this out;
/// keeping the words here means they can be tested without a screen.
public struct ReportContent: Equatable, Sendable {
    public struct Row: Equatable, Sendable {
        public var date: String
        public var time: String
        public var bloodPressure: String
        public var pulse: String
        public var weight: String
        public var glucose: String
        public var tags: String
        public var note: String

        public var cells: [String] { [date, time, bloodPressure, pulse, weight, glucose, tags, note] }
    }

    public static let columnTitles = ["Date", "Time", "BP (mmHg)", "Pulse (bpm)", "Weight (lb)", "Glucose (mg/dL)", "Tags", "Note"]

    public var patientName: String
    public var dateOfBirth: String
    public var periodDescription: String
    public var generatedDescription: String
    public var rows: [Row]

    public enum Problem: Error, Equatable, Sendable {
        case noEntries
    }

    /// Builds the report for a period. Deleted entries are left out. Throws `.noEntries`
    /// rather than producing an empty table, so a blank file is never exported.
    public static func make(
        patientName: String,
        dateOfBirth: DateOfBirth?,
        period: ReportPeriod,
        records: [EntryRecord],
        generatedAt: Date,
        calendar: Calendar,
        locale: Locale
    ) throws -> ReportContent {
        let span = PeriodMath.span(for: period, calendar: calendar)
        let included = records
            .filter { !$0.isDeleted && span.contains($0.timestamp) }
            .sorted { $0.timestamp < $1.timestamp }
        guard !included.isEmpty else { throw Problem.noEntries }

        let dayFormatter = DateFormatter()
        dayFormatter.calendar = calendar
        dayFormatter.timeZone = calendar.timeZone
        dayFormatter.locale = locale
        dayFormatter.setLocalizedDateFormatFromTemplate("EEE MMM d yyyy")

        let timeFormatter = DateFormatter()
        timeFormatter.calendar = calendar
        timeFormatter.timeZone = calendar.timeZone
        timeFormatter.locale = locale
        timeFormatter.dateStyle = .none
        timeFormatter.timeStyle = .short

        let generatedFormatter = DateFormatter()
        generatedFormatter.calendar = calendar
        generatedFormatter.timeZone = calendar.timeZone
        generatedFormatter.locale = locale
        generatedFormatter.dateStyle = .medium
        generatedFormatter.timeStyle = .none

        let rows = included.map { record in
            Row(
                date: dayFormatter.string(from: record.timestamp),
                time: timeFormatter.string(from: record.timestamp),
                bloodPressure: record.readings.bloodPressure.map(ReadingFormat.bloodPressure) ?? "",
                pulse: record.readings.pulse.map { String($0) } ?? "",
                weight: record.readings.weight.map { ReadingFormat.weight($0) } ?? "",
                glucose: record.readings.glucose.map { String($0) } ?? "",
                tags: record.allTags.joined(separator: ", "),
                note: record.note.trimmingCharacters(in: .whitespacesAndNewlines)
            )
        }

        return ReportContent(
            patientName: patientName,
            dateOfBirth: dateOfBirth?.formatted(locale: locale) ?? "",
            periodDescription: PeriodMath.description(of: period, calendar: calendar, locale: locale),
            generatedDescription: generatedFormatter.string(from: generatedAt),
            rows: rows
        )
    }
}

/// A calendar date with no time or time zone, so a birthday never shifts by a day
/// when the device changes zone. Stored as "1948-03-09".
public struct DateOfBirth: Equatable, Hashable, Sendable {
    public var year: Int
    public var month: Int
    public var day: Int

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    public init?(storage: String) {
        let parts = storage.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (1...12).contains(parts[1]), (1...31).contains(parts[2]) else { return nil }
        self.init(year: parts[0], month: parts[1], day: parts[2])
    }

    public init(date: Date, calendar: Calendar) {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        self.init(year: parts.year ?? 1950, month: parts.month ?? 1, day: parts.day ?? 1)
    }

    public var storage: String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    /// Noon on that day in the given calendar; safe to hand to a date picker.
    public func date(calendar: Calendar) -> Date {
        var parts = DateComponents()
        parts.year = year
        parts.month = month
        parts.day = day
        parts.hour = 12
        return calendar.date(from: parts) ?? Date(timeIntervalSince1970: 0)
    }

    public func formatted(locale: Locale) -> String {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = TimeZone(identifier: "UTC") ?? .current
        let formatter = DateFormatter()
        formatter.calendar = gregorian
        formatter.timeZone = gregorian.timeZone
        formatter.locale = locale
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: date(calendar: gregorian))
    }
}
