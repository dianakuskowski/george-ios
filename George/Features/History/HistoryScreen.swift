import GeorgeCore
import SwiftUI

/// Every entry, grouped by local day, newest first.
struct HistoryScreen: View {
    @EnvironmentObject private var store: Store
    @State private var justDeleted: EntryRecord?
    @State private var hideUndoTask: Task<Void, Never>?
    @State private var errorMessage: String?

    private struct Day: Identifiable {
        let id: Date
        let entries: [EntryRecord]
    }

    private var days: [Day] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: store.entries) { PeriodMath.dayStart(of: $0.timestamp, calendar: calendar) }
        return grouped.keys.sorted(by: >).map { day in
            Day(id: day, entries: (grouped[day] ?? []).sorted { $0.timestamp > $1.timestamp })
        }
    }

    var body: some View {
        List {
            if store.entries.isEmpty {
                ContentUnavailableView(
                    "No readings yet",
                    systemImage: "list.bullet",
                    description: Text("Readings you save will appear here.")
                )
            }
            ForEach(days) { day in
                Section {
                    ForEach(day.entries) { record in
                        NavigationLink {
                            EntryEditScreen(entryID: record.id)
                        } label: {
                            EntryRow(record: record)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                delete(record)
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                } header: {
                    Text(day.id.formatted(date: .complete, time: .omitted))
                        .font(.headline)
                }
            }
            Section {
                NavigationLink {
                    RecentlyDeletedScreen()
                } label: {
                    Label("Recently Deleted", systemImage: "trash")
                }
            }
        }
        .navigationTitle("History")
        .safeAreaInset(edge: .bottom) {
            if let justDeleted {
                UndoBanner(message: "Entry deleted") { undo(justDeleted) }
                    .readableWidth()
            }
        }
        .alert("Something went wrong", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func delete(_ record: EntryRecord) {
        do {
            try store.softDelete(id: record.id)
            withAnimation { justDeleted = record }
            AccessibilityNotification.Announcement("Entry deleted. Undo is available at the bottom of the screen, and in Recently Deleted.").post()
            hideUndoTask?.cancel()
            hideUndoTask = Task {
                try? await Task.sleep(for: .seconds(12))
                guard !Task.isCancelled else { return }
                withAnimation { justDeleted = nil }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func undo(_ record: EntryRecord) {
        do {
            try store.restore(id: record.id)
            hideUndoTask?.cancel()
            withAnimation { justDeleted = nil }
            AccessibilityNotification.Announcement("Entry restored").post()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Entries deleted in the last 30 days. Older ones are hidden but never erased:
/// they remain in iCloud and in the CSV backups, marked as deleted.
struct RecentlyDeletedScreen: View {
    @EnvironmentObject private var store: Store
    @State private var errorMessage: String?

    var body: some View {
        List {
            if store.recentlyDeleted.isEmpty {
                ContentUnavailableView(
                    "Nothing deleted recently",
                    systemImage: "trash",
                    description: Text("Entries you delete can be brought back from here for \(SoftDelete.recoveryDays) days.")
                )
            } else {
                Section {
                    ForEach(store.recentlyDeleted) { record in
                        VStack(alignment: .leading, spacing: 10) {
                            EntryRow(record: record, showsDate: true)
                            Button {
                                do { try store.restore(id: record.id) } catch { errorMessage = error.localizedDescription }
                            } label: {
                                Label("Restore", systemImage: "arrow.uturn.backward")
                                    .font(.headline)
                            }
                            .buttonStyle(.bordered)
                            .accessibilityLabel("Restore entry from \(record.timestamp.formatted(date: .abbreviated, time: .shortened))")
                        }
                    }
                } footer: {
                    Text("Deleted entries can be restored for \(SoftDelete.recoveryDays) days.")
                }
            }
        }
        .navigationTitle("Recently Deleted")
        .alert("Something went wrong", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }
}
