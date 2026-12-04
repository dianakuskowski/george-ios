import XCTest
@testable import GeorgeCore

final class CSVTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    private func sample() -> [EntryRecord] {
        [
            EntryRecord(
                id: UUID(uuidString: "11111111-1111-1111-1111-111111111111")!,
                timestamp: date(2026, 11, 1, 1, 30),
                readings: Readings(bloodPressure: BloodPressure(systolic: 128, diastolic: 76), pulse: 64, weight: 182.4, glucose: 104),
                tags: [.bloodPressure: ["Morning", "Fasting"], .pulse: ["Morning", "Fasting"], .weight: ["Morning", "Fasting"], .glucose: ["Morning", "Fasting"]],
                note: "Felt dizzy, sat down.\nSaid \"fine\" after 5 min",
                createdBy: "Mary", lastEditedBy: "Mary",
                createdAt: date(2026, 11, 1, 1, 31), modifiedAt: date(2026, 11, 1, 1, 31)
            ),
            EntryRecord(
                id: UUID(uuidString: "22222222-2222-2222-2222-222222222222")!,
                timestamp: date(2026, 11, 2, 19, 5),
                readings: Readings(weight: 181),
                tags: [.weight: ["Evening"]],
                note: "",
                createdBy: "Mary", lastEditedBy: "Anna, RN",
                createdAt: date(2026, 11, 2, 19, 6), modifiedAt: date(2026, 11, 3, 8, 0),
                deletedAt: date(2026, 11, 4, 9, 0)
            ),
            EntryRecord(
                id: UUID(uuidString: "33333333-3333-3333-3333-333333333333")!,
                timestamp: date(2026, 3, 8, 3, 15),
                readings: Readings(bloodPressure: BloodPressure(systolic: 300, diastolic: 20)),
                tags: [:],
                note: " leading space, comma",
                createdBy: "", lastEditedBy: "",
                createdAt: date(2026, 3, 8, 3, 15), modifiedAt: date(2026, 3, 8, 3, 15)
            )
        ]
    }

    private func entries(_ rows: [BackupCSV.ParsedRow]) -> [EntryRecord] {
        rows.compactMap { if case .entry(let record, _) = $0.result { return record } else { return nil } }
    }

    // MARK: Low-level CSV

    func testParserHandlesQuotesCommasAndLineBreaks() {
        let text = "a,b,c\r\n\"x, y\",\"he said \"\"hi\"\"\",\"line1\nline2\"\r\n,,\n\nlast,row,here"
        XCTAssertEqual(CSV.parse(text), [
            ["a", "b", "c"],
            ["x, y", "he said \"hi\"", "line1\nline2"],
            ["", "", ""],
            ["last", "row", "here"]
        ])
    }

    func testParserIgnoresByteOrderMark() {
        XCTAssertEqual(CSV.parse("\u{FEFF}date,pulse\n2026-11-05,64\n"), [["date", "pulse"], ["2026-11-05", "64"]])
    }

    func testWriterAndParserAgree() {
        let rows = [["plain", "with,comma", "with \"quote\"", "multi\r\nline", " padded ", ""], ["é", "日本", "😀", "", "", "x"]]
        XCTAssertEqual(CSV.parse(CSV.write(rows)), rows)
    }

    // MARK: Round trip

    func testFullRoundTripPreservesEverything() throws {
        let original = sample()
        let text = BackupCSV.encode(original, calendar: calendar)
        let restored = entries(try BackupCSV.decode(text, calendar: calendar))
        XCTAssertEqual(restored, original.sorted { $0.timestamp < $1.timestamp })
    }

    func testRoundTripIsIndependentOfDeviceTimeZone() throws {
        var tokyo = Calendar(identifier: .gregorian)
        tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        let text = BackupCSV.encode(sample(), calendar: calendar)
        let restored = entries(try BackupCSV.decode(text, calendar: tokyo))
        XCTAssertEqual(restored.map(\.timestamp), sample().map(\.timestamp).sorted())
    }

    func testEncodeTwiceIsStable() throws {
        let first = BackupCSV.encode(sample(), calendar: calendar)
        let second = BackupCSV.encode(entries(try BackupCSV.decode(first, calendar: calendar)), calendar: calendar)
        XCTAssertEqual(first, second)
    }

    func testHeaderAndHumanReadableColumns() {
        let table = CSV.parse(BackupCSV.encode(sample(), calendar: calendar))
        XCTAssertEqual(table[0], BackupCSV.columns)
        // Sorted by time, so the March entry is first.
        XCTAssertEqual(table[1][1], "2026-03-08")
        XCTAssertEqual(table[1][2], "03:15")
        XCTAssertEqual(table[2][1], "2026-11-01")
        XCTAssertEqual(table[2][2], "01:30")
        XCTAssertEqual(table[2][9], "Morning; Fasting")
        XCTAssertEqual(table[2][7], "182.4")
    }

    // MARK: Hand-made files

    func testHandMadeBackfillFile() throws {
        let text = """
        Date,Time,Systolic,Diastolic,Pulse,weight_lb,glucose_mg_dl,Tags,Note
        11/5/2026,7:05 AM,128,76,64,182.4,,Morning; Fasting,first row
        2026-11-06,19:30,,,,181,,,
        2026-11-07,,,,70,,,,no time given
        """
        let rows = try BackupCSV.decode(text, calendar: calendar)
        let records = entries(rows)
        XCTAssertEqual(records.count, 3)
        XCTAssertEqual(records[0].timestamp, date(2026, 11, 5, 7, 5))
        XCTAssertEqual(records[0].tags[.bloodPressure], ["Morning", "Fasting"])
        XCTAssertEqual(records[0].tags[.weight], ["Morning", "Fasting"])
        XCTAssertNil(records[0].tags[.glucose])
        XCTAssertEqual(records[0].note, "first row")
        XCTAssertEqual(records[1].timestamp, date(2026, 11, 6, 19, 30))
        XCTAssertEqual(records[1].readings, Readings(weight: 181))
        XCTAssertEqual(records[2].timestamp, date(2026, 11, 7, 12, 0))
    }

    func testBadRowsAreReportedWithLineNumbers() throws {
        let text = """
        date,time,systolic,diastolic,pulse
        2026-11-05,07:05,128,,64
        not a date,07:05,128,76,64
        2026-02-30,07:05,128,76,64
        2026-11-08,25:00,128,76,64
        2026-11-09,07:05,,,
        2026-11-10,07:05,128,76,64
        """
        let rows = try BackupCSV.decode(text, calendar: calendar)
        XCTAssertEqual(rows.map(\.line), [2, 3, 4, 5, 6, 7])
        let invalidLines = rows.filter { if case .invalid = $0.result { return true } else { return false } }.map(\.line)
        XCTAssertEqual(invalidLines, [2, 3, 4, 5, 6])
        XCTAssertEqual(entries(rows).count, 1)
    }

    func testUnusableFilesThrow() {
        XCTAssertThrowsError(try BackupCSV.decode("", calendar: calendar)) { XCTAssertEqual($0 as? BackupCSV.FileProblem, .empty) }
        XCTAssertThrowsError(try BackupCSV.decode("name,colour\nx,y\n", calendar: calendar)) {
            XCTAssertEqual($0 as? BackupCSV.FileProblem, .missingColumns)
        }
    }

    func testTimeParsing() {
        XCTAssertEqual(BackupCSV.parseLocal(date: "2026-11-05", time: "12:00 AM", calendar: calendar), date(2026, 11, 5, 0, 0))
        XCTAssertEqual(BackupCSV.parseLocal(date: "2026-11-05", time: "12:15pm", calendar: calendar), date(2026, 11, 5, 12, 15))
        XCTAssertEqual(BackupCSV.parseLocal(date: "2026-11-05", time: "7:05 p.m.", calendar: calendar), date(2026, 11, 5, 19, 5))
        XCTAssertEqual(BackupCSV.parseLocal(date: "11/5/26", time: "07:05:30", calendar: calendar), date(2026, 11, 5, 7, 5))
        XCTAssertNil(BackupCSV.parseLocal(date: "2026-11-05", time: "13:00 PM", calendar: calendar))
        XCTAssertNil(BackupCSV.parseLocal(date: "2026-13-05", time: "", calendar: calendar))
    }

    // MARK: Duplicate detection

    func testReimportingABackupAddsNothing() throws {
        let existing = sample()
        let rows = try BackupCSV.decode(BackupCSV.encode(existing, calendar: calendar), calendar: calendar)
        let plan = ImportPlan.make(rows: rows, existing: existing)
        XCTAssertTrue(plan.new.isEmpty)
        XCTAssertEqual(plan.duplicates.count, 3)
        XCTAssertTrue(plan.invalid.isEmpty)
    }

    func testReimportingAHandMadeFileAddsNothingTheSecondTime() throws {
        let text = "date,time,systolic,diastolic\n2026-11-05,07:05,128,76\n2026-11-06,07:10,130,80\n"
        let first = ImportPlan.make(rows: try BackupCSV.decode(text, calendar: calendar), existing: [])
        XCTAssertEqual(first.new.count, 2)
        // Rows without an entry_id get fresh ids each time, so matching must fall back to time and values.
        let second = ImportPlan.make(rows: try BackupCSV.decode(text, calendar: calendar), existing: first.new)
        XCTAssertTrue(second.new.isEmpty)
        XCTAssertEqual(second.duplicates.count, 2)
    }

    func testRepeatedRowsInsideOneFileCountOnce() throws {
        let text = "date,time,pulse\n2026-11-05,07:05,64\n2026-11-05,07:05,64\n2026-11-05,07:05,66\n2026-11-05,07:06,64\n"
        let plan = ImportPlan.make(rows: try BackupCSV.decode(text, calendar: calendar), existing: [])
        XCTAssertEqual(plan.new.count, 3)
        XCTAssertEqual(plan.repeatedInFile.count, 1, "a row repeated in the file is not \"already in George\"")
        XCTAssertTrue(plan.duplicates.isEmpty)
    }

    func testDeletedRowsInABackupAreCountedSeparately() throws {
        var records = sample()
        records[1].deletedAt = date(2026, 11, 20)
        let plan = ImportPlan.make(rows: try BackupCSV.decode(BackupCSV.encode(records, calendar: calendar), calendar: calendar), existing: [])
        XCTAssertEqual(plan.new.count, records.count)
        XCTAssertEqual(plan.newDeleted.map(\.id), [records[1].id])
        XCTAssertEqual(plan.newLive.count, records.count - 1)
    }

    func testRowRepeatedInFileAndAlreadyStoredCountsAsAlreadyInGeorge() throws {
        let text = "date,time,pulse\n2026-11-05,07:05,64\n2026-11-05,07:05,64\n"
        let stored = [EntryRecord(timestamp: date(2026, 11, 5, 7, 5), readings: Readings(pulse: 64))]
        let plan = ImportPlan.make(rows: try BackupCSV.decode(text, calendar: calendar), existing: stored)
        XCTAssertTrue(plan.new.isEmpty)
        XCTAssertEqual(plan.duplicates.count, 2)
        XCTAssertTrue(plan.repeatedInFile.isEmpty)
    }

    func testDeletedEntriesAreNotResurrected() throws {
        var deleted = sample()[0]
        deleted.deletedAt = date(2026, 11, 20)
        let text = "date,time,systolic,diastolic,pulse,weight_lb,glucose_mg_dl\n2026-11-01,01:30,128,76,64,182.4,104\n"
        let plan = ImportPlan.make(rows: try BackupCSV.decode(text, calendar: calendar), existing: [deleted])
        XCTAssertTrue(plan.new.isEmpty)
        XCTAssertEqual(plan.duplicates.count, 1)
    }

    func testSameMinuteDifferentValuesIsNotADuplicate() {
        let a = EntryRecord(timestamp: date(2026, 11, 5, 7, 5), readings: Readings(pulse: 64))
        let b = EntryRecord(timestamp: date(2026, 11, 5, 7, 5).addingTimeInterval(40), readings: Readings(pulse: 64))
        let c = EntryRecord(timestamp: date(2026, 11, 5, 7, 5), readings: Readings(pulse: 65))
        XCTAssertEqual(ImportPlan.fingerprint(a), ImportPlan.fingerprint(b))
        XCTAssertNotEqual(ImportPlan.fingerprint(a), ImportPlan.fingerprint(c))
    }

    // MARK: Automatic backup must not replace a fuller file

    func testBackupFileFromAnUpToDateDeviceIsNotSuperseded() throws {
        let local = sample()
        let inFile = try BackupCSV.entriesInBackup("\u{FEFF}" + BackupCSV.encode(local, calendar: calendar), calendar: calendar)
        XCTAssertFalse(BackupCSV.isSuperseded(existing: inFile, local: local))
        // A file with fewer entries than this device (it was written before the latest reading) may be replaced.
        XCTAssertFalse(BackupCSV.isSuperseded(existing: Array(inFile.dropLast()), local: local))
        XCTAssertFalse(BackupCSV.isSuperseded(existing: [], local: local))
    }

    func testBackupFileWithAnEntryThisDeviceLacksIsSuperseded() throws {
        let other = sample()
        let staleDevice = Array(other.dropLast())
        let inFile = try BackupCSV.entriesInBackup(BackupCSV.encode(other, calendar: calendar), calendar: calendar)
        XCTAssertTrue(BackupCSV.isSuperseded(existing: inFile, local: staleDevice))
    }

    func testBackupFileWithANewerEditOrDeleteIsSuperseded() throws {
        let local = sample()
        var other = local
        other[0].deletedAt = date(2026, 12, 1, 9)
        other[0].modifiedAt = date(2026, 12, 1, 9)
        let inFile = try BackupCSV.entriesInBackup(BackupCSV.encode(other, calendar: calendar), calendar: calendar)
        XCTAssertTrue(BackupCSV.isSuperseded(existing: inFile, local: local))
        // The device that made the change is not held back by its own older file.
        XCTAssertFalse(BackupCSV.isSuperseded(existing: try BackupCSV.entriesInBackup(BackupCSV.encode(local, calendar: calendar), calendar: calendar), local: other))
    }

    func testSubSecondLocalTimesMatchTheFile() throws {
        var local = sample()
        local[0].modifiedAt = local[0].modifiedAt.addingTimeInterval(0.75)
        let inFile = try BackupCSV.entriesInBackup(BackupCSV.encode(local, calendar: calendar), calendar: calendar)
        XCTAssertFalse(BackupCSV.isSuperseded(existing: inFile, local: local))
    }

    func testEmptyBackupFileHoldsNothing() throws {
        XCTAssertEqual(try BackupCSV.entriesInBackup("", calendar: calendar), [])
        XCTAssertEqual(try BackupCSV.entriesInBackup("\u{FEFF}", calendar: calendar), [])
        XCTAssertThrowsError(try BackupCSV.entriesInBackup("hello,world\n1,2\n", calendar: calendar))
    }
}
