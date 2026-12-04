import GeorgeCore
import SwiftUI
import UniformTypeIdentifiers

struct SettingsScreen: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var identity: Identity
    @EnvironmentObject private var backup: CSVBackupService

    @State private var patientName = ""
    @State private var birthDate = Date()
    @State private var loadedPatient: PatientInfo?
    @State private var yourName = ""
    @State private var choosingBirthDate = false
    @State private var csvExport: DataFile?
    @State private var exportingCSV = false
    @State private var message: String?

    private var patientChanged: Bool {
        guard let loadedPatient else { return !patientName.isEmpty }
        return patientName != loadedPatient.name
            || DateOfBirth(date: birthDate, calendar: .current) != loadedPatient.dateOfBirth
    }

    var body: some View {
        Form {
            Section("Patient") {
                TextField("Patient's name", text: $patientName)
                    .textContentType(.name)
                    .accessibilityLabel("Patient's name")
                // The compact picker shortens the year in a Form row ("1/15/50"), so the full date is
                // shown here as in setup and on the PDF ("Jan 15, 1950"); tapping opens a calendar.
                Button {
                    withAnimation { choosingBirthDate.toggle() }
                } label: {
                    LabeledContent {
                        Text(birthDate.formatted(date: .abbreviated, time: .omitted))
                            .foregroundStyle(Color.accentColor)
                    } label: {
                        Text("Date of birth").foregroundStyle(Color.primary)
                    }
                }
                .accessibilityLabel("Date of birth, \(birthDate.formatted(date: .long, time: .omitted))")
                .accessibilityHint(choosingBirthDate ? "Hides the calendar" : "Shows a calendar to change it")
                if choosingBirthDate {
                    DatePicker("Date of birth", selection: $birthDate, in: ...Date.now, displayedComponents: .date)
                        .datePickerStyle(.graphical)
                }
                if patientChanged {
                    Button("Save changes") { savePatient() }
                        .font(.headline)
                }
            }

            Section {
                TextField("Your name", text: $yourName)
                    .textContentType(.givenName)
                    .accessibilityLabel("Your name")
                    .submitLabel(.done)
                    // Saved as she types, but never blank: a name is required.
                    .onChange(of: yourName) { _, new in identity.setDisplayName(new) }
                    .onSubmit(restoreYourNameIfBlank)
            } header: {
                Text("Your name")
            } footer: {
                if yourName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("A name is needed. If this is left empty, George keeps \"\(identity.displayName)\".")
                } else {
                    Text("Saved with each entry you add or change on this device.")
                }
            }

            Section("Tags") {
                NavigationLink("Add, rename or hide tags") { TagSettingsScreen() }
            }

            Section {
                SyncStatusBar()
                    .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                LabeledContent("Automatic CSV backup") {
                    Text(backupDescription)
                }
                Button {
                    csvExport = DataFile(data: CSVBackupService.makeManualExport(records: store.allRecords()))
                    exportingCSV = true
                } label: {
                    Label("Save all readings as a CSV file", systemImage: "tablecells")
                }
                NavigationLink {
                    ImportScreen()
                } label: {
                    Label("Add readings from a CSV file", systemImage: "square.and.arrow.down")
                }
            } header: {
                Text("Backup")
            } footer: {
                Text("George keeps your readings in your iCloud. It also saves a full spreadsheet copy (CSV) once a month in the George folder in iCloud Drive, which you can open in the Files app without George.")
            }

            Section {
                NavigationLink {
                    RecentlyDeletedScreen()
                } label: {
                    Label("Recently Deleted", systemImage: "trash")
                }
                NavigationLink {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 24) {
                            PrivacyText()
                            Link("Read the full privacy policy", destination: PrivacyPolicy.url)
                                .font(.body.weight(.semibold))
                        }
                        .padding(24).readableWidth()
                    }
                    .navigationTitle("Privacy")
                } label: {
                    Label("Privacy", systemImage: "hand.raised")
                }
            } footer: {
                Text("George \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
            }
        }
        .navigationTitle("Settings")
        .onAppear {
            // Coming back from another tab or a pushed screen must not wipe an unsaved change.
            if !patientChanged { loadPatient() }
            if yourName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { yourName = identity.displayName }
        }
        .onDisappear(perform: restoreYourNameIfBlank)
        .onChange(of: store.patient) { _, _ in
            // Pick up a change made on the other device, unless she is midway through editing here.
            if !patientChanged { loadPatient() }
            if yourName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { yourName = identity.displayName }
        }
        .onDisappear(perform: restoreYourNameIfBlank)
        .fileExporter(
            isPresented: $exportingCSV,
            document: csvExport,
            contentType: .commaSeparatedText,
            defaultFilename: CSVBackupService.manualExportName()
        ) { result in
            switch result {
            case .success: message = "The CSV file was saved. You can find it in the Files app."
            case .failure(let error): message = "The CSV file was not saved.\n\n\(error.localizedDescription)"
            }
            csvExport = nil
        }
        .alert("George", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }

    private var backupDescription: String {
        switch backup.state {
        case .unknown: return "Not saved yet"
        case .saved(let date): return "Last saved \(date.formatted(date: .abbreviated, time: .omitted))"
        case .iCloudDriveUnavailable: return "iCloud Drive is off"
        case .failed: return "Could not be saved"
        }
    }

    private func restoreYourNameIfBlank() {
        if yourName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { yourName = identity.displayName }
    }

    private func loadPatient() {
        loadedPatient = store.patient
        patientName = store.patient?.name ?? ""
        if let dob = store.patient?.dateOfBirth { birthDate = dob.date(calendar: .current) }
    }

    private func savePatient() {
        do {
            try store.savePatient(name: patientName, dateOfBirth: DateOfBirth(date: birthDate, calendar: .current))
            loadPatient()
        } catch {
            message = error.localizedDescription
        }
    }
}

