import XCTest
@testable import GeorgeCore

final class ReportContentTests: XCTestCase {
    private let locale = Locale(identifier: "en_US")
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        calendar.locale = Locale(identifier: "en_US")
        return calendar
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    func testRowsAreInPeriodSortedAndExcludeDeleted() throws {
        let records = [
            EntryRecord(timestamp: date(2026, 11, 30, 23, 59), readings: Readings(pulse: 70)),
            EntryRecord(timestamp: date(2026, 11, 1, 0, 0), readings: Readings(bloodPressure: BloodPressure(systolic: 128, diastolic: 76), weight: 182.4),
                        tags: [.bloodPressure: ["Morning"], .weight: ["Morning", "Fasting"]], note: "  ok  "),
            EntryRecord(timestamp: date(2026, 10, 31, 23, 59), readings: Readings(pulse: 1)),
            EntryRecord(timestamp: date(2026, 12, 1, 0, 0), readings: Readings(pulse: 2)),
            EntryRecord(timestamp: date(2026, 11, 15, 8, 0), readings: Readings(pulse: 3), deletedAt: date(2026, 11, 16))
        ]
        let report = try ReportContent.make(
            patientName: "George Example", dateOfBirth: DateOfBirth(year: 1948, month: 3, day: 9),
            period: .month(containing: date(2026, 11, 10)), records: records,
            generatedAt: date(2026, 12, 4, 10), calendar: calendar, locale: locale
        )
        XCTAssertEqual(report.rows.count, 2)
        XCTAssertEqual(report.rows[0].bloodPressure, "128/76")
        XCTAssertEqual(report.rows[0].weight, "182.4")
        XCTAssertEqual(report.rows[0].pulse, "")
        XCTAssertEqual(report.rows[0].tags, "Morning, Fasting")
        XCTAssertEqual(report.rows[0].note, "ok")
        XCTAssertEqual(report.rows[1].pulse, "70")
        XCTAssertEqual(report.rows[0].cells.count, ReportContent.columnTitles.count)
        XCTAssertEqual(report.dateOfBirth, "Mar 9, 1948")
        XCTAssertEqual(report.periodDescription, "Nov 1, 2026 to Nov 30, 2026")
        XCTAssertEqual(report.generatedDescription, "Dec 4, 2026")
    }

    func testEmptyPeriodThrowsInsteadOfMakingABlankReport() {
        let records = [EntryRecord(timestamp: date(2026, 10, 5), readings: Readings(pulse: 70))]
        XCTAssertThrowsError(try ReportContent.make(
            patientName: "G", dateOfBirth: nil, period: .month(containing: date(2026, 11, 10)), records: records,
            generatedAt: date(2026, 12, 4), calendar: calendar, locale: locale
        )) { XCTAssertEqual($0 as? ReportContent.Problem, .noEntries) }
    }

    func testDateOfBirthStorage() {
        let dob = DateOfBirth(year: 1948, month: 3, day: 9)
        XCTAssertEqual(dob.storage, "1948-03-09")
        XCTAssertEqual(DateOfBirth(storage: "1948-03-09"), dob)
        XCTAssertNil(DateOfBirth(storage: "1948-13-09"))
        XCTAssertNil(DateOfBirth(storage: "nonsense"))
        // The birthday reads the same whatever zone the device is in.
        var tokyo = Calendar(identifier: .gregorian)
        tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        XCTAssertEqual(DateOfBirth(date: dob.date(calendar: tokyo), calendar: tokyo), dob)
        XCTAssertEqual(DateOfBirth(date: dob.date(calendar: calendar), calendar: calendar), dob)
    }
}
