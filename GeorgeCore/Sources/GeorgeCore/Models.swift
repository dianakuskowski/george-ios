import Foundation

/// The four kinds of reading. Raw values are stored in the database and in CSV files:
/// never rename or remove one. Adding a new case is safe.
public enum MeasurementKind: String, CaseIterable, Sendable, Codable {
    case bloodPressure = "bp"
    case pulse
    case weight
    case glucose
}

public struct BloodPressure: Equatable, Hashable, Sendable {
    public var systolic: Int
    public var diastolic: Int
    public init(systolic: Int, diastolic: Int) {
        self.systolic = systolic
        self.diastolic = diastolic
    }
}

/// Any subset of the four readings. Units are fixed: mmHg, bpm, lb, mg/dL.
public struct Readings: Equatable, Hashable, Sendable {
    public var bloodPressure: BloodPressure?
    public var pulse: Int?
    /// Pounds, rounded to one decimal place.
    public var weight: Double?
    public var glucose: Int?

    public init(bloodPressure: BloodPressure? = nil, pulse: Int? = nil, weight: Double? = nil, glucose: Int? = nil) {
        self.bloodPressure = bloodPressure
        self.pulse = pulse
        self.weight = weight.map(Readings.roundWeight)
        self.glucose = glucose
    }

    public var isEmpty: Bool {
        bloodPressure == nil && pulse == nil && weight == nil && glucose == nil
    }

    public var kinds: [MeasurementKind] {
        var result: [MeasurementKind] = []
        if bloodPressure != nil { result.append(.bloodPressure) }
        if pulse != nil { result.append(.pulse) }
        if weight != nil { result.append(.weight) }
        if glucose != nil { result.append(.glucose) }
        return result
    }

    public static func roundWeight(_ value: Double) -> Double {
        (value * 10).rounded() / 10
    }
}

/// A plain-value copy of one entry. This is what crosses the boundary between the
/// data layer and everything else (screens, PDF, CSV), so none of those depend on Core Data.
public struct EntryRecord: Identifiable, Equatable, Sendable {
    public var id: UUID
    /// An absolute instant (UTC under the hood). Shown in the device's local time.
    public var timestamp: Date
    public var readings: Readings
    /// Tag names per measurement. Only kinds that have a reading can carry tags.
    public var tags: [MeasurementKind: [String]]
    public var note: String
    public var createdBy: String
    public var lastEditedBy: String
    public var createdAt: Date
    public var modifiedAt: Date
    /// Set when the entry is in Recently Deleted. Entries are never erased.
    public var deletedAt: Date?

    public init(
        id: UUID = UUID(),
        timestamp: Date,
        readings: Readings,
        tags: [MeasurementKind: [String]] = [:],
        note: String = "",
        createdBy: String = "",
        lastEditedBy: String = "",
        createdAt: Date = Date(),
        modifiedAt: Date = Date(),
        deletedAt: Date? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.readings = readings
        self.tags = tags.filter { !$0.value.isEmpty }
        self.note = note
        self.createdBy = createdBy
        self.lastEditedBy = lastEditedBy
        self.createdAt = createdAt
        self.modifiedAt = modifiedAt
        self.deletedAt = deletedAt
    }

    /// Every tag on the entry, without repeats, in a stable order.
    public var allTags: [String] {
        var seen = Set<String>()
        var result: [String] = []
        for kind in MeasurementKind.allCases {
            for name in tags[kind] ?? [] where seen.insert(name).inserted {
                result.append(name)
            }
        }
        return result
    }

    public var isDeleted: Bool { deletedAt != nil }
}

public enum SoftDelete {
    /// How long a deleted entry stays in Recently Deleted. After this it is hidden, not erased.
    public static let recoveryDays = 30

    public static func isRecoverable(deletedAt: Date, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard let cutoff = calendar.date(byAdding: .day, value: -recoveryDays, to: now) else { return true }
        return deletedAt > cutoff
    }
}

public enum PresetTags {
    /// Order is the order shown on the entry screen.
    public static let names = ["Fasting", "Before meal", "After meal", "Morning", "Evening", "After exercise"]
}
