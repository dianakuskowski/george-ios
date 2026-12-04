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
        /// Row indexes on each page.
        var pages: [[Int]]
        var rowHeights: [CGFloat]
    }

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
                for rowIndex in rowIndexes {
                    y = drawRow(content.rows[rowIndex].cells, at: y, height: layout.rowHeights[rowIndex], font: bodyFont, shaded: false)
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

        // A single enormous note may not be taller than a page; it is clipped rather than lost from the table.
        let heights = content.rows.map { min(rowHeight($0.cells, font: bodyFont), available) }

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
        return Layout(pages: pages, rowHeights: heights)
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
