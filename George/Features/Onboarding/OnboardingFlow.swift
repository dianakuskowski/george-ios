import CloudKit
import GeorgeCore
import SwiftUI

/// First-run setup: check iCloud, patient details, privacy. Three short screens.
struct OnboardingFlow: View {
    let finish: () -> Void

    @EnvironmentObject private var store: Store
    @EnvironmentObject private var sync: SyncMonitor
    @EnvironmentObject private var identity: Identity

    private enum Step { case iCloud, details, privacy }

    @State private var step: Step = .iCloud
    @State private var patientName = ""
    @State private var birthDate = Calendar.current.date(from: DateComponents(year: 1950, month: 1, day: 1)) ?? Date()
    @State private var birthDateChosen = false
    @State private var confirmingBirthDate = false
    @State private var yourName = ""
    @State private var message: String?

    /// A patient record already came down from iCloud: this is a second device or a reinstall.
    private var restoredPatient: PatientInfo? {
        guard let patient = store.patient, !patient.name.isEmpty else { return nil }
        return patient
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    switch step {
                    case .iCloud: iCloudStep
                    case .details: detailsStep
                    case .privacy: privacyStep
                    }
                }
                .padding(24)
                .readableWidth(600)
            }
            .navigationBarTitleDisplayMode(.inline)
        }
        .onAppear { yourName = identity.displayName }
        .alert("Almost there", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
        // The picker starts on Jan 1, 1950. Tapping that same day changes nothing, so it cannot be
        // "chosen" by tapping; ask instead of refusing, so a patient born that day can still be set up.
        .alert("Is this the date of birth?", isPresented: $confirmingBirthDate) {
            Button("Yes, that is right") {
                birthDateChosen = true
                saveDetails()
            }
            Button("Change it", role: .cancel) {}
        } message: {
            Text(birthDate.formatted(date: .long, time: .omitted))
        }
    }

    // MARK: Step 1 - iCloud

    @ViewBuilder
    private var iCloudStep: some View {
        Text("Welcome to George").font(.largeTitle.bold())
        Text("A simple place to write down daily health readings and make a PDF for the doctor.")
            .font(.title3)

        switch sync.accountStatus {
        case .available:
            if restoredPatient != nil {
                notice("checkmark.icloud.fill", .green, "Your readings were found in iCloud",
                       "George is bringing them onto this device.")
            } else if sync.initialDownloadFinished {
                notice("checkmark.icloud.fill", .green, "iCloud is working",
                       "Your readings will be backed up to your iCloud automatically.")
            } else {
                HStack(spacing: 12) {
                    ProgressView()
                    Text("Looking for readings already saved in your iCloud…").font(.title3)
                }
                Text("If you have used George before on another iPhone or iPad, wait a moment for them to appear.")
                    .foregroundStyle(.secondary)
            }
        case .couldNotDetermine:
            HStack(spacing: 12) {
                ProgressView()
                Text("Checking iCloud…").font(.title3)
            }
        default:
            notice("exclamationmark.icloud.fill", .red, "iCloud is not available on this device",
                   "This device is not signed in to iCloud, or iCloud is switched off for it.\n\nYou can still use George, but readings will be saved on this device only. They are not backed up yet, and will not appear on your other devices.\n\nTo fix this, open the Settings app, tap your name at the top (or \"Sign in\"), and sign in to iCloud. George will start backing up by itself once that is done.")
        }

        primaryButton(continueLabel) { step = .details }
    }

    private var continueLabel: String {
        switch sync.accountStatus {
        case .available:
            return (restoredPatient != nil || sync.initialDownloadFinished) ? "Continue" : "Skip - this is my first time using George"
        case .couldNotDetermine:
            return "Continue"
        default:
            return "Continue without backup for now"
        }
    }

    // MARK: Step 2 - Details

    @ViewBuilder
    private var detailsStep: some View {
        if let restored = restoredPatient {
            Text("Welcome back").font(.largeTitle.bold())
            Text("These readings are for \(restored.name).").font(.title3)
        } else {
            Text("Who are the readings for?").font(.largeTitle.bold())
            labeled("Patient's name") {
                TextField("For example, George Smith", text: $patientName)
                    .textContentType(.name)
                    .accessibilityLabel("Patient's name")
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Patient's date of birth").font(.headline)
                DatePicker(
                    "Patient's date of birth",
                    selection: Binding(get: { birthDate }, set: { birthDate = $0; birthDateChosen = true }),
                    in: ...Date.now,
                    displayedComponents: .date
                )
                .labelsHidden()
            }
            Text("The name and date of birth are printed at the top of each PDF so the doctor's office can file it. You can change them later in Settings.")
                .foregroundStyle(.secondary)
        }

        labeled("Your name") {
            TextField("For example, Mary", text: $yourName)
                .textContentType(.givenName)
                .accessibilityLabel("Your name")
        }
        Text("Saved with each entry, so it is clear who wrote it down.")
            .foregroundStyle(.secondary)

        primaryButton("Continue") { saveDetails() }
        Button("Back") { step = .iCloud }
            .font(.headline)
    }

    private func saveDetails() {
        let you = yourName.trimmingCharacters(in: .whitespacesAndNewlines)
        if restoredPatient == nil {
            guard !patientName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                message = "Please type the patient's name."
                return
            }
            guard birthDateChosen else {
                confirmingBirthDate = true
                return
            }
        }
        guard !you.isEmpty else {
            message = "Please type your name."
            return
        }
        do {
            if restoredPatient == nil {
                try store.savePatient(name: patientName, dateOfBirth: DateOfBirth(date: birthDate, calendar: .current))
            }
            identity.displayName = you
            step = .privacy
        } catch {
            message = error.localizedDescription
        }
    }

    // MARK: Step 3 - Privacy

    @ViewBuilder
    private var privacyStep: some View {
        Text("Your privacy").font(.largeTitle.bold())
        PrivacyText()
        primaryButton("Start using George") {
            store.seedPresetTagsIfNeeded()
            finish()
        }
        Button("Back") { step = .details }
            .font(.headline)
    }

    // MARK: Pieces

    private func primaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.title3.bold())
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.large)
    }

    private func labeled(_ title: String, @ViewBuilder field: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            field()
                .font(.title3)
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(.secondarySystemBackground)))
        }
    }

    private func notice(_ symbol: String, _ color: Color, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.largeTitle)
                .foregroundStyle(color)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.title3.bold())
                Text(detail)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(.secondarySystemBackground)))
        .accessibilityElement(children: .combine)
    }
}
