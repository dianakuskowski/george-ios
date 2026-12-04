import GeorgeCore
import UIKit

/// Draws a `ReportContent` as a PDF: a header on every page and one plain table.
/// Everything is drawn as text and thin lines, so files stay small and searchable.
/// No averages, summaries or charts, by design.
enum PDFReportRenderer {
    /// US Letter, landscape: eight columns need the width, and the note column needs room to wrap.
    static let pageSize = CGSize(width: 792, height: 612)
    static let margin: CGFloat = 36

    /// Share of the table width for: date, time, BP, pulse, weight, glucose, tags, note.
    /// The date column fits the widest US date ("Wed, Nov 25, 2026") on one line.
    private static let columnShares: [CGFloat] = [0.155, 0.085, 0.085, 0.075, 0.08, 0.09, 0.16, 0.27]
    private static let cellPadding: CGFloat = 4

    private static let bodyFont = UIFont.systemFont(ofSize: 10)
    private static let headFont = UIFont.boldSystemFont(ofSize: 9.5)
    private static let titleFont = UIFont.boldSystemFont(ofSize: 14)
    private static let metaFont = UIFont.systemFont(ofSize: 10)

    struct Layout {
        /// Piece indexes on each page.
        var pages: [[Int]]
        /// Height of each piece.
        var rowHeights: [CGFloat]
        /// The cells drawn for each piece. Usually one piece per entry; an entry whose note is taller
        /// than a page is split into several pieces, the later ones marked "(continued)".
        var pieces: [[String]]
        /// The entry (row of the report) each piece came from.
        var sourceRows: [Int]
    }

    static let noteColumn = 7
    static let continuedMark = "(continued)"
    static let continuesMark = "(continues on next page)"

