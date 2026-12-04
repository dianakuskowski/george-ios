import Foundation
import GeorgeCore

/// The state behind the entry form, for both new entries and edits.
/// It knows nothing about layout or field order (see `EntryFormLayout`) and reaches the
/// database only through `Store.save`.
@MainActor
final class EntryFormModel: ObservableObject {
    /// A question that must be answered before saving. Never a hard block.
    enum Question: Identifiable {
        case unusualValues([ValidationWarning])
        case alreadyHasEntryThatDay(String)
        /// The entry was saved elsewhere (another device) after this form opened.
        case changedElsewhere(String)

        var id: String {
            switch self {
            case .unusualValues: return "unusual"
            case .alreadyHasEntryThatDay: return "sameDay"
            case .changedElsewhere: return "changedElsewhere"
            }
        }

        var title: String {
            switch self {
            case .unusualValues: return "Did you mean this?"
            case .alreadyHasEntryThatDay: return "Add another entry?"
            case .changedElsewhere: return "Changed on another device"
            }
        }

        var message: String {
            switch self {
            case .unusualValues(let warnings):
                return ValidationWarning.combinedMessage(warnings)
            case .alreadyHasEntryThatDay(let description), .changedElsewhere(let description):
                return description
            }
        }

        var confirmLabel: String {
            switch self {
            case .unusualValues: return "Yes, save it"
            case .alreadyHasEntryThatDay: return "Add another"
            case .changedElsewhere: return "Save my changes"
            }
        }

        var cancelLabel: String {
            switch self {
            case .unusualValues: return "Go back and check"
            case .alreadyHasEntryThatDay, .changedElsewhere: return "Cancel"
            }
        }
    }

    struct Saved: Equatable {
        let id: UUID
        /// The entry's date and time (not the moment Save was tapped).
        let time: Date
    }

    static let noteLimit = 500

    @Published var raw = RawReadings()
    @Published var timestamp = Date()
    /// False until she changes the date or time; a new entry then uses the moment Save is tapped.
    @Published var timestampEdited = false
    @Published var selectedTagIDs: Set<UUID> = []
    @Published var note = ""

    @Published var question: Question?
    @Published var blockedMessage: String?
    @Published private(set) var lastSaved: Saved?

    let editingID: UUID?
    /// The note as it was when an edit began. An imported note may be longer than `noteLimit`;
    /// it is never cut short just because another field was changed.
    let originalNote: String
    /// When editing: the entry's last-saved time and the readings it showed when the form opened.
    private(set) var originalModifiedAt: Date?
    let shownKinds: Set<MeasurementKind>?
    private var acceptedUnusual = false
    private var acceptedSameDay = false
    private var acceptedChangedElsewhere = false

    /// New entry.
    init() {
        editingID = nil
        originalNote = ""
        originalModifiedAt = nil
        shownKinds = nil
    }

    /// Editing an existing entry.
    init(editing record: EntryRecord, tagIDs: Set<UUID>) {
        editingID = record.id
        raw = RawReadings(record.readings)
        timestamp = record.timestamp
        timestampEdited = true
        selectedTagIDs = tagIDs
        note = record.note
        originalNote = record.note
        originalModifiedAt = record.modifiedAt
        shownKinds = Set(record.readings.kinds)
    }

    /// New typing stops at 500 characters, but an existing longer note keeps its full length.
    var noteCharacterLimit: Int { max(Self.noteLimit, originalNote.count) }

    var isEditing: Bool { editingID != nil }

    func setTimestamp(_ date: Date) {
        timestamp = date
        timestampEdited = true
    }

    func toggleTag(_ id: UUID) {
        if selectedTagIDs.contains(id) { selectedTagIDs.remove(id) } else { selectedTagIDs.insert(id) }
    }

    /// For a new entry that has not had its time changed, keep the displayed time current.
    func refreshClock(now: Date = Date()) {
        if !isEditing && !timestampEdited { timestamp = now }
    }

    func reset(now: Date = Date()) {
        raw = RawReadings()
        timestamp = now
        timestampEdited = false
        selectedTagIDs = []
        note = ""
        question = nil
        blockedMessage = nil
    }

    // MARK: Saving

    /// The Save button.
    func saveTapped(store: Store, calendar: Calendar = .current) {
        acceptedUnusual = false
        acceptedSameDay = false
        acceptedChangedElsewhere = false
        proceed(store: store, calendar: calendar)
    }

    /// "Yes, save it" / "Add another" / "Save my changes" in a question.
    func confirmQuestion(store: Store, calendar: Calendar = .current) {
        switch question {
        case .some(.unusualValues): acceptedUnusual = true
        case .some(.alreadyHasEntryThatDay): acceptedSameDay = true
        case .some(.changedElsewhere): acceptedChangedElsewhere = true
        case .none: return
        }
        question = nil
        proceed(store: store, calendar: calendar)
    }

    private func proceed(store: Store, calendar: Calendar) {
        let readings: Readings
        switch Validator.validate(raw) {
        case .blocked(let problem):
            blockedMessage = problem.message
            return
        case .ok(let parsed, let warnings):
            if !warnings.isEmpty && !acceptedUnusual {
                question = .unusualValues(warnings)
                return
            }
            readings = parsed
        }

        let now = Date()
        let when = (isEditing || timestampEdited) ? timestamp : now

        if !isEditing && !acceptedSameDay, let existing = store.entries(onSameDayAs: when, calendar: calendar).first {
            let day = calendar.isDateInToday(when) ? "today" : when.formatted(date: .abbreviated, time: .omitted)
            let time = existing.timestamp.formatted(date: .omitted, time: .shortened)
            // The title and the "Add another" button already ask the question; the message stays short
            // so it fits in the alert at the largest text sizes.
            question = .alreadyHasEntryThatDay("There is already an entry for \(day), at \(time).")
            return
        }

        if let editingID, !acceptedChangedElsewhere {
            guard let latest = store.record(id: editingID) else {
                blockedMessage = StoreError.notFound.localizedDescription
                return
            }
            if latest.modifiedAt != originalModifiedAt {
                let who = latest.lastEditedBy.isEmpty ? "" : " by \(latest.lastEditedBy)"
                question = .changedElsewhere(
                    "This entry was changed\(who) after you opened it. Saving replaces those changes. Readings added there are kept. To see them first, tap Cancel, go back and open the entry again."
                )
                return
            }
        }

        let draft = EntryDraft(
            id: editingID,
            timestamp: when,
            readings: readings,
            tagIDs: selectedTagIDs,
            note: String(note.prefix(noteCharacterLimit)),
            shownKinds: shownKinds
        )
        do {
            let id = try store.save(draft, now: now)
            // This form's own save is not a change from elsewhere.
            if isEditing { originalModifiedAt = store.record(id: id)?.modifiedAt }
            // The reading's own time, so a backdated entry confirms the date and time it was saved for.
            lastSaved = Saved(id: id, time: when)
        } catch {
            blockedMessage = "That could not be saved. Please try again.\n\n\(error.localizedDescription)"
        }
    }
}
