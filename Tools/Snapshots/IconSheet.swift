import AppKit

/// Contact sheet of every `TrayStage`, rendered by the app's own `TrayIcon.draw`, at 1x and 2x,
/// tinted the way the system tints a template image on a light and a dark menu bar.
enum IconSheet {
    private static let bars: [(name: String, background: NSColor, ink: NSColor)] = [
        ("Light menu bar", NSColor(white: 0.93, alpha: 1), NSColor(white: 0, alpha: 0.85)),
        ("Dark menu bar", NSColor(white: 0.16, alpha: 1), NSColor(white: 1, alpha: 1)),
    ]
    private static let stages: [(TrayStage, String)] = [
        (.empty, "Under 60%"), (.low, "60–80%"), (.tall, "80–92%"), (.overflowing, "92% and up"),
    ]

    /// The icon rasterized at `scale` pixels per point, tinted with `ink`.
    static func raster(_ stage: TrayStage, scale: Int, ink: NSColor) -> NSBitmapImageRep {
        let w = Int(TrayIcon.size.width) * scale, h = Int(TrayIcon.size.height) * scale
        let rep = Bitmap.make(w, h)
        Bitmap.draw(into: rep) { ctx in
            ctx.translateBy(x: 0, y: CGFloat(h))
            ctx.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
            TrayIcon.draw(stage, in: ctx)
            ctx.setBlendMode(.sourceAtop)
            ctx.setFillColor(ink.cgColor)
            ctx.fill(CGRect(origin: .zero, size: TrayIcon.size))
        }
        return rep
    }

    static func render(to url: URL) throws {
        let zoom = 8 // 1x pixels drawn 8x, 2x pixels drawn 4x, so both show at the same size
        let cellW = Int(TrayIcon.size.width) * zoom, cellH = Int(TrayIcon.size.height) * zoom
        let pad = 24, labelH = 28, bandTitleH = 36, stripH = 48
        let cols = stages.count * 2
        let width = pad + cols * (cellW + pad)
        let bandH = bandTitleH + labelH + cellH + pad + stripH + pad
        let height = pad + bars.count * bandH
        let rep = Bitmap.make(width, height)

        Bitmap.draw(into: rep) { ctx in
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            NSColor.white.setFill()
            NSRect(x: 0, y: 0, width: width, height: height).fill()
            ctx.interpolationQuality = .none

            for (b, bar) in bars.enumerated() {
                let bandTop = height - pad - b * bandH
                let textColor = bar.ink.withAlphaComponent(0.75)
                bar.background.setFill()
                NSRect(x: pad / 2, y: bandTop - bandH + pad / 2, width: width - pad, height: bandH - pad / 2).fill()
                label(bar.name, at: NSPoint(x: pad, y: bandTop - bandTitleH + 6), size: 15, color: textColor, bold: true)

                for (s, (stage, caption)) in stages.enumerated() {
                    for (k, scale) in [1, 2].enumerated() {
                        let col = s * 2 + k
                        let x = pad + col * (cellW + pad)
                        let y = bandTop - bandTitleH - labelH - cellH
                        label("\(caption)  \(scale)x", at: NSPoint(x: x, y: y + cellH + 6), size: 13, color: textColor, bold: false)
                        let icon = raster(stage, scale: scale, ink: bar.ink)
                        ctx.draw(icon.cgImage!, in: CGRect(x: x, y: y, width: cellW, height: cellH))
                    }
                }

                // The 2x rasters pixel for pixel: actual size on a Retina display.
                let stripY = bandTop - bandH + pad
                label("Actual size, 2x", at: NSPoint(x: pad, y: stripY + 14), size: 13, color: textColor, bold: false)
                for (s, (stage, _)) in stages.enumerated() {
                    let icon = raster(stage, scale: 2, ink: bar.ink)
                    let x = pad + (s * 2) * (cellW + pad) + cellW + pad + (cellW - icon.pixelsWide) / 2
                    ctx.draw(icon.cgImage!, in: CGRect(x: x, y: stripY + 2, width: icon.pixelsWide, height: icon.pixelsHigh))
                }
            }
        }
        try Bitmap.writePNG(rep, to: url)
    }

    private static func label(_ text: String, at point: NSPoint, size: CGFloat, color: NSColor, bold: Bool) {
        (text as NSString).draw(at: point, withAttributes: [
            .font: bold ? NSFont.boldSystemFont(ofSize: size) : NSFont.systemFont(ofSize: size),
            .foregroundColor: color,
        ])
    }
}

enum Bitmap {
    static func make(_ w: Int, _ h: Int) -> NSBitmapImageRep {
        NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    }

    static func draw(into rep: NSBitmapImageRep, _ body: (CGContext) -> Void) {
        NSGraphicsContext.saveGraphicsState()
        let ns = NSGraphicsContext(bitmapImageRep: rep)!
        NSGraphicsContext.current = ns
        body(ns.cgContext)
        NSGraphicsContext.restoreGraphicsState()
    }

    /// PNG with no metadata beyond pixel data and color space.
    static func writePNG(_ rep: NSBitmapImageRep, to url: URL) throws {
        try rep.representation(using: .png, properties: [:])!.write(to: url)
    }
}
