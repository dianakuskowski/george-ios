import GeorgeCore
import SwiftUI

/// The screen the app opens to: add a reading.
struct EntryScreen: View {
    @EnvironmentObject private var store: Store
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var model = EntryFormModel()
    @FocusState private var focus: ReadingField?
    @FocusState private var noteFocused: Bool
    @State private var savedAt: Date?
    @State private var hideSavedTask: Task<Void, Never>?
    @State private var saveCount = 0

    private let layout = EntryFormLayout.standard

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                SyncStatusBar()
                EntryFormView(model: model, layout: layout, tags: store.visibleTags, focus: $focus, noteFocus: $noteFocused)
            }
            .padding()
            .readableWidth()
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                // Shown just above Save, where it is always on screen and never covers the backup status.
                if let savedAt {
                    SavedConfirmation(time: savedAt)
                        .allowsHitTesting(false)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                if KeyboardControls.isShown(focus: focus, noteFocused: noteFocused) {
                    KeyboardControls(layout: layout, focus: $focus, noteFocus: $noteFocused)
                }
                Button {
                    model.saveTapped(store: store)
                } label: {
                    Text("Save")
                        .font(.title2.bold())
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
            .readableWidth()
            .background(.bar)
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .modifier(EntrySaveDialogs(model: model, store: store))
        .sensoryFeedback(.success, trigger: saveCount)
        .onChange(of: model.lastSaved) { _, saved in
            guard let saved else { return }
            showSaved(at: saved.time)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.refreshClock() }
        }
        .onAppear {
            model.refreshClock()
            if layout.focusesFirstFieldOnOpen, model.raw.isBlank, savedAt == nil {
                focus = layout.focusOrder.first
            }
        }
    }

    private var title: String {
        let name = store.patient?.name ?? ""
        return name.isEmpty ? "New reading" : "New reading for \(name)"
    }

    private func showSaved(at time: Date) {
        focus = nil
        noteFocused = false
        model.reset()
        withAnimation { savedAt = time }
        saveCount += 1
        AccessibilityNotification.Announcement("Saved").post()
        hideSavedTask?.cancel()
        hideSavedTask = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            withAnimation { savedAt = nil }
        }
    }
}

/// Unmissable confirmation after each save. Shows no reading values.
private struct SavedConfirmation: View {
    let time: Date

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .font(.largeTitle)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Saved").font(.title2.bold())
                Text(Calendar.current.isDateInToday(time)
                     ? time.formatted(date: .omitted, time: .shortened)
                     : time.formatted(date: .abbreviated, time: .shortened))
                    .font(.headline)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding(16)
        .frame(maxWidth: 700)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(red: 0.05, green: 0.45, blue: 0.2)))
        .accessibilityElement(children: .combine)
    }
}
