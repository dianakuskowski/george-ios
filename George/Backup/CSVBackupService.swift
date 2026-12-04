import Foundation
import GeorgeCore
import os

/// Writes a complete CSV copy of every reading into a "George" folder in iCloud Drive,
/// where it can be opened in the Files app, on iCloud.com, or in any spreadsheet,
/// with or without this app installed.
///
/// One file per month ("George backup 2026-12.csv"). Each file is a FULL backup of
/// everything up to the moment it was written, not just that month. The current month's
/// file is refreshed at most once a day while the app is open; earlier months' files are
/// left untouched, so they act as dated snapshots.
///
/// iOS does not let an app run on a schedule, so this happens when the app is opened.
@MainActor
final class CSVBackupService: ObservableObject {
    enum State: Equatable {
        case unknown
        case saved(Date)
        case iCloudDriveUnavailable
        case failed
    }

    @Published private(set) var state: State = .unknown

    private let defaults: UserDefaults
    private let containerIdentifier: String?
    private static let lastBackupKey = "csvBackup.lastWritten"
    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "George", category: "backup")

    init(containerIdentifier: String?, defaults: UserDefaults = .standard) {
        self.containerIdentifier = containerIdentifier
        self.defaults = defaults
        let last = defaults.double(forKey: Self.lastBackupKey)
        if last > 0 { state = .saved(Date(timeIntervalSince1970: last)) }
    }

    static func fileName(for date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month], from: date)
        return String(format: "George backup %04d-%02d.csv", parts.year ?? 0, parts.month ?? 0)
    }

    /// Writes the backup if this month's file is missing or was last refreshed before today,
    /// and only if the file in iCloud Drive holds nothing this device lacks.
    func runIfDue(records: [EntryRecord], now: Date = Date(), calendar: Calendar = .current) async {
        guard !records.isEmpty else { return }
        let last = defaults.double(forKey: Self.lastBackupKey)
        let lastDate = last > 0 ? Date(timeIntervalSince1970: last) : nil
        let name = Self.fileName(for: now, calendar: calendar)
        let identifier = containerIdentifier

        // Finding the iCloud Drive folder can be slow, so it is done off the main thread.
        let folder = await Task.detached(priority: .utility) { Self.backupFolder(containerIdentifier: identifier) }.value
        guard let folder else {
            state = .iCloudDriveUnavailable
            return
        }
        let destination = folder.appendingPathComponent(name)
        let writtenToday = lastDate.map { calendar.isDate($0, inSameDayAs: now) } ?? false
        if writtenToday && FileManager.default.fileExists(atPath: destination.path) { return }

        let text = BackupCSV.encode(records, calendar: calendar)
        let outcome = await Task.detached(priority: .utility) {
            Self.replaceUnlessSuperseded(text, records: records, at: destination, calendar: calendar)
        }.value
        switch outcome {
        case .written:
            defaults.set(now.timeIntervalSince1970, forKey: Self.lastBackupKey)
            state = .saved(now)
        case .keptFullerFile, .notReadableYet:
            // Not recorded as done, so it is tried again the next time the app is opened,
            // by which time iCloud has usually brought this device up to date.
            Self.log.info("The CSV backup was left as it is for now.")
        case .unrecognizedFile, .failed:
            state = .failed
            Self.log.error("The CSV backup could not be written.")
        }
    }

    enum ReplaceOutcome: Equatable {
        case written
        /// The file holds entries, or newer versions of entries, that this device does not have yet.
        case keptFullerFile
        /// The file is in iCloud but not downloaded to this device yet (or could not be read just now).
        case notReadableYet
        /// Something is there that is not a George backup. Never overwritten automatically.
        case unrecognizedFile
        case failed
    }

    /// Replaces the backup file only if that loses nothing: the existing file must not hold any
    /// entry this device lacks, nor a newer version of one. Every device writes the same monthly
    /// file name, so without this check a device with out-of-date data (opened offline, or before
    /// iCloud has delivered the other device's changes) would overwrite a fuller backup.
    nonisolated static func replaceUnlessSuperseded(
        _ text: String, records: [EntryRecord], at destination: URL, calendar: Calendar
    ) -> ReplaceOutcome {
        switch readExisting(at: destination) {
        case .none:
            break
        case .notReadable:
            return .notReadableYet
        case .unrecognized:
            return .unrecognizedFile
        case .text(let existingText):
            guard let existing = try? BackupCSV.entriesInBackup(existingText, calendar: calendar) else { return .unrecognizedFile }
            if BackupCSV.isSuperseded(existing: existing, local: records) { return .keptFullerFile }
        }
        return write(text, to: destination) ? .written : .failed
    }

    private enum ExistingFile {
        case none
        case text(String)
        case unrecognized
        case notReadable
    }

    nonisolated private static func readExisting(at url: URL) -> ExistingFile {
        let manager = FileManager.default
        // iCloud Drive may list a file that is not on this device yet, as a hidden ".name.icloud" stand-in.
        let standIn = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).icloud")
        guard manager.fileExists(atPath: url.path) else {
            if manager.fileExists(atPath: standIn.path) {
                try? manager.startDownloadingUbiquitousItem(at: url)
                return .notReadable
            }
            return .none
        }
        if let status = try? url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus,
           status != .current {
            try? manager.startDownloadingUbiquitousItem(at: url)
            return .notReadable
        }
        var coordinationError: NSError?
        var data: Data?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { readURL in
            data = try? Data(contentsOf: readURL)
        }
        guard coordinationError == nil, let data else { return .notReadable }
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1252) else { return .unrecognized }
        return .text(text)
    }

    /// A temporary file for "Export CSV now", named for today.
    static func makeManualExport(records: [EntryRecord], now: Date = Date(), calendar: Calendar = .current) -> Data {
        // The byte-order mark makes Excel read accented letters in notes correctly.
        Data("\u{FEFF}".utf8) + Data(BackupCSV.encode(records, calendar: calendar).utf8)
    }

    static func manualExportName(now: Date = Date(), calendar: Calendar = .current) -> String {
        "George all readings \(PeriodMath.isoDay(now, calendar: calendar))"
    }

    // MARK: Files

    nonisolated private static func backupFolder(containerIdentifier: String?) -> URL? {
        guard let root = FileManager.default.url(forUbiquityContainerIdentifier: containerIdentifier) else { return nil }
        // Files inside "Documents" are the ones shown in iCloud Drive.
        let folder = root.appendingPathComponent("Documents", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return folder
        } catch {
            return nil
        }
    }

    nonisolated private static func write(_ text: String, to destination: URL) -> Bool {
        let data = Data("\u{FEFF}".utf8) + Data(text.utf8)
        var coordinationError: NSError?
        var succeeded = false
        NSFileCoordinator().coordinate(writingItemAt: destination, options: .forReplacing, error: &coordinationError) { url in
            do {
                try data.write(to: url, options: .atomic)
                succeeded = true
            } catch {
                succeeded = false
            }
        }
        return succeeded && coordinationError == nil
    }
}
