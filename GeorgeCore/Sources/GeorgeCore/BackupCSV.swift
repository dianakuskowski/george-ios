import Foundation

/// The CSV layout used for backups, manual export and import.
///
/// The file is meant to be readable in any spreadsheet without this app:
/// one row per entry, plain column names, local date and time next to the exact UTC instant.
/// Column names are a contract. Add columns at the end; never rename or remove one.
public enum BackupCSV {
    public static let columns = [
        "entry_id", "date", "time", "timestamp_utc",
        "systolic", "diastolic", "pulse", "weight_lb", "glucose_mg_dl",
        "tags", "bp_tags", "pulse_tags", "weight_tags", "glucose_tags",
        "note", "created_by", "last_edited_by", "created_utc", "modified_utc", "deleted_utc"
    ]

    static let tagSeparator = ";"

    // MARK: Writing

    /// `calendar` only affects the human-readable date and time columns.
    public static func encode(_ records: [EntryRecord], calendar: Calendar) -> String {
        var rows: [[String]] = [columns]
        for record in records.sorted(by: { $0.timestamp < $1.timestamp }) {
            let r = record.readings
            rows.append([
                record.id.uuidString,
                PeriodMath.isoDay(record.timestamp, calendar: calendar),
                localTime(record.timestamp, calendar: calendar),
                iso(record.timestamp),
                r.bloodPressure.map { String($0.systolic) } ?? "",
                r.bloodPressure.map { String($0.diastolic) } ?? "",
                r.pulse.map { String($0) } ?? "",
                r.weight.map { ReadingFormat.weight($0) } ?? "",
                r.glucose.map { String($0) } ?? "",
                joinTags(record.allTags),
                joinTags(record.tags[.bloodPressure] ?? []),
                joinTags(record.tags[.pulse] ?? []),
                joinTags(record.tags[.weight] ?? []),
                joinTags(record.tags[.glucose] ?? []),
                record.note,
                record.createdBy,
                record.lastEditedBy,
                iso(record.createdAt),
                iso(record.modifiedAt),
                record.deletedAt.map(iso) ?? ""
            ])
        }
        return CSV.write(rows)
    }

    // MARK: Reading

    public struct ParsedRow: Equatable, Sendable {
        /// Line number in the file, counting the header as line 1.
        public let line: Int
        public let result: Result

        public enum Result: Equatable, Sendable {
            case entry(EntryRecord, hadID: Bool)
            case invalid(reason: String)
        }
    }

    public enum FileProblem: Error, Equatable, Sendable {
        case empty
        case missingColumns

        public var message: String {
            switch self {
            case .empty:
                return "That file is empty."
            case .missingColumns:
                return "That file does not have the columns George expects. It needs a \"date\" column and at least one reading column (systolic, diastolic, pulse, weight_lb, glucose_mg_dl)."
            }
        }
    }

    /// Reads a backup made by this app, or a hand-made spreadsheet for backfill.
    /// A hand-made file only needs `date` and one reading column; everything else is optional.
    /// `calendar` is used when a row has a local date and time but no `timestamp_utc`.
    public static func decode(_ text: String, calendar: Calendar, now: Date = Date()) throws -> [ParsedRow] {
        let table = CSV.parse(text)
        guard let header = table.first else { throw FileProblem.empty }
        var index: [String: Int] = [:]
        for (position, name) in header.enumerated() {
            let key = name.trimmingCharacters(in: .whitespaces).lowercased()
            if index[key] == nil { index[key] = position }
        }
        let readingColumns = ["systolic", "diastolic", "pulse", "weight_lb", "glucose_mg_dl"]
        guard index["date"] != nil || index["timestamp_utc"] != nil,
              readingColumns.contains(where: { index[$0] != nil }) else {
            throw FileProblem.missingColumns
        }
        let hasPerKindTags = ["bp_tags", "pulse_tags", "weight_tags", "glucose_tags"].contains { index[$0] != nil }

        var result: [ParsedRow] = []
        for (offset, cells) in table.dropFirst().enumerated() {
            let line = offset + 2
            func cell(_ name: String) -> String {
                guard let position = index[name], position < cells.count else { return "" }
                return cells[position].trimmingCharacters(in: .whitespaces)
            }

            // When
            var timestamp: Date?
            if let exact = parseISO(cell("timestamp_utc")) {
                timestamp = exact
            } else if !cell("timestamp_utc").isEmpty {
                result.append(ParsedRow(line: line, result: .invalid(reason: "The timestamp_utc value could not be read.")))
                continue
            } else {
                timestamp = parseLocal(date: cell("date"), time: cell("time"), calendar: calendar)
            }
            guard let timestamp else {
                result.append(ParsedRow(line: line, result: .invalid(reason: "The date or time could not be read. Use a date like 2026-11-05 or 11/5/2026.")))
                continue
            }

            // Readings
            let raw = RawReadings(
                systolic: cell("systolic"), diastolic: cell("diastolic"), pulse: cell("pulse"),
                weight: cell("weight_lb"), glucose: cell("glucose_mg_dl")
            )
            let readings: Readings
            switch Validator.validate(raw) {
            case .blocked(let problem):
                result.append(ParsedRow(line: line, result: .invalid(reason: problem.importMessage)))
                continue
            case .ok(let parsed, _):
                // Out-of-range values are kept as written: a backup must restore exactly.
                readings = parsed
            }

            // Tags
            var tags: [MeasurementKind: [String]] = [:]
            let shared = splitTags(cell("tags"))
            let perKind: [MeasurementKind: String] = [
                .bloodPressure: "bp_tags", .pulse: "pulse_tags", .weight: "weight_tags", .glucose: "glucose_tags"
            ]
            for kind in readings.kinds {
                tags[kind] = hasPerKindTags ? splitTags(cell(perKind[kind] ?? "")) : shared
            }

            let idText = cell("entry_id")
            let id = UUID(uuidString: idText)
            if !idText.isEmpty && id == nil {
                result.append(ParsedRow(line: line, result: .invalid(reason: "The entry_id value is not valid. Leave it blank for new rows.")))
                continue
            }

            let record = EntryRecord(
                id: id ?? UUID(),
                timestamp: timestamp,
                readings: readings,
                tags: tags,
                note: index["note"].flatMap { $0 < cells.count ? cells[$0] : nil } ?? "",
                createdBy: cell("created_by"),
                lastEditedBy: cell("last_edited_by"),
                createdAt: parseISO(cell("created_utc")) ?? now,
                modifiedAt: parseISO(cell("modified_utc")) ?? now,
                deletedAt: parseISO(cell("deleted_utc"))
            )
            result.append(ParsedRow(line: line, result: .entry(record, hadID: id != nil)))
        }
        return result
    }

