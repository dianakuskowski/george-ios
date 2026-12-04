import CoreData
import Foundation
import GeorgeCore

// MARK: - Plain values handed to the rest of the app

struct PatientInfo: Equatable {
    var name: String
    var dateOfBirth: DateOfBirth?
}

struct TagInfo: Identifiable, Hashable {
    let id: UUID
    var name: String
    var isHidden: Bool
    var isPreset: Bool
    var sortOrder: Int
}

/// What a form hands to the store. `id == nil` means a new entry.
struct EntryDraft {
    var id: UUID?
    var timestamp: Date
    var readings: Readings
    /// Phase 1: the chosen tags are applied to every measurement in the entry.
    var tagIDs: Set<UUID>
    var note: String
    /// For an edit: the kinds of reading the form showed when it opened. Only these can be removed
    /// by clearing a box; a reading added meanwhile on another device is never deleted by this save.
    /// `nil` (new entries, imports) keeps the plain rule.
    var shownKinds: Set<MeasurementKind>? = nil
}

enum StoreError: LocalizedError {
    case notFound
    case duplicateTagName
    case emptyName

    var errorDescription: String? {
        switch self {
        case .notFound: return "That entry could not be found. It may have been changed on another device."
        case .duplicateTagName: return "There is already a tag with that name."
        case .emptyName: return "Please type a name."
        }
    }
}

// MARK: - Store

/// The only door into the database. Screens, PDF and CSV code see `EntryRecord`,
/// `TagInfo` and `PatientInfo`, never Core Data objects.
@MainActor
final class Store: ObservableObject {
    /// Phase 1 has exactly one patient. Both of her devices create it with this fixed id,
    /// so if each device runs setup before the other has synced, the two copies can be
    /// recognised and merged instead of becoming two patients.
    static let primaryPatientID = UUID(uuidString: "00000000-0000-4000-8000-0000000000A1")!

    static func presetTagID(_ index: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-4000-8000-0000000001%02d", index))!
    }

    @Published private(set) var patient: PatientInfo?
    /// Live entries, newest first.
    @Published private(set) var entries: [EntryRecord] = []
    /// Deleted within the last 30 days, most recently deleted first.
    @Published private(set) var recentlyDeleted: [EntryRecord] = []
    /// All tags including hidden ones, in display order.
    @Published private(set) var tags: [TagInfo] = []

    /// Called after every successful local save, so the sync monitor knows there is something to upload.
    var onLocalChange: (() -> Void)?

    /// Not private only so unit tests can simulate changes arriving from another device.
    /// App code must go through the methods below.
    let context: NSManagedObjectContext
    private let identity: Identity
    private let defaults: UserDefaults
    private var observer: NSObjectProtocol?
    private var reloadPending = false
    private var isCommitting = false

    init(persistence: PersistenceController, identity: Identity, defaults: UserDefaults = .standard) {
        self.context = persistence.container.viewContext
        self.identity = identity
        self.defaults = defaults
        observer = NotificationCenter.default.addObserver(
            forName: .NSManagedObjectContextObjectsDidChange, object: context, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleReload() }
        }
        reload()
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    var visibleTags: [TagInfo] { tags.filter { !$0.isHidden } }

    // MARK: Reading

