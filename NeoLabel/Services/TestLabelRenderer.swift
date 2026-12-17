//
//  TestLabelRenderer.swift
//  NeoLabel
//
//  Draws a one page PDF with a few lines of text, sized like the label.
//  Used by PrinterService.printTestLabel.
//

import AppKit

enum TestLabelRenderer {
    /// Used when the media name has an unknown format. `lp -o fit-to-page` scales it anyway.
    static let fallbackSize = CGSize(width: 162, height: 90)

    /// Page size in points (1/72 inch) for a CUPS PageSize name. See MediaSize.
    static func pageSize(forMedia name: String?) -> CGSize {
        guard let name, let size = MediaSize.points(for: name) else { return fallbackSize }
        return size
    }

    /// Returns PDF data with one line of text per entry, written along the
    /// long side of the label so it stays readable on narrow labels.
    static func makePDF(lines: [String], pageSize: CGSize) -> Data {
        let data = NSMutableData()
        var mediaBox = CGRect(origin: .zero, size: pageSize)
        guard let consumer = CGDataConsumer(data: data),
              let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            return Data()
        }

        context.beginPDFPage(nil)

        // Rotate 90° for portrait labels, so text runs along the length.
        let isPortrait = pageSize.height > pageSize.width
        let area = isPortrait ? CGSize(width: pageSize.height, height: pageSize.width) : pageSize
        if isPortrait {
            context.translateBy(x: pageSize.width, y: 0)
            context.rotate(by: .pi / 2)
        }

        // AppKit text drawing needs an NSGraphicsContext around the PDF context.
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)

        let margin = min(area.width, area.height) * 0.08
        let lineHeight = (area.height - 2 * margin) / CGFloat(max(lines.count, 1))
        let longest = CGFloat(lines.map(\.count).max() ?? 1)
        // Fit the height of a line and the width of the longest line (about 0.6 em per character).
        let fontSize = min(lineHeight * 0.8, (area.width - 2 * margin) / (longest * 0.6))

        for (index, line) in lines.enumerated() {
            let font = index == 0 ? NSFont.boldSystemFont(ofSize: fontSize) : NSFont.systemFont(ofSize: fontSize)
            let y = area.height - margin - CGFloat(index + 1) * lineHeight
            let rect = CGRect(x: margin, y: y, width: area.width - 2 * margin, height: lineHeight)
            (line as NSString).draw(in: rect, withAttributes: [.font: font, .foregroundColor: NSColor.black])
        }

        NSGraphicsContext.restoreGraphicsState()
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }
}
