import GeorgeCore
import XCTest
@testable import George

/// The monthly backup file is shared by every device. These check that a device with
/// out-of-date data never replaces a fuller file. Invented readings only.
final class CSVBackupTests: XCTestCase {
    private var folder: URL!
    private let calendar = Calendar(identifier: .gregorian)

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("CSVBackupTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func record(_ minutes: Double, pulse: Int, modified: Double = 0) -> EntryRecord {
        let base = Date(timeIntervalSince1970: 1_796_000_000)
        return EntryRecord(
            timestamp: base.addingTimeInterval(minutes * 60), readings: Readings(pulse: pulse),
            createdAt: base, modifiedAt: base.addingTimeInterval(modified)
        )
    }

    private func write(_ records: [EntryRecord], to url: URL) -> CSVBackupService.ReplaceOutcome {
        CSVBackupService.replaceUnlessSuperseded(BackupCSV.encode(records, calendar: calendar), records: records, at: url, calendar: calendar)
    }

    private func entries(in url: URL) throws -> [EntryRecord] {
        try BackupCSV.entriesInBackup(String(contentsOf: url, encoding: .utf8), calendar: calendar)
    }

    func testWritesWhenThereIsNoFile() throws {
        let url = folder.appendingPathComponent("George backup 2026-12.csv")
        let mine = [record(0, pulse: 64), record(60, pulse: 66)]
        XCTAssertEqual(write(mine, to: url), .written)
        XCTAssertEqual(try entries(in: url).map(\.id), mine.map(\.id))
    }

    func testOutOfDateDeviceDoesNotReplaceAFullerFile() throws {
        let url = folder.appendingPathComponent("George backup 2026-12.csv")
        let older = [record(0, pulse: 64)]
        let phone = older + [record(60, pulse: 66), record(120, pulse: 70)]
        XCTAssertEqual(write(phone, to: url), .written)

        // The iPad has not received the phone's last two entries yet.
        XCTAssertEqual(write(older, to: url), .keptFullerFile)
        XCTAssertEqual(try entries(in: url).count, 3, "the fuller copy is still there")
    }

    func testOutOfDateDeviceDoesNotUndoADeleteInTheFile() throws {
        let url = folder.appendingPathComponent("George backup 2026-12.csv")
        let original = record(0, pulse: 64)
        var deleted = original
        deleted.deletedAt = original.modifiedAt.addingTimeInterval(600)
        deleted.modifiedAt = deleted.deletedAt!
        XCTAssertEqual(write([deleted], to: url), .written)
        XCTAssertEqual(write([original], to: url), .keptFullerFile)
        XCTAssertNotNil(try entries(in: url).first?.deletedAt)
    }

    func testUpToDateDeviceReplacesTheFile() throws {
        let url = folder.appendingPathComponent("George backup 2026-12.csv")
        let first = [record(0, pulse: 64)]
        XCTAssertEqual(write(first, to: url), .written)
        let more = first + [record(60, pulse: 66)]
        XCTAssertEqual(write(more, to: url), .written)
        XCTAssertEqual(try entries(in: url).count, 2)
    }

    func testSomethingThatIsNotABackupIsNeverOverwritten() throws {
        let url = folder.appendingPathComponent("George backup 2026-12.csv")
        try "shopping,list\neggs,milk\n".write(to: url, atomically: true, encoding: .utf8)
        XCTAssertEqual(write([record(0, pulse: 64)], to: url), .unrecognizedFile)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "shopping,list\neggs,milk\n")
    }

    func testFileNotYetDownloadedIsLeftAlone() throws {
        let url = folder.appendingPathComponent("George backup 2026-12.csv")
        let standIn = folder.appendingPathComponent(".George backup 2026-12.csv.icloud")
        try Data().write(to: standIn)
        XCTAssertEqual(write([record(0, pulse: 64)], to: url), .notReadableYet)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }
}
