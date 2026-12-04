import GeorgeCore
import SwiftUI

/// The form itself: reading boxes, tags, note, date and time. Used for new entries and edits.
/// Which boxes appear, and in what order, comes entirely from `EntryFormLayout`.
struct EntryFormView: View {
    @ObservedObject var model: EntryFormModel
    let layout: EntryFormLayout
    /// Tags offered as chips.
    let tags: [TagInfo]
    var focus: FocusState<ReadingField?>.Binding
    /// The note box's keyboard, tracked separately so "Done" can close it too.
    var noteFocus: FocusState<Bool>.Binding

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 16, alignment: .top)], alignment: .leading, spacing: 16) {
                ForEach(layout.blocks, id: \.self) { block in
                    card(for: block)
                }
            }

            if !tags.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Tags (optional)").font(.headline)
                    FlowLayout {
                        ForEach(tags) { tag in
                            TagChip(name: tag.name, isOn: model.selectedTagIDs.contains(tag.id)) {
                                model.toggleTag(tag.id)
                            }
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Note (optional)").font(.headline)
                TextField("Anything worth remembering", text: $model.note, axis: .vertical)
                    .lineLimit(2...6)
                    .font(.title3)
                    .padding(12)
                    .background(fieldBackground)
                    .focused(noteFocus)
                    .onChange(of: model.note) { _, new in
                        let limit = model.noteCharacterLimit
                        if new.count > limit { model.note = String(new.prefix(limit)) }
                    }
                    .accessibilityLabel("Note, optional")
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Date and time").font(.headline)
                DatePicker(
                    "Date and time",
                    selection: Binding(get: { model.timestamp }, set: { model.setTimestamp($0) }),
                    in: ...Date.now,
                    displayedComponents: [.date, .hourAndMinute]
                )
                .labelsHidden()
                .accessibilityLabel("Date and time of the reading")
                if !model.isEditing && !model.timestampEdited {
                    Text("Set to now. Tap to change.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
        // No system keyboard toolbar: on iOS 27 it floats over the Save button and the next box.
        // Next and Done are drawn by each screen in its own bottom bar instead (`KeyboardControls`).
    }

    // MARK: Pieces

    private var fieldBackground: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(.secondarySystemBackground))
    }

    @ViewBuilder
    private func card(for block: EntryFormLayout.Block) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Group {
                if typeSize.isAccessibilitySize {
                    // Unit under the title, so "Blood pressure" gets the full width and is not hyphenated.
                    VStack(alignment: .leading, spacing: 2) {
                        Text(block.title).font(.title3.weight(.semibold))
                        Text(block.unit).font(.subheadline).foregroundStyle(.secondary)
                    }
                } else {
                    HStack(alignment: .firstTextBaseline) {
                        Text(block.title).font(.title3.weight(.semibold))
                        Text(block.unit).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            .accessibilityHidden(true)

            switch block {
            case .bloodPressure:
                if typeSize.isAccessibilitySize {
                    // Side by side would squeeze the digits at very large text sizes.
                    VStack(spacing: 10) {
                        box(.systolic, caption: "Top")
                        box(.diastolic, caption: "Bottom")
                    }
                } else {
                    HStack(alignment: .top, spacing: 10) {
                        box(.systolic, caption: "Top")
                        Text("/")
                            .font(.system(.largeTitle, design: .rounded))
                            .foregroundStyle(.secondary)
                            .padding(.top, 14)
                            .accessibilityHidden(true)
                        box(.diastolic, caption: "Bottom")
                    }
                }
            case .single(let field):
                box(field, caption: nil)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color(.separator)))
    }

    private func box(_ field: ReadingField, caption: String?) -> some View {
        VStack(spacing: 4) {
            TextField("", text: text(for: field), prompt: Text("—"))
                .keyboardType(field.allowsDecimal ? .decimalPad : .numberPad)
                .font(.system(.largeTitle, design: .rounded).weight(.semibold))
                .multilineTextAlignment(.center)
                .focused(focus, equals: field)
                .frame(maxWidth: .infinity, minHeight: 56)
                .padding(.horizontal, 8)
                .background(fieldBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.accentColor, lineWidth: focus.wrappedValue == field ? 3 : 0)
                )
                .accessibilityLabel("\(field.displayName), in \(field.unit)")
            if let caption {
                Text(caption)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
    }

    /// Cleans what is typed and moves on when the value is clearly finished.
    private func text(for field: ReadingField) -> Binding<String> {
        Binding(
            get: { model.raw[field] },
            set: { typed in
                let before = model.raw[field]
                let clean = FieldInput.sanitize(typed, for: field)
                if clean != before { model.raw[field] = clean }
                guard layout.autoAdvances,
                      clean.count > before.count,
                      focus.wrappedValue == field,
                      FieldInput.isComplete(clean, for: field) else { return }
                let next = layout.field(after: field)
                Task { @MainActor in focus.wrappedValue = next }
            }
        )
    }
}

/// "Next" and "Done" for the keyboard, shown in the screen's own bottom bar while a box is being typed in.
/// The order comes from `EntryFormLayout`.
struct KeyboardControls: View {
    let layout: EntryFormLayout
    var focus: FocusState<ReadingField?>.Binding
    var noteFocus: FocusState<Bool>.Binding

    static func isShown(focus: ReadingField?, noteFocused: Bool) -> Bool {
        focus != nil || noteFocused
    }

    var body: some View {
        HStack(spacing: 12) {
            Spacer(minLength: 0)
            if let current = focus.wrappedValue, let next = layout.field(after: current) {
                Button {
                    focus.wrappedValue = next
                } label: {
                    Text("Next").frame(minWidth: 72, minHeight: 36)
                }
            }
            Button {
                focus.wrappedValue = nil
                noteFocus.wrappedValue = false
            } label: {
                Text("Done").frame(minWidth: 72, minHeight: 36)
            }
            .accessibilityHint("Closes the keyboard")
        }
        .font(.headline)
        .buttonStyle(.bordered)
    }
}

/// A tappable tag. Selected chips are filled and announce "selected" to VoiceOver.
struct TagChip: View {
    let name: String
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if isOn {
                    Image(systemName: "checkmark").font(.subheadline.weight(.bold)).accessibilityHidden(true)
                }
                Text(name).font(.title3).multilineTextAlignment(.leading)
            }
            .padding(.vertical, 10)
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .foregroundStyle(isOn ? Color.white : Color.primary)
            .background(Capsule().fill(isOn ? Color.accentColor : Color(.secondarySystemBackground)))
            .overlay(Capsule().stroke(Color(.separator), lineWidth: isOn ? 0 : 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
    }
}

/// Shared by the new-entry and edit screens: shows the "did you mean?" and
/// "already an entry that day" questions, and anything that stops a save.
struct EntrySaveDialogs: ViewModifier {
    @ObservedObject var model: EntryFormModel
    let store: Store

    func body(content: Content) -> some View {
        content
            .alert(
                model.question?.title ?? "",
                isPresented: Binding(get: { model.question != nil }, set: { if !$0 { model.question = nil } }),
                presenting: model.question
            ) { question in
                Button(question.cancelLabel, role: .cancel) { model.question = nil }
                Button(question.confirmLabel) { model.confirmQuestion(store: store) }
            } message: { question in
                Text(question.message)
            }
            .alert(
                "Not saved yet",
                isPresented: Binding(get: { model.blockedMessage != nil }, set: { if !$0 { model.blockedMessage = nil } })
            ) {
                Button("OK", role: .cancel) { model.blockedMessage = nil }
            } message: {
                Text(model.blockedMessage ?? "")
            }
    }
}
