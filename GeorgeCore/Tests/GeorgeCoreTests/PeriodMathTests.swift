import XCTest
@testable import GeorgeCore

final class PeriodMathTests: XCTestCase {
    private func calendar(_ zone: String, firstWeekday: Int = 1) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        calendar.firstWeekday = firstWeekday
        calendar.locale = Locale(identifier: "en_US")
        return calendar
    }

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0, in calendar: Calendar) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    func testDaySpanIsMidnightToMidnight() {
        let cal = calendar("America/New_York")
        let span = PeriodMath.span(for: .day(date(2026, 11, 5, 14, 30, in: cal)), calendar: cal)
        XCTAssertEqual(span.start, date(2026, 11, 5, in: cal))
        XCTAssertEqual(span.end, date(2026, 11, 6, in: cal))
        XCTAssertTrue(span.contains(date(2026, 11, 5, 0, 0, in: cal)))
        XCTAssertTrue(span.contains(date(2026, 11, 5, 23, 59, in: cal)))
        XCTAssertFalse(span.contains(date(2026, 11, 6, 0, 0, in: cal)))
    }

    // US clocks go forward on 8 March 2026: that local day is 23 hours long.
    func testSpringForwardDayIs23Hours() {
        let cal = calendar("America/New_York")
        let span = PeriodMath.span(for: .day(date(2026, 3, 8, 12, in: cal)), calendar: cal)
        XCTAssertEqual(span.end.timeIntervalSince(span.start), 23 * 3600)
        XCTAssertTrue(span.contains(date(2026, 3, 8, 23, 30, in: cal)))
        XCTAssertFalse(span.contains(date(2026, 3, 9, 0, 0, in: cal)))
    }

    // US clocks go back on 1 November 2026: that local day is 25 hours long.
    func testFallBackDayIs25Hours() {
        let cal = calendar("America/New_York")
        let span = PeriodMath.span(for: .day(date(2026, 11, 1, 12, in: cal)), calendar: cal)
        XCTAssertEqual(span.end.timeIntervalSince(span.start), 25 * 3600)
        XCTAssertTrue(span.contains(date(2026, 11, 1, 23, 59, in: cal)))
        XCTAssertFalse(span.contains(date(2026, 11, 2, 0, 0, in: cal)))
    }

    func testWeekAcrossSpringForwardHasSevenLocalDays() {
        let cal = calendar("America/New_York")
        let span = PeriodMath.span(for: .week(containing: date(2026, 3, 10, in: cal)), calendar: cal)
        XCTAssertEqual(span.start, date(2026, 3, 8, in: cal))
        XCTAssertEqual(span.end, date(2026, 3, 15, in: cal))
        XCTAssertEqual(span.end.timeIntervalSince(span.start), 7 * 86_400 - 3600)
    }

    func testWeekRespectsFirstWeekday() {
        let cal = calendar("Europe/London", firstWeekday: 2)
        let span = PeriodMath.span(for: .week(containing: date(2026, 11, 5, in: cal)), calendar: cal)
        XCTAssertEqual(span.start, date(2026, 11, 2, in: cal))
        XCTAssertEqual(span.end, date(2026, 11, 9, in: cal))
    }

    func testMonthContainingClockChange() {
        let cal = calendar("America/Los_Angeles")
        let span = PeriodMath.span(for: .month(containing: date(2026, 11, 20, in: cal)), calendar: cal)
        XCTAssertEqual(span.start, date(2026, 11, 1, in: cal))
        XCTAssertEqual(span.end, date(2026, 12, 1, in: cal))
        XCTAssertTrue(span.contains(date(2026, 11, 30, 23, 59, in: cal)))
        XCTAssertFalse(span.contains(date(2026, 10, 31, 23, 59, in: cal)))
    }

    func testCustomRangeIsInclusiveAndOrderIndependent() {
        let cal = calendar("America/Chicago")
        let a = date(2026, 10, 28, 9, in: cal)
        let b = date(2026, 11, 3, 18, in: cal)
        let span = PeriodMath.span(for: .custom(start: a, end: b), calendar: cal)
        XCTAssertEqual(span, PeriodMath.span(for: .custom(start: b, end: a), calendar: cal))
        XCTAssertEqual(span.start, date(2026, 10, 28, in: cal))
        XCTAssertEqual(span.end, date(2026, 11, 4, in: cal))
        XCTAssertTrue(span.contains(date(2026, 11, 3, 23, 59, in: cal)))
        XCTAssertEqual(span.lastDay(calendar: cal), date(2026, 11, 3, in: cal))
    }

    // Some zones skip midnight itself when clocks change (Santiago, 6 September 2026).
    func testDayWhereMidnightDoesNotExist() {
        let cal = calendar("America/Santiago")
        let noon = date(2026, 9, 6, 12, in: cal)
        let span = PeriodMath.span(for: .day(noon), calendar: cal)
        XCTAssertTrue(span.contains(noon))
        XCTAssertLessThan(span.start, noon)
        XCTAssertGreaterThan(span.end, noon)
        XCTAssertTrue(cal.isDate(span.start, inSameDayAs: noon))
        XCTAssertFalse(cal.isDate(span.end, inSameDayAs: noon))
    }

    // The same instant belongs to different days depending on the device's zone.
    func testBoundariesFollowTheCalendarZone() {
        let ny = calendar("America/New_York")
        let tokyo = calendar("Asia/Tokyo")
        let instant = date(2026, 11, 5, 22, in: ny)
        XCTAssertEqual(PeriodMath.isoDay(instant, calendar: ny), "2026-11-05")
        XCTAssertEqual(PeriodMath.isoDay(instant, calendar: tokyo), "2026-11-06")
    }

    func testLastFullMonth() {
        let cal = calendar("America/New_York")
        let period = PeriodMath.lastFullMonth(before: date(2026, 12, 4, 10, in: cal), calendar: cal)
        let span = PeriodMath.span(for: period, calendar: cal)
        XCTAssertEqual(span.start, date(2026, 11, 1, in: cal))
        XCTAssertEqual(span.end, date(2026, 12, 1, in: cal))
    }

    func testLastFullMonthAcrossNewYear() {
        let cal = calendar("America/New_York")
        let period = PeriodMath.lastFullMonth(before: date(2027, 1, 1, 0, 5, in: cal), calendar: cal)
        XCTAssertEqual(PeriodMath.fileName(for: period, calendar: cal), "George 2026-12.pdf")
    }

    func testLastFullMonthFromThe31st() {
        let cal = calendar("America/New_York")
        let period = PeriodMath.lastFullMonth(before: date(2026, 3, 31, 9, in: cal), calendar: cal)
        XCTAssertEqual(PeriodMath.fileName(for: period, calendar: cal), "George 2026-02.pdf")
    }

    func testExportDefaultMovesOnWhenTheMonthChanges() {
        let cal = calendar("America/New_York")
        let november20 = ExportDates.lastFullMonth(now: date(2026, 11, 20, 9, in: cal), calendar: cal)
        XCTAssertEqual(november20, ExportDates(anchor: date(2026, 10, 1, in: cal), firstDay: date(2026, 10, 1, in: cal), lastDay: date(2026, 10, 31, in: cal)))
        let december2 = ExportDates.lastFullMonth(now: date(2026, 12, 2, 9, in: cal), calendar: cal)

        // Untouched: everything moves to November.
        XCTAssertEqual(ExportDates.refreshed(current: november20, applied: november20, fresh: december2), december2)

        // A day she picked herself is kept; the untouched custom range still moves.
        var chosen = november20
        chosen.anchor = date(2026, 10, 15, in: cal)
        let result = ExportDates.refreshed(current: chosen, applied: november20, fresh: december2)
        XCTAssertEqual(result.anchor, date(2026, 10, 15, in: cal))
        XCTAssertEqual(result.firstDay, december2.firstDay)
        XCTAssertEqual(result.lastDay, date(2026, 11, 30, in: cal))
    }

    func testExportDefaultFollowsATimeZoneChange() {
        let ny = calendar("America/New_York")
        let chicago = calendar("America/Chicago")
        let now = date(2026, 12, 2, 9, in: ny)
        let applied = ExportDates.lastFullMonth(now: now, calendar: ny)
        let fresh = ExportDates.lastFullMonth(now: now, calendar: chicago)
        let result = ExportDates.refreshed(current: applied, applied: applied, fresh: fresh)
        XCTAssertEqual(PeriodMath.isoDay(result.anchor, calendar: chicago), "2026-11-01")
        XCTAssertEqual(PeriodMath.isoDay(result.lastDay, calendar: chicago), "2026-11-30")
    }

    func testFileNames() {
        let cal = calendar("America/New_York")
        XCTAssertEqual(PeriodMath.fileName(for: .month(containing: date(2026, 11, 9, in: cal)), calendar: cal), "George 2026-11.pdf")
        XCTAssertEqual(PeriodMath.fileName(for: .day(date(2026, 11, 5, 8, in: cal)), calendar: cal), "George 2026-11-05.pdf")
        XCTAssertEqual(PeriodMath.fileName(for: .week(containing: date(2026, 11, 5, in: cal)), calendar: cal), "George 2026-11-01 to 2026-11-07.pdf")
        XCTAssertEqual(
            PeriodMath.fileName(for: .custom(start: date(2026, 10, 28, in: cal), end: date(2026, 11, 3, in: cal)), calendar: cal),
            "George 2026-10-28 to 2026-11-03.pdf"
        )
        XCTAssertEqual(
            PeriodMath.fileName(for: .custom(start: date(2026, 11, 3, 8, in: cal), end: date(2026, 11, 3, 20, in: cal)), calendar: cal),
            "George 2026-11-03.pdf"
        )
    }

    func testSoftDeleteWindow() {
        let cal = calendar("America/New_York")
        let now = date(2026, 12, 4, 10, in: cal)
        XCTAssertTrue(SoftDelete.isRecoverable(deletedAt: date(2026, 11, 5, 9, in: cal), now: now, calendar: cal))
        XCTAssertFalse(SoftDelete.isRecoverable(deletedAt: date(2026, 11, 3, 9, in: cal), now: now, calendar: cal))
    }
}
