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

        var id: String {
            switch self {
            case .unusualValues: return "unusual"
            case .alreadyHasEntryThatDay: return "sameDay"
            }
        }

        var title: String {
            switch self {
            case .unusualValues: return "Did you mean this?"
            case .alreadyHasEntryThatDay: return "Add another entry?"
            }
        }

        var message: String {
            switch self {
            case .unusualValues(let warnings):
                return ValidationWarning.combinedMessage(warnings)
            case .alreadyHasEntryThatDay(let description):
                return description
            }
        }

        var confirmLabel: String {
            switch self {
            case .unusualValues: return "Yes, save it"
            case .alreadyHasEntryThatDay: return "Add another"
            }
        }

        var cancelLabel: String {
            switch self {
            case .unusualValues: return "Go back and check"
            case .alreadyHasEntryThatDay: return "Cancel"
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
    private var acceptedUnusual = false
    private var acceptedSameDay = false

    /// New entry.
    init() {
        editingID = nil
        originalNote = ""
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
        proceed(store: store, calendar: calendar)
    }

    /// "Yes, save it" / "Add another" in a question.
    func confirmQuestion(store: Store, calendar: Calendar = .current) {
        switch question {
        case .some(.unusualValues): acceptedUnusual = true
        case .some(.alreadyHasEntryThatDay): acceptedSameDay = true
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

        let draft = EntryDraft(
            id: editingID,
            timestamp: when,
            readings: readings,
            tagIDs: selectedTagIDs,
            note: String(note.prefix(noteCharacterLimit))
        )
        do {
            let id = try store.save(draft, now: now)
            // The reading's own time, so a backdated entry confirms the date and time it was saved for.
            lastSaved = Saved(id: id, time: when)
        } catch {
            blockedMessage = "That could not be saved. Please try again.\n\n\(error.localizedDescription)"
        }
    }
}
