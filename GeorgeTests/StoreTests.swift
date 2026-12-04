import CloudKit
import CoreData
import GeorgeCore
import XCTest
@testable import George

@MainActor
final class StoreTests: XCTestCase {
    private var defaults: UserDefaults!
    private var identity: Identity!
    private var store: Store!
    private var suiteName = ""

    override func setUp() async throws {
        suiteName = "GeorgeTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        identity = Identity(defaults: defaults)
        identity.displayName = "Mary"
        store = Store(persistence: PersistenceController(inMemory: true), identity: identity, defaults: defaults)
        try store.savePatient(name: "George Example", dateOfBirth: DateOfBirth(year: 1948, month: 3, day: 9))
        store.seedPresetTagsIfNeeded()
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suiteName)
    }

    private func tagID(_ name: String) throws -> UUID {
        try XCTUnwrap(store.tags.first { $0.name == name }?.id)
    }

    private let noon = Date(timeIntervalSince1970: 1_793_890_800) // an arbitrary fixed instant

    // MARK: Schema rules CloudKit depends on

    func testModelObeysCloudKitRules() {
        for entity in Schema.model.entities {
            XCTAssertTrue(entity.uniquenessConstraints.isEmpty, "\(entity.name ?? "") has a unique constraint")
            for attribute in entity.attributesByName.values {
                XCTAssertTrue(attribute.isOptional || attribute.defaultValue != nil, "\(attribute.name) must be optional or defaulted")
            }
            for relationship in entity.relationshipsByName.values {
                XCTAssertTrue(relationship.isOptional, "\(relationship.name) must be optional")
                XCTAssertNotNil(relationship.inverseRelationship, "\(relationship.name) needs an inverse")
                XCTAssertNotEqual(relationship.deleteRule, .denyDeleteRule)
                XCTAssertFalse(relationship.isOrdered)
            }
        }
    }

    /// A tripwire: if this fails, the schema changed. Confirm the change is additive
    /// (see the header of Schema.swift), redeploy the CloudKit schema, then update the list.
    func testSchemaHasNotChangedByAccident() {
        var names: [String] = []
        for entity in Schema.model.entities {
            for property in entity.properties {
                let encrypted = (property as? NSAttributeDescription)?.allowsCloudEncryption == true
                names.append("\(entity.name ?? "").\(property.name)\(encrypted ? "*" : "")")
            }
        }
        XCTAssertEqual(names.sorted(), [
            "Entry.createdAt", "Entry.createdByName*", "Entry.createdByUserID", "Entry.deletedAt", "Entry.id",
            "Entry.lastEditedByName*", "Entry.lastEditedByUserID", "Entry.measurements", "Entry.modifiedAt",
            "Entry.note*", "Entry.patient", "Entry.timestamp*",
            "Measurement.createdAt", "Measurement.entry", "Measurement.id", "Measurement.kind",
            "Measurement.secondaryValue*", "Measurement.tags", "Measurement.value*",
            "Patient.createdAt", "Patient.dateOfBirth*", "Patient.entries", "Patient.id", "Patient.name*", "Patient.tags",
            "Tag.createdAt", "Tag.id", "Tag.isHidden", "Tag.isPreset", "Tag.measurements", "Tag.name*", "Tag.patient", "Tag.sortOrder"
        ])
    }

    // MARK: Entries

    func testSaveAnySubsetAndReadBack() throws {
        let id = try store.save(EntryDraft(id: nil, timestamp: noon, readings: Readings(weight: 182.4), tagIDs: [], note: " after walk "))
        let record = try XCTUnwrap(store.record(id: id))
        XCTAssertEqual(record.readings, Readings(weight: 182.4))
        XCTAssertEqual(record.note, "after walk")
        XCTAssertEqual(record.timestamp, noon)
        XCTAssertEqual(record.createdBy, "Mary")
        XCTAssertEqual(record.lastEditedBy, "Mary")
        XCTAssertEqual(store.entries.count, 1)
    }

    func testTagsAreStoredOnEachMeasurement() throws {
        let tags: Set<UUID> = [try tagID("Morning"), try tagID("Fasting")]
        let readings = Readings(bloodPressure: BloodPressure(systolic: 128, diastolic: 76), glucose: 104)
        let id = try store.save(EntryDraft(id: nil, timestamp: noon, readings: readings, tagIDs: tags, note: ""))
        let record = try XCTUnwrap(store.record(id: id))
        XCTAssertEqual(record.tags[.bloodPressure], ["Fasting", "Morning"])
        XCTAssertEqual(record.tags[.glucose], ["Fasting", "Morning"])
        XCTAssertNil(record.tags[.pulse])
        XCTAssertEqual(store.tagIDs(forEntry: id), tags)
    }

    func testEditChangesEveryFieldIncludingTimeAndRecordsEditor() throws {
        let id = try store.save(EntryDraft(id: nil, timestamp: noon, readings: Readings(pulse: 64, weight: 182), tagIDs: [], note: ""))
        identity.displayName = "Anna"
        let later = noon.addingTimeInterval(-86_400)
        let edited = Readings(bloodPressure: BloodPressure(systolic: 130, diastolic: 80), pulse: 66)
        try store.save(EntryDraft(id: id, timestamp: later, readings: edited, tagIDs: [try tagID("Evening")], note: "fixed"))

        let record = try XCTUnwrap(store.record(id: id))
        XCTAssertEqual(record.readings, edited, "weight was cleared, BP added, pulse changed")
        XCTAssertEqual(record.timestamp, later)
        XCTAssertEqual(record.note, "fixed")
        XCTAssertEqual(record.tags[.pulse], ["Evening"])
        XCTAssertEqual(record.createdBy, "Mary")
        XCTAssertEqual(record.lastEditedBy, "Anna")
        XCTAssertEqual(store.entries.count, 1, "editing must not create a second entry")
    }

    func testEditKeepsAReadingAddedElsewhereWhileTheFormWasOpen() throws {
        let id = try store.save(EntryDraft(id: nil, timestamp: noon, readings: Readings(pulse: 64), tagIDs: [], note: ""))
        // Another device adds a weight to the same entry while this device's edit form is open.
        try store.save(EntryDraft(id: id, timestamp: noon, readings: Readings(pulse: 64, weight: 182.4), tagIDs: [], note: ""))
        // The open form only ever showed the pulse.
        try store.save(EntryDraft(id: id, timestamp: noon, readings: Readings(pulse: 66), tagIDs: [], note: "",
                                  shownKinds: [.pulse]))

        let record = try XCTUnwrap(store.record(id: id))
        XCTAssertEqual(record.readings.pulse, 66)
        XCTAssertEqual(record.readings.weight, 182.4, "a reading the form never showed must not be deleted")
    }

    func testEditStillRemovesAReadingTheFormShowedAndTheUserCleared() throws {
        let id = try store.save(EntryDraft(id: nil, timestamp: noon, readings: Readings(pulse: 64, weight: 182), tagIDs: [], note: ""))
        try store.save(EntryDraft(id: id, timestamp: noon, readings: Readings(pulse: 64), tagIDs: [], note: "",
                                  shownKinds: [.pulse, .weight]))
        XCTAssertNil(try XCTUnwrap(store.record(id: id)).readings.weight)
    }

    @MainActor
    func testEditFormAsksBeforeSavingOverAChangeFromAnotherDevice() throws {
        let id = try store.save(EntryDraft(id: nil, timestamp: noon, readings: Readings(pulse: 64), tagIDs: [], note: ""), now: noon)
        let model = EntryFormModel(editing: try XCTUnwrap(store.record(id: id)), tagIDs: [])
        identity.displayName = "Anna"
        try store.save(EntryDraft(id: id, timestamp: noon, readings: Readings(pulse: 64, weight: 182.4), tagIDs: [], note: "from iPad"),
                       now: noon.addingTimeInterval(60))

        model.saveTapped(store: store)
        guard case .changedElsewhere(let message) = model.question else {
            return XCTFail("expected the changed-elsewhere question, got \(String(describing: model.question))")
        }
        XCTAssertTrue(message.contains("Anna"))
        XCTAssertNil(model.lastSaved, "nothing is saved until the person chooses")

        model.confirmQuestion(store: store)
        XCTAssertNotNil(model.lastSaved)
        XCTAssertEqual(try XCTUnwrap(store.record(id: id)).readings.weight, 182.4, "the weight added on the iPad is kept")
    }

    @MainActor
    func testEditFormSavesWithoutAskingWhenNothingChangedElsewhere() throws {
        let id = try store.save(EntryDraft(id: nil, timestamp: noon, readings: Readings(pulse: 64), tagIDs: [], note: ""), now: noon)
        let model = EntryFormModel(editing: try XCTUnwrap(store.record(id: id)), tagIDs: [])
        model.saveTapped(store: store)
        XCTAssertNil(model.question)
        XCTAssertNotNil(model.lastSaved)
    }

    func testSeveralEntriesOnOneDay() throws {
        try store.save(EntryDraft(id: nil, timestamp: noon, readings: Readings(pulse: 64), tagIDs: [], note: ""))
        try store.save(EntryDraft(id: nil, timestamp: noon.addingTimeInterval(3600), readings: Readings(pulse: 70), tagIDs: [], note: ""))
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        XCTAssertEqual(store.entries(onSameDayAs: noon, calendar: utc).count, 2)
        XCTAssertEqual(store.entries.first?.readings.pulse, 70, "newest first")
    }

    // MARK: Soft delete

    func testDeleteIsSoftAndRestorable() throws {
        let id = try store.save(EntryDraft(id: nil, timestamp: noon, readings: Readings(pulse: 64), tagIDs: [], note: ""))
        try store.softDelete(id: id)
        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertEqual(store.recentlyDeleted.map(\.id), [id])
        XCTAssertEqual(store.allRecords().count, 1, "the entry is still in the database")

        try store.restore(id: id)
        XCTAssertEqual(store.entries.map(\.id), [id])
        XCTAssertTrue(store.recentlyDeleted.isEmpty)
    }

    func testAfterThirtyDaysDeletedEntriesAreHiddenButNeverErased() throws {
        let id = try store.save(EntryDraft(id: nil, timestamp: noon, readings: Readings(pulse: 64), tagIDs: [], note: ""))
        let deletedAt = Date()
        try store.softDelete(id: id, now: deletedAt)
        store.reload(now: deletedAt.addingTimeInterval(31 * 86_400))
        XCTAssertTrue(store.recentlyDeleted.isEmpty)
        XCTAssertTrue(store.entries.isEmpty)
        let kept = try XCTUnwrap(store.allRecords().first)
        XCTAssertEqual(kept.id, id)
        XCTAssertNotNil(kept.deletedAt)
    }

    // MARK: Tags

    func testPresetsAreSeededOnce() {
        XCTAssertEqual(store.tags.map(\.name), PresetTags.names)
        store.seedPresetTagsIfNeeded()
        XCTAssertEqual(store.tags.count, PresetTags.names.count)
    }

    func testRenamingATagUpdatesPastEntries() throws {
        let morning = try tagID("Morning")
        let id = try store.save(EntryDraft(id: nil, timestamp: noon, readings: Readings(pulse: 64), tagIDs: [morning], note: ""))
        try store.renameTag(id: morning, to: "On waking")
        XCTAssertEqual(store.record(id: id)?.tags[.pulse], ["On waking"])
        XCTAssertThrowsError(try store.renameTag(id: morning, to: "fasting"), "names must stay unique")
    }

    func testHidingATagKeepsItOnPastEntries() throws {
        let morning = try tagID("Morning")
        let id = try store.save(EntryDraft(id: nil, timestamp: noon, readings: Readings(pulse: 64), tagIDs: [morning], note: ""))
        try store.setTagHidden(id: morning, hidden: true)
        XCTAssertFalse(store.visibleTags.contains { $0.id == morning })
        XCTAssertEqual(store.record(id: id)?.tags[.pulse], ["Morning"])
        // Adding a tag with the same name brings the hidden one back instead of making a twin.
        XCTAssertEqual(try store.addTag(named: "morning"), morning)
        XCTAssertTrue(store.visibleTags.contains { $0.id == morning })
    }

    // MARK: CSV through the database

    func testExportThenReimportAddsNothing() throws {
        let tags: Set<UUID> = [try tagID("Morning")]
        try store.save(EntryDraft(id: nil, timestamp: noon, readings: Readings(bloodPressure: BloodPressure(systolic: 128, diastolic: 76)), tagIDs: tags, note: "a, b"))
        let deleted = try store.save(EntryDraft(id: nil, timestamp: noon.addingTimeInterval(60), readings: Readings(glucose: 104), tagIDs: [], note: ""))
        try store.softDelete(id: deleted)

        let csv = BackupCSV.encode(store.allRecords(), calendar: .current)
        let plan = ImportPlan.make(rows: try BackupCSV.decode(csv, calendar: .current), existing: store.allRecords())
        XCTAssertTrue(plan.new.isEmpty)
        XCTAssertEqual(plan.duplicates.count, 2)
    }

    func testRestoreFromCSVIntoAnEmptyDatabase() throws {
        let tags: Set<UUID> = [try tagID("Morning")]
        try store.save(EntryDraft(id: nil, timestamp: noon, readings: Readings(bloodPressure: BloodPressure(systolic: 128, diastolic: 76), weight: 182.4), tagIDs: tags, note: "line one\nline two"))
        try store.save(EntryDraft(id: nil, timestamp: noon.addingTimeInterval(86_400), readings: Readings(glucose: 104), tagIDs: [], note: ""))
        let original = store.allRecords().sorted { $0.timestamp < $1.timestamp }
        let csv = BackupCSV.encode(original, calendar: .current)

        // A brand-new, empty database: the "recover without iCloud" path.
        let fresh = Store(persistence: PersistenceController(inMemory: true), identity: identity, defaults: defaults)
        let plan = ImportPlan.make(rows: try BackupCSV.decode(csv, calendar: .current), existing: fresh.allRecords())
        XCTAssertEqual(plan.new.count, 2)
        try fresh.importRecords(plan.new)

        let restored = fresh.allRecords().sorted { $0.timestamp < $1.timestamp }
        XCTAssertEqual(restored.map(\.id), original.map(\.id))
        XCTAssertEqual(restored.map(\.readings), original.map(\.readings))
        XCTAssertEqual(restored.map(\.note), original.map(\.note))
        XCTAssertEqual(restored.map(\.tags), original.map(\.tags))
        XCTAssertEqual(restored.map(\.timestamp), original.map(\.timestamp))

        // Importing the same file again changes nothing.
        let again = ImportPlan.make(rows: try BackupCSV.decode(csv, calendar: .current), existing: fresh.allRecords())
        XCTAssertTrue(again.new.isEmpty)
    }

    // MARK: Two devices set up before syncing

    func testDuplicateTagsMerge() throws {
        let morning = try tagID("Morning")
        // Simulate the other device's copy of "Morning" arriving by sync: same name, different object.
        let twin = try store.addTag(named: "Temporary")
        let id = try store.save(EntryDraft(id: nil, timestamp: noon, readings: Readings(pulse: 64), tagIDs: [twin], note: ""))
        try writeTagName("Morning", forTag: twin)

        store.mergeDuplicates()
        XCTAssertEqual(store.tags.filter { $0.name == "Morning" }.count, 1)
        XCTAssertEqual(store.tags.first { $0.name == "Morning" }?.id, morning, "the older tag wins")
        XCTAssertEqual(store.record(id: id)?.tags[.pulse], ["Morning"], "the entry keeps its tag")
    }

    /// Writes straight to the database, the way a sync merge does, skipping the store's uniqueness check.
    private func writeTagName(_ name: String, forTag id: UUID) throws {
        let request = NSFetchRequest<CDTag>(entityName: Schema.EntityName.tag)
        request.predicate = NSPredicate(format: "id == %@", id as CVarArg)
        let tag = try XCTUnwrap(try store.context.fetch(request).first)
        tag.name = name
        try store.context.save()
    }

    /// Puts an entry straight into the database, the way one arrives from iCloud.
    @discardableResult
    private func insertArrivedEntry(id: UUID, timestamp: Date, pulse: Int, patient: Bool = true) throws -> CDEntry {
        let entry = NSEntityDescription.insertNewObject(forEntityName: Schema.EntityName.entry, into: store.context) as! CDEntry
        entry.id = id
        entry.timestamp = timestamp
        entry.createdAt = timestamp
        entry.modifiedAt = timestamp
        let measurement = NSEntityDescription.insertNewObject(forEntityName: Schema.EntityName.measurement, into: store.context) as! CDMeasurement
        measurement.id = UUID()
        measurement.kind = MeasurementKind.pulse.rawValue
        measurement.value = NSNumber(value: pulse)
        measurement.createdAt = timestamp
        measurement.entry = entry
        if patient {
            let request = NSFetchRequest<CDPatient>(entityName: Schema.EntityName.patient)
            entry.patient = try store.context.fetch(request).first
        }
        try store.context.save()
        return entry
    }

    // MARK: Pre-TestFlight fixes

    func testImportSkipsAnEntryThatArrivedWhileThePreviewWasOpen() throws {
        let a = EntryRecord(timestamp: noon, readings: Readings(pulse: 64))
        let b = EntryRecord(timestamp: noon.addingTimeInterval(86_400), readings: Readings(pulse: 66))
        let csv = BackupCSV.encode([a, b], calendar: .current)
        let plan = ImportPlan.make(rows: try BackupCSV.decode(csv, calendar: .current), existing: store.allRecords())
        XCTAssertEqual(plan.new.count, 2)

        // Entry `a` comes down from iCloud before "Add 2 entries" is tapped.
        try insertArrivedEntry(id: a.id, timestamp: a.timestamp, pulse: 64)

        XCTAssertEqual(try store.importRecords(plan.new), 1)
        let all = store.allRecords()
        XCTAssertEqual(all.count, 2, "no second copy of the entry that arrived")
        XCTAssertEqual(Set(all.map(\.id)), [a.id, b.id])
    }

    func testYourNameCannotBeClearedSoEntriesAlwaysHaveAnAuthor() throws {
        XCTAssertFalse(identity.setDisplayName("   "))
        XCTAssertFalse(identity.setDisplayName(""))
        XCTAssertEqual(identity.displayName, "Mary")
        let id = try store.save(EntryDraft(id: nil, timestamp: noon, readings: Readings(pulse: 64), tagIDs: [], note: ""))
        XCTAssertEqual(store.record(id: id)?.createdBy, "Mary")

        XCTAssertTrue(identity.setDisplayName(" Anna "))
        XCTAssertEqual(identity.displayName, "Anna")
    }

    func testSavedConfirmationUsesTheBackdatedTime() throws {
        let model = EntryFormModel()
        let yesterdayEvening = Calendar.current.date(byAdding: .hour, value: -30, to: Date())!
        model.raw = RawReadings(pulse: "64")
        model.setTimestamp(yesterdayEvening)
        model.saveTapped(store: store)
        let saved = try XCTUnwrap(model.lastSaved)
        XCTAssertEqual(saved.time, yesterdayEvening)
        XCTAssertEqual(store.record(id: saved.id)?.timestamp, yesterdayEvening)
    }

    func testEditingAnImportedEntryKeepsItsLongNoteAndPerReadingTags() throws {
        let longNote = String(repeating: "visit summary ", count: 43) + "end" // over 600 characters
        XCTAssertGreaterThan(longNote.count, EntryFormModel.noteLimit)
        let imported = EntryRecord(
            timestamp: noon,
            readings: Readings(bloodPressure: BloodPressure(systolic: 128, diastolic: 76), weight: 182),
            tags: [.bloodPressure: ["Morning"], .weight: ["Fasting"]],
            note: longNote
        )
        try store.importRecords([imported])

        let model = EntryFormModel(editing: try XCTUnwrap(store.record(id: imported.id)), tagIDs: store.tagIDs(forEntry: imported.id))
        model.raw[.weight] = "181.6"
        model.saveTapped(store: store)
        XCTAssertNotNil(model.lastSaved)

        let edited = try XCTUnwrap(store.record(id: imported.id))
        XCTAssertEqual(edited.readings.weight, 181.6)
        XCTAssertEqual(edited.note, longNote, "the note is not cut to 500 characters")
        XCTAssertEqual(edited.tags[.bloodPressure], ["Morning"], "tags untouched in the edit stay per reading")
        XCTAssertEqual(edited.tags[.weight], ["Fasting"])

        // Changing the tags still applies the chosen tags to every reading (phase 1 rule).
        let edit2 = EntryFormModel(editing: edited, tagIDs: store.tagIDs(forEntry: imported.id))
        edit2.toggleTag(try tagID("Evening"))
        edit2.saveTapped(store: store)
        XCTAssertEqual(store.record(id: imported.id)?.tags[.weight], ["Fasting", "Morning", "Evening"])
    }

    func testImportWordingCountsDeletedEntriesSeparately() {
        XCTAssertEqual(ImportScreen.finishedText(live: 95, deleted: 5), "95 entries were added, plus 5 deleted entries kept as deleted.")
        XCTAssertEqual(ImportScreen.finishedText(live: 1, deleted: 0), "1 entry was added.")
        XCTAssertEqual(ImportScreen.addButtonText(live: 95, deleted: 5), "Add 95 entries")
        XCTAssertEqual(ImportScreen.addButtonText(live: 0, deleted: 2), "Add 2 deleted entries")
    }

    func testHiddenPresetStaysHiddenWhenANewDevicesCopyIsMerged() throws {
        let evening = try tagID("Evening")
        try store.setTagHidden(id: evening, hidden: true)

        // A new device made its own visible "Evening" preset (same fixed id, newer) before iCloud's arrived.
        let copy = NSEntityDescription.insertNewObject(forEntityName: Schema.EntityName.tag, into: store.context) as! CDTag
        copy.id = evening
        copy.name = "Evening"
        copy.isPreset = true
        copy.isHidden = false
        copy.sortOrder = 4
        copy.createdAt = Date().addingTimeInterval(3600)
        try store.context.save()

        store.mergeDuplicates()
        let matches = store.tags.filter { $0.id == evening }
        XCTAssertEqual(matches.count, 1)
        XCTAssertEqual(matches.first?.isHidden, true, "the oldest copy wins, so it stays hidden")
    }

    func testEntriesWithoutAPatientAreLinkedToThePatient() throws {
        let entry = try insertArrivedEntry(id: UUID(), timestamp: noon, pulse: 64, patient: false)
        let deleted = try insertArrivedEntry(id: UUID(), timestamp: noon, pulse: 70, patient: false)
        deleted.deletedAt = noon
        try store.context.save()
        XCTAssertNil(entry.patient)

        store.mergeDuplicates()
        XCTAssertNotNil(entry.patient)
        XCTAssertNotNil(deleted.patient, "deleted entries are linked too")
        XCTAssertEqual(entry.patient?.id, Store.primaryPatientID)
    }
}

