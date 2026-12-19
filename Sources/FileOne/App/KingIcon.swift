import AppKit

// Shared by the settings previews, the running app and scripts/make-icon.sh.
enum KingIcon: String, CaseIterable {
    case ink, type, summit, pages, moon

    private var palette: (name: String, tile: Int, base: Int) {
        switch self {
        case .ink:    ("曜黑", 0x0B0B0B, 0x0B0B0B)
        case .type:   ("墨锋", 0xFFFFFF, 0xF1F1F3)
        case .summit: ("折峰", 0x4A7BFF, 0x162ADF)
        case .pages:  ("旋叶", 0xC4FFE6, 0x73E1C1)
        case .moon:   ("星轨", 0x3D2C69, 0x100E1C)
        }
    }

    var title: String { palette.name }

    private func color(_ rgb: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }

    @MainActor private static let previews = Dictionary(uniqueKeysWithValues: allCases.map {
        ($0, $0.image(size: 128))
    })

    @MainActor var preview: NSImage { Self.previews[self]! }

    @MainActor func image(size: Int = 1024) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size))
        image.addRepresentation(bitmap(size: size))
        return image
    }

    @MainActor func bitmap(size: Int) -> NSBitmapImageRep {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let ctx = NSGraphicsContext.current!.cgContext
        let scale = CGFloat(size) / 1024
        ctx.scaleBy(x: scale, y: scale)

        // Keep the macOS 824 pt footprint and a neutral shadow for dark desktops.
        let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824),
                                xRadius: 186, yRadius: 186)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -9 * scale), blur: 22 * scale, color: NSColor.black.withAlphaComponent(0.24).cgColor)
        color(palette.tile).setFill()
        tile.fill()
        ctx.restoreGState()

        if self != .ink {
            NSGradient(starting: color(palette.tile), ending: color(palette.base))?
                .draw(in: tile, angle: -90)
        }
        tile.addClip()
        drawMark(in: ctx)

        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    private func drawMark(in ctx: CGContext) {
        // The alternate marks rotate about the tile centre.
        if self != .ink { ctx.translateBy(x: 512, y: 512) }

        func polygon(_ points: [(CGFloat, CGFloat)]) {
            ctx.addLines(between: points.map { CGPoint(x: $0.0, y: $0.1) })
            ctx.closePath()
            ctx.fillPath()
        }

        switch self {
        case .ink: drawCrown()
        case .type:
            // A double-ended nib between two tapered arcs.
            ctx.setFillColor(color(0x111114).cgColor)
            polygon([(-270, -270), (-62, 38), (270, 270), (62, -38)])
            for _ in 0..<2 {
                ctx.move(to: CGPoint(x: -226, y: -114))
                ctx.addCurve(to: CGPoint(x: 141, y: 214), control1: CGPoint(x: -350, y: 132), control2: CGPoint(x: -62, y: 350))
                ctx.addCurve(to: CGPoint(x: -154, y: -24), control1: CGPoint(x: -59, y: 252), control2: CGPoint(x: -192, y: 80))
                ctx.closePath()
                ctx.fillPath()
                ctx.rotate(by: .pi)
            }
        case .summit:
            // The diagonal gap separates the lower leg of the K.
            ctx.setFillColor(NSColor.white.cgColor)
            polygon([(-251, -224), (-158, 233), (-13, 233), (-59, 6), (303, 233), (-86, -224)])
            polygon([(-26, -224), (129, -41), (268, -224)])
        case .pages:
            ctx.setFillColor(color(0x072E2A).cgColor)
            ctx.rotate(by: 0.16)
            for _ in 0..<5 {
                ctx.move(to: CGPoint(x: -14, y: 47))
                ctx.addCurve(to: CGPoint(x: 225, y: 215), control1: CGPoint(x: -55, y: 231), control2: CGPoint(x: 27, y: 298))
                ctx.addCurve(to: CGPoint(x: -14, y: 47), control1: CGPoint(x: 132, y: 193), control2: CGPoint(x: 156, y: 120))
                ctx.fillPath()
                ctx.rotate(by: 2 * .pi / 5)
            }
        case .moon:
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.rotate(by: 0.28)
            ctx.move(to: CGPoint(x: 0, y: 294))
            ctx.addCurve(to: CGPoint(x: 197, y: 0), control1: CGPoint(x: 33, y: 90), control2: CGPoint(x: 61, y: 58))
            ctx.addCurve(to: CGPoint(x: 0, y: -294), control1: CGPoint(x: 61, y: -58), control2: CGPoint(x: 33, y: -90))
            ctx.addCurve(to: CGPoint(x: -197, y: 0), control1: CGPoint(x: -33, y: -90), control2: CGPoint(x: -61, y: -58))
            ctx.addCurve(to: CGPoint(x: 0, y: 294), control1: CGPoint(x: -61, y: 58), control2: CGPoint(x: -33, y: 90))
            ctx.fillPath()
            for _ in 0..<2 {
                ctx.move(to: CGPoint(x: -99, y: 130))
                ctx.addCurve(to: CGPoint(x: -87, y: -104), control1: CGPoint(x: -320, y: 53), control2: CGPoint(x: -275, y: -100))
                ctx.addCurve(to: CGPoint(x: -99, y: 130), control1: CGPoint(x: -381, y: -179), control2: CGPoint(x: -377, y: 90))
                ctx.fillPath()
                ctx.rotate(by: .pi)
            }
        }
    }

    private func drawCrown() {
        // Mirror the contour about the centre so the two rounded shoulders stay identical.
        let crown = NSBezierPath()
        crown.move(to: NSPoint(x: 512, y: 742))
        crown.curve(to: NSPoint(x: 542, y: 725), controlPoint1: NSPoint(x: 525, y: 742), controlPoint2: NSPoint(x: 534, y: 737))
        crown.line(to: NSPoint(x: 627, y: 606))
        crown.curve(to: NSPoint(x: 665, y: 601), controlPoint1: NSPoint(x: 637, y: 592), controlPoint2: NSPoint(x: 651, y: 590))
        crown.line(to: NSPoint(x: 754, y: 670))
        crown.curve(to: NSPoint(x: 797, y: 644), controlPoint1: NSPoint(x: 776, y: 687), controlPoint2: NSPoint(x: 801, y: 673))
        crown.line(to: NSPoint(x: 762, y: 390))
        crown.curve(to: NSPoint(x: 661, y: 302), controlPoint1: NSPoint(x: 754, y: 332), controlPoint2: NSPoint(x: 720, y: 302))
        crown.line(to: NSPoint(x: 363, y: 302))
        crown.curve(to: NSPoint(x: 262, y: 390), controlPoint1: NSPoint(x: 304, y: 302), controlPoint2: NSPoint(x: 270, y: 332))
        crown.line(to: NSPoint(x: 227, y: 644))
        crown.curve(to: NSPoint(x: 270, y: 670), controlPoint1: NSPoint(x: 223, y: 673), controlPoint2: NSPoint(x: 248, y: 687))
        crown.line(to: NSPoint(x: 359, y: 601))
        crown.curve(to: NSPoint(x: 397, y: 606), controlPoint1: NSPoint(x: 373, y: 590), controlPoint2: NSPoint(x: 387, y: 592))
        crown.line(to: NSPoint(x: 482, y: 725))
        crown.curve(to: NSPoint(x: 512, y: 742), controlPoint1: NSPoint(x: 490, y: 737), controlPoint2: NSPoint(x: 499, y: 742))
        crown.close()

        crown.windingRule = .evenOdd
        for x: CGFloat in [416, 608] {
            crown.appendRoundedRect(NSRect(x: x - 32, y: 399, width: 64, height: 116), xRadius: 32, yRadius: 32)
        }
        color(0xFFFFFF).setFill()
        crown.fill()
    }
}