    // MARK: Safe replacement

    /// True when a backup file already holds something this device does not: an entry this
    /// device has never seen, or a newer version of one it has. Replacing such a file would
    /// throw away the fuller copy, so the automatic backup must leave it alone.
    ///
    /// This happens when a device with out-of-date data (opened offline, or before iCloud
    /// has finished bringing down the other device's changes) reaches the shared monthly file.
    /// The file stores times to the whole second, so local times are compared at that precision.
    public static func isSuperseded(existing: [EntryRecord], local: [EntryRecord]) -> Bool {
        var localModified: [UUID: Date] = [:]
        for record in local {
            let seconds = Date(timeIntervalSince1970: record.modifiedAt.timeIntervalSince1970.rounded(.down))
            localModified[record.id] = max(localModified[record.id] ?? .distantPast, seconds)
        }
        for record in existing {
            guard let mine = localModified[record.id] else { return true }
            if record.modifiedAt > mine { return true }
        }
        return false
    }

    /// The entries in an existing backup file, for `isSuperseded`. Unreadable rows are skipped;
    /// an empty file holds nothing. Throws if the file is not a George-style CSV at all.
    public static func entriesInBackup(_ text: String, calendar: Calendar) throws -> [EntryRecord] {
        let visible = text.replacingOccurrences(of: "\u{FEFF}", with: "")
        guard !visible.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        return try decode(text, calendar: calendar).compactMap { row in
            if case .entry(let record, _) = row.result { return record }
            return nil
        }
    }

    // MARK: Pieces

    static func joinTags(_ names: [String]) -> String {
        names.joined(separator: tagSeparator + " ")
    }

    static func splitTags(_ text: String) -> [String] {
        var seen = Set<String>()
        return text.split(separator: Character(tagSeparator))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }

    /// Tag names may not contain the separator, line breaks, or be over-long.
    public static func cleanTagName(_ name: String) -> String {
        let flattened = name
            .replacingOccurrences(of: tagSeparator, with: " ")
            .components(separatedBy: .newlines).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        return String(flattened.prefix(40))
    }

    static func iso(_ date: Date) -> String {
        isoFormatter().string(from: date)
    }

    static func parseISO(_ text: String) -> Date? {
        guard !text.isEmpty else { return nil }
        return isoFormatter().date(from: text)
    }

