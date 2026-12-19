import AppKit

// Shared by the settings previews, the running app and scripts/make-icon.sh.
enum KingIcon: String, CaseIterable {
    // Preserve the raw values stored in the appIcon preference.
    case ink
    case prince = "type"
    case wisp = "summit"
    case cat = "pages"
    case planet = "moon"

    private var palette: (name: String, tile: Int, mark: Int) {
        switch self {
        case .ink:    ("曜黑", 0x0B0B0B, 0xFFFFFF)
        case .prince: ("小王子", 0xF4F3F0, 0x0A0A09)
        case .wisp:   ("游灵", 0x1F1F20, 0xFAFAF9)
        case .cat:    ("机甲猫", 0xE1E2E4, 0x101011)
        case .planet: ("小行星", 0x09090A, 0xFFFFFF)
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

        tile.addClip()
        drawMark(in: ctx)

        NSGraphicsContext.restoreGraphicsState()
        return rep
    }

    private func drawMark(in ctx: CGContext) {
        func capsule(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat) {
            let rect = CGRect(x: x - width / 2, y: y - height / 2, width: width, height: height)
            let radius = min(width, height) / 2
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil))
        }

        if self != .ink { ctx.translateBy(x: 512, y: 512) }
        ctx.setFillColor(color(palette.mark).cgColor)
        ctx.setStrokeColor(color(palette.tile).cgColor)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        switch self {
        case .ink:
            drawCrown()
        case .prince:
            ctx.rotate(by: 0.14)
            capsule(x: 0, y: -61, width: 546, height: 362)
            capsule(x: -95, y: -61, width: 74, height: 141)
            ctx.move(to: CGPoint(x: -137, y: 168))
            ctx.addLine(to: CGPoint(x: -160, y: 242))
            ctx.addCurve(to: CGPoint(x: -136, y: 261), control1: CGPoint(x: -166, y: 260), control2: CGPoint(x: -153, y: 270))
            ctx.addLine(to: CGPoint(x: -79, y: 231))
            ctx.addCurve(to: CGPoint(x: -54, y: 238), control1: CGPoint(x: -69, y: 226), control2: CGPoint(x: -61, y: 230))
            ctx.addLine(to: CGPoint(x: -16, y: 285))
            ctx.addCurve(to: CGPoint(x: 16, y: 285), control1: CGPoint(x: -8, y: 295), control2: CGPoint(x: 8, y: 295))
            ctx.addLine(to: CGPoint(x: 54, y: 238))
            ctx.addCurve(to: CGPoint(x: 79, y: 231), control1: CGPoint(x: 61, y: 230), control2: CGPoint(x: 69, y: 226))
            ctx.addLine(to: CGPoint(x: 136, y: 261))
            ctx.addCurve(to: CGPoint(x: 160, y: 242), control1: CGPoint(x: 153, y: 270), control2: CGPoint(x: 166, y: 260))
            ctx.addLine(to: CGPoint(x: 137, y: 168))
            ctx.closePath()
            ctx.fillPath(using: .evenOdd)

            ctx.setLineWidth(41)
            ctx.move(to: CGPoint(x: 135, y: -26))
            ctx.addLine(to: CGPoint(x: 57, y: -65))
            ctx.addLine(to: CGPoint(x: 135, y: -97))
            ctx.strokePath()

        case .wisp:
            ctx.rotate(by: 0.15)
            ctx.move(to: CGPoint(x: -315, y: -132))
            ctx.addCurve(to: CGPoint(x: -233, y: 9), control1: CGPoint(x: -275, y: -105), control2: CGPoint(x: -251, y: -69))
            ctx.addCurve(to: CGPoint(x: 41, y: 224), control1: CGPoint(x: -202, y: 152), control2: CGPoint(x: -104, y: 224))
            ctx.addCurve(to: CGPoint(x: 290, y: -10), control1: CGPoint(x: 186, y: 224), control2: CGPoint(x: 290, y: 126))
            ctx.addCurve(to: CGPoint(x: 52, y: -213), control1: CGPoint(x: 290, y: -144), control2: CGPoint(x: 189, y: -213))
            ctx.addLine(to: CGPoint(x: -218, y: -213))
            ctx.addCurve(to: CGPoint(x: -117, y: -114), control1: CGPoint(x: -164, y: -191), control2: CGPoint(x: -117, y: -152))
            ctx.addCurve(to: CGPoint(x: -315, y: -132), control1: CGPoint(x: -159, y: -154), control2: CGPoint(x: -266, y: -169))
            ctx.closePath()
            ctx.fillPath()

            ctx.setLineWidth(43)
            for x: CGFloat in [0, 163] {
                ctx.move(to: CGPoint(x: x - 44, y: 6))
                ctx.addCurve(to: CGPoint(x: x + 44, y: 6), control1: CGPoint(x: x - 34, y: 66), control2: CGPoint(x: x + 34, y: 66))
            }
            ctx.strokePath()

        case .cat:
            ctx.move(to: CGPoint(x: -221, y: 117))
            ctx.addLine(to: CGPoint(x: -221, y: 227))
            ctx.addCurve(to: CGPoint(x: -178, y: 247), control1: CGPoint(x: -221, y: 253), control2: CGPoint(x: -199, y: 262))
            ctx.addLine(to: CGPoint(x: -63, y: 171))
            ctx.addLine(to: CGPoint(x: 63, y: 171))
            ctx.addLine(to: CGPoint(x: 178, y: 247))
            ctx.addCurve(to: CGPoint(x: 221, y: 227), control1: CGPoint(x: 199, y: 262), control2: CGPoint(x: 221, y: 253))
            ctx.addLine(to: CGPoint(x: 221, y: 117))
            ctx.addCurve(to: CGPoint(x: 79, y: -221), control1: CGPoint(x: 336, y: 12), control2: CGPoint(x: 297, y: -221))
            ctx.addLine(to: CGPoint(x: -79, y: -221))
            ctx.addCurve(to: CGPoint(x: -221, y: 117), control1: CGPoint(x: -297, y: -221), control2: CGPoint(x: -336, y: 12))
            ctx.closePath()
            capsule(x: 0, y: -34, width: 433, height: 225)
            ctx.fillPath(using: .evenOdd)

            ctx.setStrokeColor(color(palette.mark).cgColor)
            ctx.setLineWidth(58)
            for side: CGFloat in [-1, 1] {
                ctx.move(to: CGPoint(x: side * 133, y: -9))
                ctx.addLine(to: CGPoint(x: side * 72, y: -55))
            }
            ctx.strokePath()

        case .planet:
            ctx.rotate(by: -0.35)
            ctx.move(to: CGPoint(x: -227, y: 3))
            ctx.addCurve(to: CGPoint(x: 0, y: 241), control1: CGPoint(x: -226, y: 128), control2: CGPoint(x: -132, y: 241))
            ctx.addCurve(to: CGPoint(x: 227, y: 3), control1: CGPoint(x: 132, y: 241), control2: CGPoint(x: 226, y: 128))
            ctx.addCurve(to: CGPoint(x: -227, y: 3), control1: CGPoint(x: 142, y: -44), control2: CGPoint(x: -142, y: -44))
            ctx.closePath()
            ctx.move(to: CGPoint(x: -176, y: -150))
            ctx.addCurve(to: CGPoint(x: 176, y: -150), control1: CGPoint(x: -60, y: -175), control2: CGPoint(x: 60, y: -175))
            ctx.addCurve(to: CGPoint(x: -176, y: -150), control1: CGPoint(x: 89, y: -267), control2: CGPoint(x: -89, y: -267))
            ctx.closePath()
            ctx.move(to: CGPoint(x: -252, y: 102))
            ctx.addCurve(to: CGPoint(x: 252, y: 102), control1: CGPoint(x: -452, y: -139), control2: CGPoint(x: 452, y: -139))
            ctx.addCurve(to: CGPoint(x: -252, y: 102), control1: CGPoint(x: 562, y: -199), control2: CGPoint(x: -562, y: -199))
            ctx.closePath()
            ctx.fillPath()

            // Keep the gaze more upright than the ring.
            ctx.translateBy(x: 0, y: 74)
            ctx.rotate(by: 0.19)
            ctx.setLineWidth(62)
            for x: CGFloat in [-76, 76] {
                ctx.move(to: CGPoint(x: x, y: -28))
                ctx.addLine(to: CGPoint(x: x, y: 28))
            }
            ctx.strokePath()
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
