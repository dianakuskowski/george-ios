import GeorgeCore
import SwiftUI

/// Edit any field of a saved entry, including its date and time.
struct EntryEditScreen: View {
    let entryID: UUID
    @EnvironmentObject private var store: Store

    var body: some View {
        if let record = store.record(id: entryID), !record.isDeleted {
            EntryEditForm(record: record, tagIDs: store.tagIDs(forEntry: entryID))
                // Rebuild the form only if a different entry is shown, not on every sync.
                .id(entryID)
        } else {
            ContentUnavailableView(
                "This entry is not here any more",
                systemImage: "questionmark.folder",
                description: Text("It may have been deleted. Look in Recently Deleted to bring it back.")
            )
        }
    }
}

private struct EntryEditForm: View {
    let record: EntryRecord
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: EntryFormModel
    @FocusState private var focus: ReadingField?
    @FocusState private var noteFocused: Bool
    @State private var confirmingDelete = false
    @State private var errorMessage: String?

    private let layout = EntryFormLayout.standard
    /// The tags the entry had when this screen opened.
    private let originalTagIDs: Set<UUID>

    init(record: EntryRecord, tagIDs: Set<UUID>) {
        self.record = record
        originalTagIDs = tagIDs
        _model = StateObject(wrappedValue: EntryFormModel(editing: record, tagIDs: tagIDs))
    }

    /// Visible tags, plus any hidden tag this entry had when opened, so it can be removed and,
    /// if that was a slip, put back again.
    private var offeredTags: [TagInfo] {
        store.tags.filter { !$0.isHidden || originalTagIDs.contains($0.id) || model.selectedTagIDs.contains($0.id) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                EntryFormView(model: model, layout: layout, tags: offeredTags, focus: $focus, noteFocus: $noteFocused)

                VStack(alignment: .leading, spacing: 4) {
                    Text(audit("Created", by: record.createdBy, at: record.createdAt))
                    Text(audit("Last edited", by: record.lastEditedBy, at: record.modifiedAt))
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)

                Button(role: .destructive) {
                    confirmingDelete = true
                } label: {
                    Label("Delete this entry", systemImage: "trash")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
            }
            .padding()
            .readableWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            if KeyboardControls.isShown(focus: focus, noteFocused: noteFocused) {
                KeyboardControls(layout: layout, focus: $focus, noteFocus: $noteFocused)
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                    .readableWidth()
                    .background(.bar)
            }
        }
        .navigationTitle("Edit entry")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { model.saveTapped(store: store) }
                    .font(.headline)
            }
        }
        .modifier(EntrySaveDialogs(model: model, store: store))
        .onChange(of: model.lastSaved) { _, saved in
            if saved != nil {
                AccessibilityNotification.Announcement("Changes saved").post()
                dismiss()
            }
        }
        .alert("Delete this entry?", isPresented: $confirmingDelete) {
            Button("Delete", role: .destructive) {
                do {
                    try store.softDelete(id: record.id)
                    dismiss()
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You can bring it back from Recently Deleted for \(SoftDelete.recoveryDays) days.")
        }
        .alert("Something went wrong", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func audit(_ verb: String, by name: String, at date: Date) -> String {
        let when = date.formatted(date: .abbreviated, time: .shortened)
        return name.isEmpty ? "\(verb) \(when)" : "\(verb) by \(name), \(when)"
    }
}
