import AppKit

/// Menu bar inbox tray: the `tray` symbol with a paper stack drawn in that grows with disk use,
/// and a top sheet sliding off the edge once the disk is nearly full.
/// Drawn in black with alpha only and marked template, so the system tints it for light/dark and highlight.
enum TrayIcon {
    /// Symbol plus headroom above for a tall stack and room on the right for the sliding sheet.
    static let size = NSSize(width: 25, height: 22)
    private static let symbolConfig = NSImage.SymbolConfiguration(pointSize: 16, weight: .regular)

    // Geometry (flipped, pt). Drawn at (1, 4), the 16pt `tray` symbol's ink spans x 3.5–21.5,
    // with the back rim at y 6–7, the front lip at y 12 and the bottom at y 19.5.
    // The tallest stack reaches y 2, so the full extent (2–19.5) sits centered in the 22pt canvas.
    // Sheets are whole points on whole-point rows (1pt sheet, 1pt gap) so they stay crisp at 1x.
    private static let symbolOrigin = NSPoint(x: 1, y: 4)
    private static let sheetX: CGFloat = 8, sheetWidth: CGFloat = 9, sheetHeight: CGFloat = 1
    /// Bottom sheet's row, inside the tray just behind the lip; each sheet above sits `pitch` higher.
    private static let firstSheetY: CGFloat = 10, pitch: CGFloat = 2
    /// Clear border knocked out of the tray around each sheet, so sheets read apart from the rim.
    private static let gap: CGFloat = 1

    private static func sheetCount(_ stage: TrayStage) -> Int {
        switch stage {
        case .empty: return 0
        case .low: return 2
        case .tall: return 5
        case .overflowing: return 4 // plus the sliding sheet
        }
    }

    static func image(for stage: TrayStage) -> NSImage {
        let image = NSImage(size: size, flipped: true) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            draw(stage, in: ctx)
            return true
        }
        image.isTemplate = true
        return image
    }

    static func draw(_ stage: TrayStage, in ctx: CGContext) {
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        if let symbol = NSImage(systemSymbolName: "tray", accessibilityDescription: nil)?
            .withSymbolConfiguration(symbolConfig) {
            let rect = NSRect(origin: symbolOrigin, size: symbol.size)
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            symbol.draw(in: rect)
            NSColor.black.setFill()
            rect.fill(using: .sourceAtop)
            ctx.endTransparencyLayer()
        }

        var sheets: [NSBezierPath] = (0..<sheetCount(stage)).map { i in
            let y = firstSheetY - CGFloat(i) * pitch
            return NSBezierPath(rect: NSRect(x: sheetX, y: y, width: sheetWidth, height: sheetHeight))
        }
        if stage == .overflowing { sheets.append(slidingSheet()) }

        for sheet in sheets {
            // Knock a clear border out of whatever is underneath, then fill the sheet.
            ctx.saveGState()
            ctx.setBlendMode(.clear)
            ctx.setLineWidth(gap * 2)
            ctx.addPath(sheet.cgPath)
            ctx.drawPath(using: .fillStroke)
            ctx.restoreGState()
            NSColor.black.setFill()
            sheet.fill()
        }
        ctx.endTransparencyLayer()
    }

    /// The top sheet, tipped down to the right and hanging past the tray's right edge.
    private static let slideFrom = NSPoint(x: 12.5, y: 2.6), slideTo = NSPoint(x: 24.4, y: 10.4)

    private static func slidingSheet() -> NSBezierPath {
        let dx = slideTo.x - slideFrom.x, dy = slideTo.y - slideFrom.y
        let length = (dx * dx + dy * dy).squareRoot()
        let path = NSBezierPath(rect: NSRect(x: 0, y: -0.6, width: length, height: 1.2))
        var t = AffineTransform(translationByX: slideFrom.x, byY: slideFrom.y)
        t.rotate(byRadians: atan2(dy, dx))
        path.transform(using: t)
        return path
    }
}