    private static func isoFormatter() -> ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(identifier: "UTC")
        return formatter
    }

    /// "07:05" in 24-hour form, so it sorts and never depends on AM/PM wording.
    static func localTime(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    /// Accepts 2026-11-05 or 11/5/2026 (US order, matching the fixed US units),
    /// and 07:05, 7:05, 7:05 AM, 7:05pm. A missing time means noon.
    static func parseLocal(date: String, time: String, calendar: Calendar) -> Date? {
        var year = 0, month = 0, day = 0
        let dashed = date.split(separator: "-").compactMap { Int($0) }
        let slashed = date.split(separator: "/").compactMap { Int($0) }
        if dashed.count == 3, date.split(separator: "-").count == 3 {
            (year, month, day) = (dashed[0], dashed[1], dashed[2])
        } else if slashed.count == 3, date.split(separator: "/").count == 3 {
            (month, day, year) = (slashed[0], slashed[1], slashed[2])
            if year < 100 { year += 2000 }
        } else {
            return nil
        }

        var hour = 12, minute = 0
        if !time.isEmpty {
            var text = time.lowercased().replacingOccurrences(of: " ", with: "").replacingOccurrences(of: ".", with: "")
            var meridiem: String?
            if text.hasSuffix("am") || text.hasSuffix("pm") {
                meridiem = String(text.suffix(2))
                text = String(text.dropLast(2))
            }
            let pieces = text.split(separator: ":", omittingEmptySubsequences: false).map { Int($0) }
            guard (1...3).contains(pieces.count), let h = pieces[0] else { return nil }
            hour = h
            if pieces.count >= 2 {
                guard let m = pieces[1] else { return nil }
                minute = m
            }
            if let meridiem {
                guard (1...12).contains(hour) else { return nil }
                if meridiem == "am" { hour = hour == 12 ? 0 : hour } else { hour = hour == 12 ? 12 : hour + 12 }
            }
        }
        guard (1...12).contains(month), (1...31).contains(day), (1900...2200).contains(year),
              (0...23).contains(hour), (0...59).contains(minute) else { return nil }

        var parts = DateComponents()
        parts.year = year
        parts.month = month
        parts.day = day
        parts.hour = hour
        parts.minute = minute
        guard let result = calendar.date(from: parts) else { return nil }
        // Reject impossible days such as 2026-02-30, which Calendar would silently roll forward.
        let check = calendar.dateComponents([.year, .month, .day], from: result)
        guard check.year == year, check.month == month, check.day == day else { return nil }
        return result
    }
}

private extension ValidationProblem {
    var importMessage: String {
        switch self {
        case .nothingEntered: return "This row has no readings."
        case .incompleteBloodPressure: return "Blood pressure needs both systolic and diastolic."
        case .notANumber(let field): return "The \(field.rawValue) value is not a number."
        }
    }
}

// MARK: - Duplicate detection

/// Sorts imported rows into new, already-present and unreadable, so importing the
/// same file twice (or a backup on top of live data) never doubles entries.
public struct ImportPlan: Equatable, Sendable {
    public var new: [EntryRecord] = []
    /// Already in George (including deleted entries). Skipped.
    public var duplicates: [EntryRecord] = []
    /// The same entry appears earlier in this file. Skipped; only the first copy is added.
    public var repeatedInFile: [EntryRecord] = []
    public var invalid: [Invalid] = []

    public struct Invalid: Equatable, Sendable, Identifiable {
        public let line: Int
        public let reason: String
        public var id: Int { line }
    }

    public init() {}

    /// New rows that will show in History.
    public var newLive: [EntryRecord] { new.filter { !$0.isDeleted } }
    /// New rows that were deleted when the backup was made. They are added as deleted,
    /// so the file restores exactly, and do not show in History.
    public var newDeleted: [EntryRecord] { new.filter(\.isDeleted) }

    /// `existing` must include soft-deleted entries, so a deleted entry is not resurrected by a re-import.
    public static func make(rows: [BackupCSV.ParsedRow], existing: [EntryRecord]) -> ImportPlan {
        var plan = ImportPlan()
        let storedIDs = Set(existing.map(\.id))
        let storedFingerprints = Set(existing.map(fingerprint))
        var fileIDs = Set<UUID>()
        var fileFingerprints = Set<String>()

        for row in rows {
            switch row.result {
            case .invalid(let reason):
                plan.invalid.append(Invalid(line: row.line, reason: reason))
            case .entry(let record, _):
                let key = fingerprint(record)
                if storedIDs.contains(record.id) || storedFingerprints.contains(key) {
                    plan.duplicates.append(record)
                } else if fileIDs.contains(record.id) || fileFingerprints.contains(key) {
                    plan.repeatedInFile.append(record)
                } else {
                    plan.new.append(record)
                    fileIDs.insert(record.id)
                    fileFingerprints.insert(key)
                }
            }
        }
        return plan
    }

    /// Two entries are "the same" when they share the minute and every reading.
    /// Notes and tags are ignored on purpose: a hand-edited spreadsheet often tweaks those.
    public static func fingerprint(_ record: EntryRecord) -> String {
        let minute = Int((record.timestamp.timeIntervalSince1970 / 60).rounded(.down))
        let r = record.readings
        let parts: [String] = [
            String(minute),
            r.bloodPressure.map { "\($0.systolic)/\($0.diastolic)" } ?? "-",
            r.pulse.map { String($0) } ?? "-",
            r.weight.map { String(Int(($0 * 10).rounded())) } ?? "-",
            r.glucose.map { String($0) } ?? "-"
        ]
        return parts.joined(separator: "|")
    }
}
