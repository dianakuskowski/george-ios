import GeorgeCore
import PDFKit
import XCTest
@testable import George

final class PDFReportTests: XCTestCase {
    private let locale = Locale(identifier: "en_US")
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        calendar.locale = Locale(identifier: "en_US")
        return calendar
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 8, _ min: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    private func makeContent(entries: Int, note: (Int) -> String = { _ in "" }) throws -> ReportContent {
        let records = (0..<entries).map { index in
            EntryRecord(
                timestamp: date(2026, 11, 1 + index % 30, 7 + index / 30, index % 60),
                readings: Readings(bloodPressure: BloodPressure(systolic: 120 + index % 20, diastolic: 70 + index % 10),
                                   pulse: 60 + index % 15, weight: 180 + Double(index % 7) / 10, glucose: 95 + index % 30),
                tags: [.bloodPressure: ["Morning"], .glucose: ["Fasting"]],
                note: note(index)
            )
        }
        return try ReportContent.make(
            patientName: "George Example", dateOfBirth: DateOfBirth(year: 1948, month: 3, day: 9),
            period: .month(containing: date(2026, 11, 15)), records: records,
            generatedAt: date(2026, 12, 4), calendar: calendar, locale: locale
        )
    }

    private func document(_ content: ReportContent) throws -> (PDFDocument, Data) {
        let data = PDFReportRenderer.render(content)
        return (try XCTUnwrap(PDFDocument(data: data)), data)
    }

    /// PDF text extraction can insert line breaks; compare with all whitespace removed.
    private func squashed(_ text: String?) -> String {
        (text ?? "").components(separatedBy: .whitespacesAndNewlines).joined()
    }

    func testSinglePageHasHeaderColumnsAndRows() throws {
        let content = try makeContent(entries: 3)
        let (pdf, _) = try document(content)
        XCTAssertEqual(pdf.pageCount, 1)
        let text = squashed(pdf.page(at: 0)?.string)
        XCTAssertTrue(text.contains("GeorgeExample"))
        XCTAssertTrue(text.contains(squashed("Date of birth: Mar 9, 1948")))
        XCTAssertTrue(text.contains(squashed("Period: Nov 1, 2026 to Nov 30, 2026")))
        XCTAssertTrue(text.contains(squashed("Generated: Dec 4, 2026")))
        XCTAssertTrue(text.contains(squashed("Page 1 of 1")))
        for title in ReportContent.columnTitles {
            XCTAssertTrue(text.contains(squashed(title)), "missing column \(title)")
        }
        for row in content.rows {
            for cell in row.cells where !cell.isEmpty {
                XCTAssertTrue(text.contains(squashed(cell)), "missing cell \(cell)")
            }
        }
    }

    func testHeaderRepeatsOnEveryPageWithPageNumbers() throws {
        let content = try makeContent(entries: 90)
        let (pdf, _) = try document(content)
        XCTAssertGreaterThan(pdf.pageCount, 1)
        for index in 0..<pdf.pageCount {
            let text = squashed(pdf.page(at: index)?.string)
            XCTAssertTrue(text.contains("GeorgeExample"), "page \(index + 1) has no patient name")
            XCTAssertTrue(text.contains(squashed("Date of birth: Mar 9, 1948")))
            XCTAssertTrue(text.contains(squashed("Period: Nov 1, 2026 to Nov 30, 2026")))
            XCTAssertTrue(text.contains(squashed("Generated: Dec 4, 2026")))
            XCTAssertTrue(text.contains(squashed("Page \(index + 1) of \(pdf.pageCount)")))
            XCTAssertTrue(text.contains(squashed("Glucose (mg/dL)")), "page \(index + 1) has no column titles")
        }
    }

    func testEveryRowAppearsExactlyOnceAcrossPages() throws {
        let content = try makeContent(entries: 90) { "note-\($0)-end" }
        let layout = PDFReportRenderer.layout(for: content)
        XCTAssertEqual(layout.pages.flatMap { $0 }, Array(0..<90))
        XCTAssertFalse(layout.pages.contains { $0.isEmpty })

        let (pdf, _) = try document(content)
        let all = (0..<pdf.pageCount).map { squashed(pdf.page(at: $0)?.string) }.joined()
        for index in 0..<90 {
            XCTAssertEqual(all.components(separatedBy: "note-\(index)-end").count - 1, 1, "row \(index)")
        }
    }

