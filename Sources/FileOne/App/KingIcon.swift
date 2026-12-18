import AppKit

// Shared by the settings previews, the running app and scripts/make-icon.sh.
enum KingIcon: String, CaseIterable {
    case ink, type, summit, pages, moon

    private var palette: (name: String, tile: Int, base: Int) {
        switch self {
        case .ink:    ("曜黑", 0x0B0B0B, 0x0B0B0B)
        case .type:   ("活字", 0xFFFAEE, 0xEADBC1)
        case .summit: ("雪峰", 0x295DBA, 0x93DFFF)
        case .pages:  ("松间", 0x279481, 0x094338)
        case .moon:   ("星夜", 0x171730, 0x625199)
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
        switch self {
        case .ink: drawCrown()
        case .type:
            // Slab-serif K with a vermilion upper arm.
            polygon(0x252326, [(244, 758), (494, 758), (494, 702), (435, 702),
                               (435, 322), (494, 322), (494, 266), (244, 266),
                               (244, 322), (303, 322), (303, 702), (244, 702)])
            polygon(0x252326, [(435, 501), (568, 501), (748, 322), (792, 322),
                               (792, 266), (607, 266), (435, 468)])
            polygon(0xE5532E, [(455, 538), (627, 758), (794, 758), (574, 538)])
        case .summit:
            disc(0xFFF4CB, x: 708, y: 696, radius: 88)
            polygon(0xB6E1FB, [(90, 378), (310, 618), (590, 312), (90, 90)])
            polygon(0xF8FDFF, [(90, 180), (484, 737), (934, 178), (934, 90), (90, 90)])
            polygon(0x609DE4, [(484, 737), (934, 178), (934, 90), (410, 90), (570, 414), (461, 479)])
            polygon(0x173E89, [(90, 90), (90, 224), (425, 362), (934, 216), (934, 90)])
            polygon(0x102C68, [(90, 90), (934, 423), (934, 90)])
        case .pages:
            // Two folded leaves meet at the book spine.
            polygon(0x70CEB2, [(220, 650), (512, 547), (804, 650), (804, 330),
                               (512, 248), (220, 330)])
            polygon(0xFFFCDF, [(282, 750), (512, 613), (512, 248), (282, 388)])
            polygon(0xC2F5D8, [(742, 750), (512, 613), (512, 248), (742, 388)])
        case .moon:
            let crescent = NSBezierPath()
            crescent.appendArc(withCenter: NSPoint(x: 500, y: 506), radius: 260,
                               startAngle: 90, endAngle: 360)
            crescent.curve(to: NSPoint(x: 500, y: 766), controlPoint1: NSPoint(x: 561, y: 426),
                           controlPoint2: NSPoint(x: 420, y: 567))
            color(0xFFF1CC).setFill()
            crescent.fill()
            polygon(0xF8E4FF, [(673, 798), (704, 701), (800, 670), (704, 639),
                               (673, 542), (642, 639), (546, 670), (642, 701)])
        }

        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    private func polygon(_ rgb: Int, _ points: [(CGFloat, CGFloat)]) {
        let path = NSBezierPath()
        path.move(to: NSPoint(x: points[0].0, y: points[0].1))
        for (x, y) in points.dropFirst() { path.line(to: NSPoint(x: x, y: y)) }
        path.close()
        color(rgb).setFill()
        path.fill()
    }

    private func disc(_ rgb: Int, x: CGFloat, y: CGFloat, radius: CGFloat) {
        color(rgb).setFill()
        NSBezierPath(ovalIn: NSRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius)).fill()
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