    static func render(_ content: ReportContent) -> Data {
        let layout = layout(for: content)
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [
            kCGPDFContextTitle as String: "Health readings, \(content.periodDescription)",
            kCGPDFContextCreator as String: "George"
        ]
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: pageSize), format: format)
        return renderer.pdfData { context in
            for (pageIndex, rowIndexes) in layout.pages.enumerated() {
                context.beginPage()
                var y = drawHeader(content, page: pageIndex + 1, of: layout.pages.count)
                y = drawRow(ReportContent.columnTitles, at: y, height: tableHeaderHeight(), font: headFont, shaded: true)
                for pieceIndex in rowIndexes {
                    y = drawRow(layout.pieces[pieceIndex], at: y, height: layout.rowHeights[pieceIndex], font: bodyFont, shaded: false)
                }
            }
        }
    }

    // MARK: Layout

    /// Room for table rows on each page: below the page header and the column titles, above the bottom margin.
    static var bodyAvailableHeight: CGFloat {
        (pageSize.height - margin) - (margin + headerHeight + tableHeaderHeight())
    }

    static func layout(for content: ReportContent) -> Layout {
        let available = bodyAvailableHeight

        // A note taller than a page is split across pages ("Long notes wrap", BRIEF.md), never cut off.
        var pieces: [[String]] = []
        var sourceRows: [Int] = []
        for (index, row) in content.rows.enumerated() {
            for cells in split(row.cells, available: available) {
                pieces.append(cells)
                sourceRows.append(index)
            }
        }
        // `min` only matters if a non-note cell alone were taller than a page, which entries cannot produce.
        let heights = pieces.map { min(rowHeight($0, font: bodyFont), available) }

        var pages: [[Int]] = [[]]
        var used: CGFloat = 0
        for (index, height) in heights.enumerated() {
            if used + height > available, !(pages.last ?? []).isEmpty {
                pages.append([])
                used = 0
            }
            pages[pages.count - 1].append(index)
            used += height
        }
        return Layout(pages: pages, rowHeights: heights, pieces: pieces, sourceRows: sourceRows)
    }

    /// Splits a row whose note does not fit on one page. Each piece fits the page; every piece
    /// after the first repeats the date and time, and the note says where it continues.
    static func split(_ cells: [String], available: CGFloat) -> [[String]] {
        guard cells.count > noteColumn, rowHeight(cells, font: bodyFont) > available else { return [cells] }

        var result: [[String]] = []
        var base = cells
        var lead = ""
        var remaining = Array(cells[noteColumn])
        while true {
            var whole = base
            whole[noteColumn] = lead + String(remaining)
            if rowHeight(whole, font: bodyFont) <= available {
                result.append(whole)
                return result
            }
            func piece(_ count: Int) -> [String] {
                var cells = base
                let text = String(remaining[0..<count]).trimmingCharacters(in: .whitespacesAndNewlines)
                cells[noteColumn] = lead + text + " " + continuesMark
                return cells
            }
            // The longest start of the note that still fits.
            var low = 1, high = remaining.count - 1, best = 0
            while low <= high {
                let mid = (low + high) / 2
                if rowHeight(piece(mid), font: bodyFont) <= available { best = mid; low = mid + 1 } else { high = mid - 1 }
            }
            guard best > 0 else {
                // Other cells leave no room for any note text; draw as is rather than loop forever.
                result.append(whole)
                return result
            }
            // Break between words where possible.
            var cut = best
            if let space = remaining[0..<best].lastIndex(where: { $0.isWhitespace }), space > best / 2 {
                cut = space + 1
            }
            result.append(piece(cut))
            remaining = Array(String(remaining[cut...]).drop(while: { $0.isWhitespace }))
            if remaining.isEmpty { return result }

            // Later pieces: date and time only, so the reader knows which entry the text belongs to.
            base = cells.indices.map { $0 <= 1 ? cells[$0] : "" }
            lead = continuedMark + " "
        }
    }

    private static var tableWidth: CGFloat { pageSize.width - margin * 2 }

    private static var columnWidths: [CGFloat] { columnShares.map { $0 * tableWidth } }

    private static let headerHeight: CGFloat = 46

    private static func tableHeaderHeight() -> CGFloat {
        rowHeight(ReportContent.columnTitles, font: headFont)
    }

    /// Height of one cell's text in a column, without padding. Internal for tests.
    static func textHeight(_ text: String, column: Int) -> CGFloat {
        let box = CGSize(width: columnWidths[column] - cellPadding * 2, height: .greatestFiniteMagnitude)
        return ceil(NSAttributedString(string: text, attributes: attributes(bodyFont)).boundingRect(
            with: box, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil
        ).height)
    }

    private static func rowHeight(_ cells: [String], font: UIFont) -> CGFloat {
        var tallest: CGFloat = font.lineHeight
        for (cell, width) in zip(cells, columnWidths) where !cell.isEmpty {
            let box = CGSize(width: width - cellPadding * 2, height: .greatestFiniteMagnitude)
            let rect = NSAttributedString(string: cell, attributes: attributes(font)).boundingRect(
                with: box, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil
            )
            tallest = max(tallest, ceil(rect.height))
        }
        return tallest + cellPadding * 2
    }

    private static func attributes(_ font: UIFont) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        return [.font: font, .foregroundColor: UIColor.black, .paragraphStyle: paragraph]
    }

    // MARK: Drawing

    /// Draws the page header and returns the y position where the table starts.
    private static func drawHeader(_ content: ReportContent, page: Int, of pageCount: Int) -> CGFloat {
        let left = margin
        let width = tableWidth

        let name = content.patientName.isEmpty ? "Patient" : content.patientName
        NSAttributedString(string: name, attributes: attributes(titleFont))
            .draw(in: CGRect(x: left, y: margin, width: width * 0.6, height: 20))

        let pageText = NSAttributedString(string: "Page \(page) of \(pageCount)", attributes: rightAligned(metaFont))
        pageText.draw(in: CGRect(x: left + width * 0.6, y: margin + 3, width: width * 0.4, height: 16))

        var meta: [String] = []
        if !content.dateOfBirth.isEmpty { meta.append("Date of birth: \(content.dateOfBirth)") }
        meta.append("Period: \(content.periodDescription)")
        meta.append("Generated: \(content.generatedDescription)")
        NSAttributedString(string: meta.joined(separator: "     "), attributes: attributes(metaFont))
            .draw(in: CGRect(x: left, y: margin + 22, width: width, height: 16))

        return margin + headerHeight
    }

    private static func rightAligned(_ font: UIFont) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .right
        return [.font: font, .foregroundColor: UIColor.black, .paragraphStyle: paragraph]
    }

    /// Draws one table row and returns the y position below it.
    private static func drawRow(_ cells: [String], at y: CGFloat, height: CGFloat, font: UIFont, shaded: Bool) -> CGFloat {
        guard let cg = UIGraphicsGetCurrentContext() else { return y + height }
        let rowRect = CGRect(x: margin, y: y, width: tableWidth, height: height)

        if shaded {
            cg.setFillColor(UIColor(white: 0.9, alpha: 1).cgColor)
            cg.fill(rowRect)
        }

        var x = margin
        for (cell, width) in zip(cells, columnWidths) {
            let textRect = CGRect(x: x + cellPadding, y: y + cellPadding, width: width - cellPadding * 2, height: height - cellPadding * 2)
            if !cell.isEmpty {
                cg.saveGState()
                cg.clip(to: textRect.insetBy(dx: -1, dy: -1))
                NSAttributedString(string: cell, attributes: attributes(font))
                    .draw(with: textRect, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
                cg.restoreGState()
            }
            x += width
        }

        // Hairline under the row.
        cg.setStrokeColor(UIColor(white: 0.6, alpha: 1).cgColor)
        cg.setLineWidth(0.5)
        cg.move(to: CGPoint(x: margin, y: y + height))
        cg.addLine(to: CGPoint(x: margin + tableWidth, y: y + height))
        cg.strokePath()

        return y + height
    }
}
