import GeorgeCore
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

/// Choose a period, preview the PDF, then save it to Files.
struct ExportScreen: View {
    enum Kind: String, CaseIterable, Identifiable {
        case day = "Day"
        case week = "Week"
        case month = "Month"
        case custom = "Dates"
        var id: String { rawValue }
    }

    @EnvironmentObject private var store: Store
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var scenePhase

    @State private var kind: Kind = .month
    @State private var anchor: Date
    @State private var customStart: Date
    @State private var customEnd: Date
    @State private var preview: ReportPreview?
    @State private var nothingToExport = false
    /// The default these dates were last given, to tell untouched dates from ones she chose.
    @State private var appliedDefault: ExportDates

    init() {
        // Default: the last full month.
        let defaults = ExportDates.lastFullMonth(now: Date(), calendar: .current)
        _anchor = State(initialValue: defaults.anchor)
        _customStart = State(initialValue: defaults.firstDay)
        _customEnd = State(initialValue: defaults.lastDay)
        _appliedDefault = State(initialValue: defaults)
    }

    /// This tab can stay in memory across a month end (or a time zone change). Untouched dates
    /// move to the new last full month; dates she chose are left alone.
    private func refreshDefaultDates() {
        let fresh = ExportDates.lastFullMonth(now: Date(), calendar: .current)
        guard fresh != appliedDefault else { return }
        let current = ExportDates(anchor: anchor, firstDay: customStart, lastDay: customEnd)
        let updated = ExportDates.refreshed(current: current, applied: appliedDefault, fresh: fresh)
        anchor = updated.anchor
        customStart = updated.firstDay
        customEnd = updated.lastDay
        appliedDefault = fresh
    }

    private var period: ReportPeriod {
        switch kind {
        case .day: return .day(anchor)
        case .week: return .week(containing: anchor)
        case .month: return .month(containing: anchor)
        case .custom: return .custom(start: customStart, end: customEnd)
        }
    }

    private var periodDescription: String {
        PeriodMath.description(of: period, calendar: .current, locale: .current)
    }

    private var entryCount: Int {
        let span = PeriodMath.span(for: period, calendar: .current)
        return store.entries.filter { span.contains($0.timestamp) }.count
    }

    var body: some View {
        Form {
            Section("Period") {
                if typeSize.isAccessibilitySize {
                    // A segmented control cannot fit four words at very large text sizes.
                    Picker("Period", selection: $kind) {
                        ForEach(Kind.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                } else {
                    Picker("Period", selection: $kind) {
                        ForEach(Kind.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }

                switch kind {
                case .day:
                    DatePicker("Day", selection: $anchor, in: ...Date.now, displayedComponents: .date)
                case .week:
                    DatePicker("Any day in the week", selection: $anchor, in: ...Date.now, displayedComponents: .date)
                case .month:
                    DatePicker("Any day in the month", selection: $anchor, in: ...Date.now, displayedComponents: .date)
                case .custom:
                    DatePicker("First day", selection: $customStart, in: ...Date.now, displayedComponents: .date)
                    DatePicker("Last day", selection: $customEnd, in: ...Date.now, displayedComponents: .date)
                }
            }

            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(periodDescription).font(.title3.weight(.semibold))
                    Text(entryCount == 0 ? "No readings in this period" : (entryCount == 1 ? "1 entry" : "\(entryCount) entries"))
                        .foregroundStyle(entryCount == 0 ? Color.red : Color.secondary)
                }
                .accessibilityElement(children: .combine)

                Button {
                    makePreview()
                } label: {
                    Label("Preview PDF", systemImage: "doc.text.magnifyingglass")
                        .font(.title3.bold())
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
            } footer: {
                Text("The PDF is a plain table of readings for the doctor. You will see it before anything is saved.")
            }
        }
        .navigationTitle("Export PDF")
        .onAppear(perform: refreshDefaultDates)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refreshDefaultDates() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            refreshDefaultDates()
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
            refreshDefaultDates()
        }
        .alert("Nothing to export", isPresented: $nothingToExport) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("There are no readings for \(periodDescription). Choose a different period.")
        }
        .sheet(item: $preview) { preview in
            ReportPreviewSheet(preview: preview)
        }
    }

    private func makePreview() {
        let calendar = Calendar.current
        do {
            let content = try ReportContent.make(
                patientName: store.patient?.name ?? "",
                dateOfBirth: store.patient?.dateOfBirth,
                period: period,
                records: store.entries,
                generatedAt: Date(),
                calendar: calendar,
                locale: .current
            )
            preview = ReportPreview(
                data: PDFReportRenderer.render(content),
                fileStem: String(PeriodMath.fileName(for: period, calendar: calendar).dropLast(4))
            )
        } catch {
            nothingToExport = true
        }
    }
}

struct ReportPreview: Identifiable {
    let id = UUID()
    let data: Data
    /// "George 2026-11", without the extension.
    let fileStem: String
}

/// Shows the finished PDF. "Save to Files" is the main action; sharing is secondary.
private struct ReportPreviewSheet: View {
    let preview: ReportPreview
    @Environment(\.dismiss) private var dismiss
    @State private var exporting = false
    @State private var savedMessage: String?
    @State private var shareURL: URL?

    var body: some View {
        NavigationStack {
            PDFPreview(data: preview.data)
                .ignoresSafeArea(edges: .bottom)
                .safeAreaInset(edge: .bottom) {
                    VStack(spacing: 10) {
                        Button {
                            exporting = true
                        } label: {
                            Label("Save to Files", systemImage: "folder")
                                .font(.title3.bold())
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.borderedProminent)

                        if let shareURL {
                            ShareLink(item: shareURL) {
                                Label("Share…", systemImage: "square.and.arrow.up")
                                    .font(.headline)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .padding()
                    .readableWidth()
                    .background(.bar)
                }
                .navigationTitle(preview.fileStem)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") { dismiss() }
                    }
                }
        }
        .fileExporter(
            isPresented: $exporting,
            document: DataFile(data: preview.data),
            contentType: .pdf,
            defaultFilename: preview.fileStem
        ) { result in
            switch result {
            case .success: savedMessage = "The PDF was saved. You can find it in the Files app."
            case .failure(let error): savedMessage = "The PDF was not saved.\n\n\(error.localizedDescription)"
            }
        }
        .alert("Save to Files", isPresented: Binding(get: { savedMessage != nil }, set: { if !$0 { savedMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(savedMessage ?? "")
        }
        .task {
            // The share sheet needs a real file so the recipient sees the right name.
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(preview.fileStem).pdf")
            if (try? preview.data.write(to: url, options: [.atomic, .completeFileProtection])) != nil { shareURL = url }
        }
        .onDisappear {
            if let shareURL { try? FileManager.default.removeItem(at: shareURL) }
        }
    }
}

/// PDFKit's viewer, so the preview is the exact file that will be saved.
struct PDFPreview: UIViewRepresentable {
    let data: Data

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.document = PDFDocument(data: data)
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {}
}

/// A PDF or CSV handed to the system's "Save to Files" sheet.
struct DataFile: FileDocument {
    static var readableContentTypes: [UTType] { [.pdf, .commaSeparatedText] }
    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