final class SyncStatusTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 2_000_000)

    private func status(
        account: CKAccountStatus = .available, online: Bool = true, exporting: Bool = false,
        problem: SyncMonitor.Problem? = nil, changed: TimeInterval? = nil, exported: TimeInterval? = nil
    ) -> SyncMonitor.Status {
        SyncMonitor.evaluate(
            account: account, isOnline: online, exportInProgress: exporting, lastExportProblem: problem,
            lastLocalChange: changed.map { now.addingTimeInterval($0) },
            lastSuccessfulExport: exported.map { now.addingTimeInterval($0) },
            now: now, grace: 90
        )
    }

    func testBackedUpOnlyWhenUploadIsNewerThanLastSave() {
        XCTAssertEqual(status(changed: -600, exported: -500), .backedUp)
        XCTAssertEqual(status(changed: -10, exported: -500), .backingUp)
        XCTAssertEqual(status(changed: -600, exported: -900), .notBackedUp(.failing))
        XCTAssertEqual(status(exporting: true, changed: -600, exported: -900), .backingUp)
        XCTAssertEqual(status(), .backedUp, "nothing saved yet means nothing is waiting")
    }

    func testAccountProblemsAlwaysWin() {
        XCTAssertEqual(status(account: .noAccount, changed: -600, exported: -500), .notBackedUp(.signedOut))
        XCTAssertEqual(status(account: .restricted), .notBackedUp(.restricted))
        XCTAssertEqual(status(account: .temporarilyUnavailable), .notBackedUp(.accountUnavailable))
        XCTAssertEqual(status(account: .couldNotDetermine), .checking)
        XCTAssertEqual(status(account: .couldNotDetermine, online: false), .notBackedUp(.offline))
    }

    /// A save made while an upload is already running is not in that upload.
    func testSaveDuringAnUploadIsNotBackedUpByThatUpload() {
        // Upload started 20 s ago and finished 5 s ago; the save happened 10 s ago, in between.
        XCTAssertNotEqual(status(changed: -10, exported: -20), .backedUp)
        XCTAssertEqual(status(changed: -10, exported: -20), .backingUp)
        XCTAssertEqual(status(online: false, changed: -10, exported: -20), .notBackedUp(.offline))
        XCTAssertEqual(status(problem: .failing, changed: -10, exported: -20), .notBackedUp(.failing))
    }

    @MainActor
    func testSuccessfulUploadIsRecordedByItsStartTime() async {
        let suite = "SyncStatusTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let monitor = SyncMonitor(containerIdentifier: "iCloud.example.test", defaults: defaults)
        let started = now.addingTimeInterval(-20)
        monitor.handle(type: .export, started: started, finished: now.addingTimeInterval(-5), succeeded: true, error: nil)
        XCTAssertEqual(defaults.double(forKey: "sync.lastSuccessfulExport"), started.timeIntervalSince1970)
    }

    func testStorageFullAndOffline() {
        XCTAssertEqual(status(problem: .storageFull, changed: -600, exported: -500), .notBackedUp(.storageFull))
        XCTAssertEqual(status(online: false, changed: -10, exported: -500), .notBackedUp(.offline))
        XCTAssertEqual(status(online: false, changed: -600, exported: -500), .backedUp)
    }

    func testStorageFullIsFoundInsidePartialFailure() {
        let quota = NSError(domain: CKErrorDomain, code: CKError.Code.quotaExceeded.rawValue)
        let partial = NSError(domain: CKErrorDomain, code: CKError.Code.partialFailure.rawValue,
                              userInfo: [CKPartialErrorsByItemIDKey: ["a" as AnyHashable: quota as Error]])
        XCTAssertEqual(SyncMonitor.problem(from: quota), .storageFull)
        XCTAssertEqual(SyncMonitor.problem(from: partial), .storageFull)
        XCTAssertNil(SyncMonitor.problem(from: nil))
    }

    func testStatusWording() {
        XCTAssertEqual(SyncMonitor.Status.backedUp.headline, "Backed up")
        XCTAssertEqual(SyncMonitor.Status.notBackedUp(.storageFull).headline, "Not backed up - check iCloud")
    }
}
