import AppKit

/// Menu bar bookends: a fixed bookend and shelf board, with books of varied heights filling rightward
/// as the disk fills. The end book leans back on its neighbour; at the last stage it tips off the shelf's end.
/// Drawn in black with alpha only and marked template, so the system tints it for light/dark and highlight.
enum TrayIcon {
    static let size = NSSize(width: 25, height: 22)

    // Geometry (flipped, pt).
    /// Bottom of the shelf board; the board's top sits 1.5pt above it.
    private static let deskY: CGFloat = 20.6
    private static let shelfTop: CGFloat = deskY - 1.5
    private static let shelfEnd: CGFloat = 18.2
    /// Clear border knocked out around each book, so books read apart from each other and the shelf.
    private static let gap: CGFloat = 0.8
    /// Books in arrival order: (width, height).
    private static let books: [(CGFloat, CGFloat)] = [(2.4, 14.0), (1.9, 11.4), (2.4, 13.0), (1.9, 10.4), (2.6, 9.0)]

    private static func bookCount(_ stage: TrayStage) -> Int {
        switch stage {
        case .empty: return 2
        case .low: return 3
        case .tall: return 4
        case .overflowing: return 5 // the last one tipping off the end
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
        let shown = bookCount(stage)
        let base = shelfTop - gap
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        // Bookend upright (rounded top) and the shelf board it stands on: one L, fixed at every stage.
        fill(rect(0.4, 2.4, 2.2, deskY - 2.4, r: 1.1))
        fill(rect(0.4, shelfTop, shelfEnd - 0.4, deskY - shelfTop, r: 0.5))
        var x: CGFloat = 2.6 + gap
        for i in 0..<shown {
            let (w, h) = books[i]
            let last = i == shown - 1
            var book = rect(x, base - h, w, h, r: 0.45)
            var band = rect(x, base - h + 2.0, w, 0.7)
            if last && stage != .overflowing {
                // Leans back against its neighbour: foot slides out, top rests on the neighbour.
                let deg: CGFloat = -12, slide = h * sin(12 * .pi / 180)
                let t = AffineTransform(translationByX: slide, byY: 0)
                book = rotated(book, deg, about: NSPoint(x: x, y: base)); book.transform(using: t)
                band = rotated(band, deg, about: NSPoint(x: x, y: base)); band.transform(using: t)
            } else if last {
                // Tipping off the end of the shelf.
                let pivot = NSPoint(x: shelfEnd, y: base + gap)
                let t = AffineTransform(translationByX: shelfEnd - (x + w), byY: gap)
                book.transform(using: t); band.transform(using: t)
                book = rotated(book, 40, about: pivot)
                band = NSBezierPath() // no spine band: reads as a falling book, not a pencil
            }
            knock(book, in: ctx)
            fill(book)
            // Spine band cut clear across the book.
            ctx.saveGState(); ctx.setBlendMode(.destinationOut); fill(band); ctx.restoreGState()
            x += w + gap
        }
        ctx.endTransparencyLayer()
    }

    private static func fill(_ p: NSBezierPath) {
        NSColor.black.setFill()
        p.fill()
    }

    /// Erase a path's fill plus a `gap`-wide border around it.
    private static func knock(_ p: NSBezierPath, in ctx: CGContext) {
        ctx.saveGState()
        ctx.setBlendMode(.destinationOut)
        NSColor.black.setFill(); p.fill()
        NSColor.black.setStroke(); p.lineWidth = gap * 2; p.lineJoinStyle = .round; p.stroke()
        ctx.restoreGState()
    }

    private static func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, r: CGFloat = 0) -> NSBezierPath {
        NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r)
    }

    private static func rotated(_ p: NSBezierPath, _ deg: CGFloat, about c: NSPoint) -> NSBezierPath {
        let q = p.copy() as! NSBezierPath
        var t = AffineTransform(translationByX: -c.x, byY: -c.y)
        t.append(AffineTransform(rotationByDegrees: deg))
        t.append(AffineTransform(translationByX: c.x, byY: c.y))
        q.transform(using: t)
        return q
    }
}