/// The published privacy policy (also the Privacy Policy URL in App Store Connect).
enum PrivacyPolicy {
    static let url = URL(string: "https://claude.ai/artifact/SEuQdUL4GRtoGezyPeZuPy")!
}

/// The one privacy explanation, shown at setup and in Settings.
struct PrivacyText: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            point("lock.shield", "Your readings stay with you",
                  "They are kept on your own devices and in your own iCloud. Nothing is sent to the people who made this app, or to anyone else.")
            point("person.2", "Only people you invite can see them",
                  "Nobody else can see the readings unless you choose to invite them.")
            point("doc", "PDFs and spreadsheet files are yours",
                  "When you save a PDF or CSV, it is an ordinary file. You decide where it goes and who gets it. Anyone you give it to can read it.")
            point("eye.slash", "No tracking",
                  "George has no advertising, no analytics and no accounts.")
        }
    }

    private func point(_ symbol: String, _ title: String, _ body: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(Color.accentColor)
                .frame(width: 36)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.title3.bold())
                Text(body).font(.body)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Add, rename and hide tags.
struct TagSettingsScreen: View {
    @EnvironmentObject private var store: Store
    @State private var newName = ""
    @State private var renaming: TagInfo?
    @State private var renameText = ""
    @State private var message: String?

    var body: some View {
        List {
            Section {
                ForEach(store.tags) { tag in
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle(isOn: Binding(
                            get: { !tag.isHidden },
                            set: { shown in perform { try store.setTagHidden(id: tag.id, hidden: !shown) } }
                        )) {
                            Text(tag.name).font(.title3)
                        }
                        .accessibilityLabel("Show \(tag.name) on the entry screen")
                        Button("Rename") {
                            renameText = tag.name
                            renaming = tag
                        }
                        .buttonStyle(.bordered)
                        .accessibilityLabel("Rename \(tag.name)")
                    }
                    .padding(.vertical, 4)
                }
            } footer: {
                Text("Switch a tag off to hide it from the entry screen. Past entries keep it. Renaming a tag changes it on past entries too.")
            }

            Section("Add a tag") {
                TextField("New tag name", text: $newName)
                    .submitLabel(.done)
                    .onSubmit(add)
                Button("Add tag", action: add)
                    .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .navigationTitle("Tags")
        .alert("Rename tag", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $renameText)
            Button("Save") {
                if let tag = renaming { perform { try store.renameTag(id: tag.id, to: renameText) } }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
        .alert("Tags", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }

    private func add() {
        perform {
            try store.addTag(named: newName)
            newName = ""
        }
    }

    private func perform(_ work: () throws -> Void) {
        do { try work() } catch { message = error.localizedDescription }
    }
}
