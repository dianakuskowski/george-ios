import GeorgeCore
import SwiftUI
import UniformTypeIdentifiers

/// Add older readings from a CSV file. Always shows what will happen first, and
/// skips anything already in George, so choosing the same file twice is harmless.
struct ImportScreen: View {
    @EnvironmentObject private var store: Store
    @State private var choosingFile = false
    @State private var plan: ImportPlan?
    @State private var rows: [BackupCSV.ParsedRow] = []
    @State private var fileName = ""
    @State private var message: String?
    @State private var finishedCount: Int?

    var body: some View {
        List {
            Section {
                Button {
                    choosingFile = true
                } label: {
                    Label(plan == nil ? "Choose a CSV file" : "Choose a different file", systemImage: "doc.badge.plus")
                        .font(.headline)
                }
            } footer: {
                Text("The file needs a \"date\" column and at least one of: systolic, diastolic, pulse, weight_lb, glucose_mg_dl. It may also have time, tags and note columns. A CSV saved by George works as it is.")
            }

            if let finishedCount {
                Section {
                    Label(finishedCount == 1 ? "1 entry was added." : "\(finishedCount) entries were added.", systemImage: "checkmark.circle.fill")
                        .font(.title3.bold())
                        .foregroundStyle(.green)
                }
            }

            if let plan {
                Section("What is in \(fileName)") {
                    summaryRow("New entries to add", plan.new.count)
                    summaryRow("Already in George (will be skipped)", plan.duplicates.count)
                    if !plan.repeatedInFile.isEmpty {
                        summaryRow("Repeated in this file (will be skipped)", plan.repeatedInFile.count)
                    }
                    summaryRow("Rows that could not be read", plan.invalid.count)
                    if plan.new.isEmpty {
                        Text("There is nothing new to add from this file.")
                            .font(.headline)
                    } else {
                        Button {
                            runImport(plan)
                        } label: {
                            Text(plan.new.count == 1 ? "Add 1 entry" : "Add \(plan.new.count) entries")
                                .font(.title3.bold())
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }

                if !plan.new.isEmpty {
                    Section("New entries") {
                        ForEach(plan.new.sorted { $0.timestamp > $1.timestamp }) { record in
                            EntryRow(record: record, showsDate: true)
                        }
                    }
                }

                if !plan.invalid.isEmpty {
                    Section("Rows that could not be read") {
                        ForEach(plan.invalid) { problem in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Line \(problem.line)").font(.headline)
                                Text(problem.reason)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Add from CSV")
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.commaSeparatedText, .plainText]) { result in
            switch result {
            case .success(let url): load(url)
            case .failure(let error): message = error.localizedDescription
            }
        }
        .alert("Add from CSV", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
    }

    private func summaryRow(_ title: String, _ count: Int) -> some View {
        LabeledContent(title) {
            Text("\(count)").font(.title3.bold())
        }
    }

    private func load(_ url: URL) {
        finishedCount = nil
        plan = nil
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) else {
                message = "That file could not be read as text."
                return
            }
            let rows = try BackupCSV.decode(text, calendar: .current)
            // Compare against everything, including deleted entries, so nothing comes back from the dead.
            plan = ImportPlan.make(rows: rows, existing: store.allRecords())
            self.rows = rows
            fileName = url.lastPathComponent
        } catch let problem as BackupCSV.FileProblem {
            message = problem.message
        } catch {
            message = "That file could not be opened.\n\n\(error.localizedDescription)"
        }
    }

    private func runImport(_ plan: ImportPlan) {
        do {
            // Check again just before adding: entries may have arrived from iCloud while the preview was open.
            let current = ImportPlan.make(rows: rows, existing: store.allRecords())
            finishedCount = try store.importRecords(current.new)
            self.plan = nil
            rows = []
        } catch {
            message = "The entries could not be added.\n\n\(error.localizedDescription)"
        }
    }
}