    func testRowsNeverRunOffThePage() throws {
        let content = try makeContent(entries: 90) { $0 % 4 == 0 ? String(repeating: "wrapping words ", count: 12) : "" }
        let layout = PDFReportRenderer.layout(for: content)
        // The real limit: rows start below the page header and the column titles.
        let limit = PDFReportRenderer.bodyAvailableHeight
        XCTAssertLessThan(limit, PDFReportRenderer.pageSize.height - PDFReportRenderer.margin * 2 - 46)
        for page in layout.pages {
            XCTAssertLessThanOrEqual(page.map { layout.rowHeights[$0] }.reduce(0, +), limit)
        }
    }

    func testLongNotesWrapInsteadOfBeingCutOff() throws {
        let long = (1...60).map { "word\($0)" }.joined(separator: " ")
        let short = try makeContent(entries: 1)
        let wrapped = try makeContent(entries: 1) { _ in long }
        XCTAssertGreaterThan(
            PDFReportRenderer.layout(for: wrapped).rowHeights[0],
            PDFReportRenderer.layout(for: short).rowHeights[0] * 3
        )
        let (pdf, _) = try document(wrapped)
        let text = squashed(pdf.page(at: 0)?.string)
        for number in 1...60 {
            XCTAssertTrue(text.contains("word\(number)"), "word\(number) was lost")
        }
    }

    /// A note taller than a whole page (possible from a CSV import) is split across pages, never cut off.
    func testNoteTallerThanAPageIsSplitAcrossPagesWithNothingLost() throws {
        let tokens = (1...420).map { "w\($0)x" }
        let huge = tokens.joined(separator: " ")
        let content = try makeContent(entries: 3) { $0 == 1 ? huge : "short note \($0)" }
        let layout = PDFReportRenderer.layout(for: content)

        XCTAssertGreaterThan(layout.sourceRows.filter { $0 == 1 }.count, 1, "the huge note is split")
        XCTAssertEqual(layout.sourceRows.filter { $0 != 1 }.count, 2, "other rows are not split")
        for height in layout.rowHeights {
            XCTAssertLessThanOrEqual(height, PDFReportRenderer.bodyAvailableHeight)
        }
        // Every piece fits without clipping.
        for (index, cells) in layout.pieces.enumerated() {
            XCTAssertLessThanOrEqual(PDFReportRenderer.textHeight(cells[PDFReportRenderer.noteColumn], column: PDFReportRenderer.noteColumn) + 8,
                                     layout.rowHeights[index] + 0.5)
        }

        let (pdf, _) = try document(content)
        XCTAssertGreaterThan(pdf.pageCount, 1)
        let all = (0..<pdf.pageCount).map { squashed(pdf.page(at: $0)?.string) }.joined()
        for token in tokens {
            XCTAssertEqual(all.components(separatedBy: token).count - 1, 1, "\(token) must appear exactly once")
        }
        XCTAssertTrue(all.contains(squashed(PDFReportRenderer.continuedMark)))
    }

    func testEveryDateOfTheYearFitsOnOneLine() throws {
        let records = (0..<365).map { day in
            EntryRecord(timestamp: date(2026, 1, 1 + day, 8), readings: Readings(pulse: 64))
        }
        let content = try ReportContent.make(
            patientName: "George Example", dateOfBirth: nil,
            period: .custom(start: date(2026, 1, 1), end: date(2026, 12, 31)), records: records,
            generatedAt: date(2027, 1, 2), calendar: calendar, locale: locale
        )
        XCTAssertEqual(content.rows.count, 365)
        let oneLine = PDFReportRenderer.textHeight("Wed", column: 0)
        for row in content.rows {
            XCTAssertEqual(PDFReportRenderer.textHeight(row.cells[0], column: 0), oneLine, "\(row.cells[0]) wraps")
        }
    }

    func testFileIsSmallAndContainsNoImages() throws {
        let (_, data) = try document(try makeContent(entries: 90) { "note \($0)" })
        XCTAssertLessThan(data.count, 300_000, "a text-only month should be well under 300 KB")
        let raw = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(raw.contains("/Subtype /Image"))
        XCTAssertFalse(raw.contains("/Subtype/Image"))
    }

    func testPageIsLetterLandscape() throws {
        let (pdf, _) = try document(try makeContent(entries: 1))
        let bounds = try XCTUnwrap(pdf.page(at: 0)).bounds(for: .mediaBox)
        XCTAssertEqual(bounds.size, CGSize(width: 792, height: 612))
    }

    func testEmptyPeriodProducesNoReport() {
        XCTAssertThrowsError(try ReportContent.make(
            patientName: "George Example", dateOfBirth: nil,
            period: .month(containing: date(2026, 11, 15)), records: [],
            generatedAt: date(2026, 12, 4), calendar: calendar, locale: locale
        )) { XCTAssertEqual($0 as? ReportContent.Problem, .noEntries) }
    }
}