    private func scheduleReload() {
        guard !reloadPending else { return }
        reloadPending = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.reloadPending = false
            self.mergeDuplicates()
            self.reload()
        }
    }

    func reload(now: Date = Date()) {
        let all = allRecords()
        entries = all.filter { !$0.isDeleted }.sorted { $0.timestamp > $1.timestamp }
        recentlyDeleted = all
            .filter { record in record.deletedAt.map { SoftDelete.isRecoverable(deletedAt: $0, now: now) } ?? false }
            .sorted { ($0.deletedAt ?? .distantPast) > ($1.deletedAt ?? .distantPast) }
        tags = fetchTags().compactMap { tag in
            guard let id = tag.id else { return nil }
            return TagInfo(id: id, name: tag.name ?? "", isHidden: tag.isHidden, isPreset: tag.isPreset, sortOrder: Int(tag.sortOrder))
        }
        if let object = fetchPatient() {
            let info = PatientInfo(name: object.name ?? "", dateOfBirth: object.dateOfBirth.flatMap(DateOfBirth.init(storage:)))
            if patient != info { patient = info }
        } else if patient != nil {
            patient = nil
        }
    }

    /// Every entry ever saved, including deleted ones. Used for CSV backups and duplicate detection.
    func allRecords() -> [EntryRecord] {
        let request = NSFetchRequest<CDEntry>(entityName: Schema.EntityName.entry)
        request.relationshipKeyPathsForPrefetching = ["measurements", "measurements.tags"]
        let objects = (try? context.fetch(request)) ?? []
        return objects.compactMap(record(from:))
    }

    func record(id: UUID) -> EntryRecord? {
        fetchEntry(id).flatMap(record(from:))
    }

    func tagIDs(forEntry id: UUID) -> Set<UUID> {
        guard let entry = fetchEntry(id) else { return [] }
        var result = Set<UUID>()
        for measurement in entry.measurements ?? [] {
            for tag in measurement.tags ?? [] {
                if let tagID = tag.id { result.insert(tagID) }
            }
        }
        return result
    }

    /// Live entries on the same local day as `date`.
    func entries(onSameDayAs date: Date, calendar: Calendar = .current) -> [EntryRecord] {
        entries.filter { calendar.isDate($0.timestamp, inSameDayAs: date) }
    }

    // MARK: Writing entries

    @discardableResult
    func save(_ draft: EntryDraft, now: Date = Date()) throws -> UUID {
        let entry: CDEntry
        /// Each existing measurement's own tags, kept when an edit leaves the tag choice unchanged.
        var unchangedTags: [MeasurementKind: Set<CDTag>]?
        if let id = draft.id {
            guard let existing = fetchEntry(id) else { throw StoreError.notFound }
            entry = existing
            if tagIDs(forEntry: id) == draft.tagIDs {
                var byKind: [MeasurementKind: Set<CDTag>] = [:]
                for measurement in existing.measurements ?? [] {
                    guard let kind = measurement.kind.flatMap(MeasurementKind.init(rawValue:)) else { continue }
                    byKind[kind, default: []].formUnion(measurement.tags ?? [])
                }
                unchangedTags = byKind
            }
        } else {
            entry = insert(Schema.EntityName.entry)
            entry.id = UUID()
            entry.createdAt = now
            entry.createdByName = identity.displayName
            entry.createdByUserID = identity.cloudUserID
            entry.patient = patientObject(createIfMissing: true)
        }
        entry.timestamp = draft.timestamp
        entry.note = draft.note.trimmingCharacters(in: .whitespacesAndNewlines)
        stampEdit(entry, now: now)

        let chosen = Set(fetchTags().filter { tag in
            guard let tagID = tag.id else { return false }
            return draft.tagIDs.contains(tagID)
        })
        // Phase 1 applies the chosen tags to every measurement. But if the tags were not touched in
        // this edit, each measurement keeps its own (an imported entry may tag readings differently);
        // a reading added in the edit gets the entry's tags.
        apply(draft.readings, tags: { kind in unchangedTags?[kind] ?? chosen }, to: entry, now: now,
              removable: draft.shownKinds)

        try commit()
        return entry.id ?? UUID()
    }

    /// Moves an entry to Recently Deleted. Nothing is erased.
    func softDelete(id: UUID, now: Date = Date()) throws {
        guard let entry = fetchEntry(id) else { throw StoreError.notFound }
        entry.deletedAt = now
        stampEdit(entry, now: now)
        try commit()
    }

    func restore(id: UUID, now: Date = Date()) throws {
        guard let entry = fetchEntry(id) else { throw StoreError.notFound }
        entry.deletedAt = nil
        stampEdit(entry, now: now)
        try commit()
    }

    /// Adds entries from a CSV file. The caller has already removed duplicates with `ImportPlan`.
    /// An entry whose id arrived in the meantime (for example from iCloud while the preview
    /// was open) is skipped, never added twice. Returns how many entries were added.
    @discardableResult
    func importRecords(_ records: [EntryRecord], now: Date = Date()) throws -> Int {
        guard !records.isEmpty else { return 0 }
        let patient = patientObject(createIfMissing: true)
        var tagsByName: [String: CDTag] = [:]
        for tag in fetchTags() {
            if let name = tag.name { tagsByName[name.lowercased()] = tag }
        }
        var nextOrder = (fetchTags().map(\.sortOrder).max() ?? -1) + 1

        var added = 0
        var seen = Set<UUID>()
        for record in records {
            // Same entry ID means the same entry (DECISIONS.md): skip it rather than make a copy.
            guard seen.insert(record.id).inserted, fetchEntry(record.id) == nil else { continue }
            added += 1
            let entry: CDEntry = insert(Schema.EntityName.entry)
            entry.id = record.id
            entry.timestamp = record.timestamp
            entry.note = record.note
            entry.createdAt = record.createdAt
            entry.modifiedAt = record.modifiedAt
            entry.deletedAt = record.deletedAt
            entry.createdByName = record.createdBy.isEmpty ? identity.displayName : record.createdBy
            entry.lastEditedByName = record.lastEditedBy.isEmpty ? identity.displayName : record.lastEditedBy
            entry.createdByUserID = identity.cloudUserID
            entry.lastEditedByUserID = identity.cloudUserID
            entry.patient = patient

            apply(record.readings, tags: { kind in
                var result = Set<CDTag>()
                for rawName in record.tags[kind] ?? [] {
                    let name = BackupCSV.cleanTagName(rawName)
                    guard !name.isEmpty else { continue }
                    if let existing = tagsByName[name.lowercased()] {
                        result.insert(existing)
                    } else {
                        let tag: CDTag = self.insert(Schema.EntityName.tag)
                        tag.id = UUID()
                        tag.name = name
                        tag.sortOrder = nextOrder
                        tag.createdAt = now
                        tag.patient = patient
                        nextOrder += 1
                        tagsByName[name.lowercased()] = tag
                        result.insert(tag)
                    }
                }
                return result
            }, to: entry, now: now)
        }
        try commit()
        return added
    }

    /// Makes the entry's measurements match `readings`: one measurement object per reading present.
    /// `removable`: when set, only these kinds may be removed because their box is empty.
    private func apply(_ readings: Readings, tags: (MeasurementKind) -> Set<CDTag>, to entry: CDEntry, now: Date,
                       removable: Set<MeasurementKind>? = nil) {
        var existing: [MeasurementKind: [CDMeasurement]] = [:]
        for measurement in entry.measurements ?? [] {
            guard let kind = measurement.kind.flatMap(MeasurementKind.init(rawValue:)) else { continue }
            existing[kind, default: []].append(measurement)
        }

        func set(_ kind: MeasurementKind, _ value: Double?, _ secondary: Double? = nil) {
            let current = (existing[kind] ?? []).sorted { ($0.createdAt ?? .distantPast) < ($1.createdAt ?? .distantPast) }
            guard let value else {
                // The reading was cleared in an edit: remove its measurement. A reading the form never
                // showed (added on another device while it was open) is kept.
                if let removable, !removable.contains(kind) { return }
                current.forEach(context.delete)
                return
            }
            // If two devices each added one while offline, keep the oldest and drop the rest.
            current.dropFirst().forEach(context.delete)
            let measurement: CDMeasurement
            if let first = current.first {
                measurement = first
            } else {
                measurement = insert(Schema.EntityName.measurement)
                measurement.id = UUID()
                measurement.kind = kind.rawValue
                measurement.createdAt = now
                measurement.entry = entry
            }
            measurement.value = NSNumber(value: value)
            measurement.secondaryValue = secondary.map { NSNumber(value: $0) }
            measurement.tags = tags(kind)
        }

        set(.bloodPressure, readings.bloodPressure.map { Double($0.systolic) }, readings.bloodPressure.map { Double($0.diastolic) })
        set(.pulse, readings.pulse.map(Double.init))
        set(.weight, readings.weight)
        set(.glucose, readings.glucose.map(Double.init))
    }

    private func stampEdit(_ entry: CDEntry, now: Date) {
        entry.modifiedAt = now
        entry.lastEditedByName = identity.displayName
        entry.lastEditedByUserID = identity.cloudUserID
    }

    // MARK: Patient

    func savePatient(name: String, dateOfBirth: DateOfBirth?) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw StoreError.emptyName }
        guard let object = patientObject(createIfMissing: true) else { return }
        object.name = trimmed
        object.dateOfBirth = dateOfBirth?.storage
        try commit()
    }

    // MARK: Tags

    /// Creates the six preset tags once per device. If the other device already made them,
    /// the copies share fixed ids and are merged when sync brings them together.
    func seedPresetTagsIfNeeded(now: Date = Date()) {
        let key = "presetTagsSeeded"
        guard !defaults.bool(forKey: key) else { return }
        let existingIDs = Set(fetchTags().compactMap(\.id))
        let patient = patientObject(createIfMissing: false)
        for (index, name) in PresetTags.names.enumerated() where !existingIDs.contains(Self.presetTagID(index)) {
            let tag: CDTag = insert(Schema.EntityName.tag)
            tag.id = Self.presetTagID(index)
            tag.name = name
            tag.isPreset = true
            tag.sortOrder = Int64(index)
            tag.createdAt = now
            tag.patient = patient
        }
        if (try? commit()) != nil { defaults.set(true, forKey: key) }
    }

    @discardableResult
    func addTag(named rawName: String, now: Date = Date()) throws -> UUID {
        let name = BackupCSV.cleanTagName(rawName)
        guard !name.isEmpty else { throw StoreError.emptyName }
        let all = fetchTags()
        if let match = all.first(where: { ($0.name ?? "").caseInsensitiveCompare(name) == .orderedSame }) {
            // Adding a tag that exists but is hidden simply brings it back.
            match.isHidden = false
            try commit()
            return match.id ?? UUID()
        }
        let tag: CDTag = insert(Schema.EntityName.tag)
        let id = UUID()
        tag.id = id
        tag.name = name
        tag.sortOrder = (all.map(\.sortOrder).max() ?? -1) + 1
        tag.createdAt = now
        tag.patient = patientObject(createIfMissing: false)
        try commit()
        return id
    }

    /// Renaming changes the one tag object, so every past entry shows the new name.
    func renameTag(id: UUID, to rawName: String) throws {
        let name = BackupCSV.cleanTagName(rawName)
        guard !name.isEmpty else { throw StoreError.emptyName }
        let all = fetchTags()
        guard let tag = all.first(where: { $0.id == id }) else { throw StoreError.notFound }
        if all.contains(where: { $0 !== tag && ($0.name ?? "").caseInsensitiveCompare(name) == .orderedSame }) {
            throw StoreError.duplicateTagName
        }
        tag.name = name
        try commit()
    }

    /// Hiding removes a tag from the entry screen only. Past entries keep it.
    func setTagHidden(id: UUID, hidden: Bool) throws {
        guard let tag = fetchTags().first(where: { $0.id == id }) else { throw StoreError.notFound }
        tag.isHidden = hidden
        try commit()
    }

    // MARK: Merging copies made by two devices before they had synced

    /// Safe to run on every device: the oldest copy always wins, so all devices pick the same one.
    func mergeDuplicates() {
        guard !isCommitting else { return }
        var changed = false

        // Patients that share the fixed primary id.
        let patients = fetchPatients().filter { $0.id == Self.primaryPatientID }
        if patients.count > 1, let keep = patients.first {
            for extra in patients.dropFirst() {
                for entry in extra.entries ?? [] { entry.patient = keep }
                for tag in extra.tags ?? [] { tag.patient = keep }
                if (keep.name ?? "").isEmpty { keep.name = extra.name }
                if keep.dateOfBirth == nil { keep.dateOfBirth = extra.dateOfBirth }
                context.delete(extra)
                changed = true
            }
        }

        // Tags with the same id, or the same name.
        var keepers: [String: CDTag] = [:]
        for tag in fetchTags().sorted(by: { ($0.createdAt ?? .distantFuture) < ($1.createdAt ?? .distantFuture) }) {
            let keys = [tag.id.map { "id:\($0.uuidString)" }, tag.name.map { "name:\($0.lowercased())" }].compactMap { $0 }
            if let keep = keys.compactMap({ keepers[$0] }).first, keep !== tag {
                for measurement in tag.measurements ?? [] {
                    let set = measurement.mutableSetValue(forKey: "tags")
                    set.remove(tag)
                    set.add(keep)
                }
                // The oldest copy wins outright (DECISIONS.md), including whether it is hidden: a fresh
                // preset made on a new device must not bring back a tag that was hidden.
                context.delete(tag)
                changed = true
            } else {
                for key in keys where keepers[key] == nil { keepers[key] = tag }
            }
        }

        // Tags and entries made before the patient record arrived.
        if let patient = patientObject(createIfMissing: false) {
            for tag in fetchTags() where tag.patient == nil {
                tag.patient = patient
                changed = true
            }
            // Includes deleted entries: every entry belongs to the patient (BRIEF.md). An entry can lose its
            // patient when it arrives after the other device's duplicate patient was merged away.
            let orphans = NSFetchRequest<CDEntry>(entityName: Schema.EntityName.entry)
            orphans.predicate = NSPredicate(format: "patient == nil")
            for entry in (try? context.fetch(orphans)) ?? [] {
                entry.patient = patient
                changed = true
            }
        }

        if changed { try? commit() }
    }

    // MARK: Core Data plumbing

    private func commit() throws {
        guard context.hasChanges else { return }
        isCommitting = true
        defer { isCommitting = false }
        do {
            try context.save()
            onLocalChange?()
            reload()
        } catch {
            context.rollback()
            reload()
            throw error
        }
    }

    private func insert<T: NSManagedObject>(_ entityName: String) -> T {
        // Force cast is safe: entity names and classes are paired in Schema.
        // swiftlint:disable:next force_cast
        NSEntityDescription.insertNewObject(forEntityName: entityName, into: context) as! T
    }

    private func fetchEntry(_ id: UUID) -> CDEntry? {
        let request = NSFetchRequest<CDEntry>(entityName: Schema.EntityName.entry)
        request.predicate = NSPredicate(format: "id == %@", id as CVarArg)
        request.fetchLimit = 1
        return try? context.fetch(request).first
    }

    private func fetchTags() -> [CDTag] {
        let request = NSFetchRequest<CDTag>(entityName: Schema.EntityName.tag)
        request.sortDescriptors = [
            NSSortDescriptor(key: "sortOrder", ascending: true),
            NSSortDescriptor(key: "createdAt", ascending: true)
        ]
        return (try? context.fetch(request)) ?? []
    }

    private func fetchPatients() -> [CDPatient] {
        let request = NSFetchRequest<CDPatient>(entityName: Schema.EntityName.patient)
        request.sortDescriptors = [NSSortDescriptor(key: "createdAt", ascending: true)]
        return (try? context.fetch(request)) ?? []
    }

    private func fetchPatient() -> CDPatient? {
        fetchPatients().first
    }

    private func patientObject(createIfMissing: Bool) -> CDPatient? {
        if let existing = fetchPatient() { return existing }
        guard createIfMissing else { return nil }
        let patient: CDPatient = insert(Schema.EntityName.patient)
        patient.id = Self.primaryPatientID
        patient.createdAt = Date()
        return patient
    }

    private func record(from entry: CDEntry) -> EntryRecord? {
        guard let id = entry.id, let timestamp = entry.timestamp else { return nil }
        var readings = Readings()
        var tags: [MeasurementKind: [String]] = [:]
        let measurements = (entry.measurements ?? []).sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }
        // Newest first, so that after the loop the OLDEST measurement of each kind is the one shown,
        // matching the copy `apply` keeps.
        for measurement in measurements {
            guard let kind = measurement.kind.flatMap(MeasurementKind.init(rawValue:)),
                  let value = measurement.value?.doubleValue else { continue }
            switch kind {
            case .bloodPressure:
                guard let secondary = measurement.secondaryValue?.doubleValue else { continue }
                readings.bloodPressure = BloodPressure(systolic: Int(value.rounded()), diastolic: Int(secondary.rounded()))
            case .pulse:
                readings.pulse = Int(value.rounded())
            case .weight:
                readings.weight = Readings.roundWeight(value)
            case .glucose:
                readings.glucose = Int(value.rounded())
            }
            tags[kind] = (measurement.tags ?? [])
                .sorted { ($0.sortOrder, $0.name ?? "") < ($1.sortOrder, $1.name ?? "") }
                .compactMap(\.name)
        }
        return EntryRecord(
            id: id,
            timestamp: timestamp,
            readings: readings,
            tags: tags,
            note: entry.note ?? "",
            createdBy: entry.createdByName ?? "",
            lastEditedBy: entry.lastEditedByName ?? "",
            createdAt: entry.createdAt ?? timestamp,
            modifiedAt: entry.modifiedAt ?? timestamp,
            deletedAt: entry.deletedAt
        )
    }
}
