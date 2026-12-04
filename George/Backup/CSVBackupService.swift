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

    /// Writes the backup if this month's file is missing or was last refreshed before today.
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
        let succeeded = await Task.detached(priority: .utility) { Self.write(text, to: destination) }.value
        if succeeded {
            defaults.set(now.timeIntervalSince1970, forKey: Self.lastBackupKey)
            state = .saved(now)
        } else {
            state = .failed
            Self.log.error("The CSV backup could not be written.")
        }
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
