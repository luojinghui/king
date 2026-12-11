// Renders the FileOne app icon: a flat, playful fan of three rounded file cards on a violet tile —
// many kinds of files, opened in one place.
// Usage: swift scripts/make-icon.swift <output.png>
// Regenerate Resources/AppIcon.icns with scripts/make-icon.sh.
import AppKit

let canvas: CGFloat = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon_1024.png"

func color(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(canvas), pixelsHigh: Int(canvas), bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext

// MARK: Tile — violet squircle on Apple's 824 pt grid, lit from the top.
let body = NSRect(x: 100, y: 100, width: 824, height: 824)
let bodyPath = NSBezierPath(roundedRect: body, xRadius: 186, yRadius: 186)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 26, color: color(0x2A1A6B, 0.30).cgColor)
color(0x6A5CFF).setFill()
bodyPath.fill()
ctx.restoreGState()

ctx.saveGState()
bodyPath.addClip()
NSGradient(colors: [color(0x8C7CFF), color(0x6253F5), color(0x4B3BD6)], atLocations: [0, 0.55, 1],
           colorSpace: .sRGB)!.draw(in: body, angle: -90)
// A big soft glow behind the cards.
NSGradient(colors: [color(0xFFFFFF, 0.22), color(0xFFFFFF, 0)])!
    .draw(fromCenter: NSPoint(x: 512, y: 560), radius: 0, toCenter: NSPoint(x: 512, y: 560), radius: 420, options: [])

// MARK: Cards — a rounded page with a soft dog-ear, rotated around a pivot below the tile's center.
let cardW: CGFloat = 400, cardH: CGFloat = 500, radius: CGFloat = 64, ear: CGFloat = 120
let pivot = NSPoint(x: 512, y: 230)

/// Page outline in local coordinates (origin at the card's bottom-center).
func pageOutline() -> NSBezierPath {
    let l = -cardW / 2, r = cardW / 2, t = cardH
    let p = NSBezierPath()
    p.move(to: NSPoint(x: l + radius, y: 0))
    p.line(to: NSPoint(x: r - radius, y: 0))
    p.curve(to: NSPoint(x: r, y: radius), controlPoint1: NSPoint(x: r - radius * 0.45, y: 0),
            controlPoint2: NSPoint(x: r, y: radius * 0.45))
    p.line(to: NSPoint(x: r, y: t - ear))
    p.line(to: NSPoint(x: r - ear, y: t))
    p.line(to: NSPoint(x: l + radius, y: t))
    p.curve(to: NSPoint(x: l, y: t - radius), controlPoint1: NSPoint(x: l + radius * 0.45, y: t),
            controlPoint2: NSPoint(x: l, y: t - radius * 0.45))
    p.line(to: NSPoint(x: l, y: radius))
    p.curve(to: NSPoint(x: l + radius, y: 0), controlPoint1: NSPoint(x: l, y: radius * 0.45),
            controlPoint2: NSPoint(x: l + radius * 0.45, y: 0))
    p.close()
    p.lineJoinStyle = .round
    return p
}

/// The folded corner flap, in local coordinates.
func earOutline() -> NSBezierPath {
    let r = cardW / 2, t = cardH, k: CGFloat = 26
    let p = NSBezierPath()
    p.move(to: NSPoint(x: r - ear, y: t))
    p.line(to: NSPoint(x: r - ear, y: t - ear + k))
    p.curve(to: NSPoint(x: r - ear + k, y: t - ear), controlPoint1: NSPoint(x: r - ear, y: t - ear + k * 0.4),
            controlPoint2: NSPoint(x: r - ear + k * 0.4, y: t - ear))
    p.line(to: NSPoint(x: r, y: t - ear))
    p.close()
    return p
}

func placed(_ path: NSBezierPath, angle: CGFloat, lift: CGFloat) -> NSBezierPath {
    let p = path.copy() as! NSBezierPath
    var t = AffineTransform(translationByX: pivot.x, byY: pivot.y)
    t.rotate(byDegrees: angle)
    t.translate(x: 0, y: lift)
    p.transform(using: t)
    return p
}

struct Card { let angle: CGFloat; let lift: CGFloat; let face: [UInt32]; let ear: UInt32 }
let cards = [
    Card(angle: 20, lift: 40, face: [0x5EE0C0, 0x2FC3A0], ear: 0x1E9C80),     // mint, back left
    Card(angle: -20, lift: 40, face: [0xFFD166, 0xFFB443], ear: 0xE8921C),    // sunny yellow, back right
    Card(angle: 0, lift: 70, face: [0xFFFFFF, 0xF1EEFF], ear: 0xFF7A45),      // white, front
]

for (i, c) in cards.enumerated() {
    let page = placed(pageOutline(), angle: c.angle, lift: c.lift)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 36, color: color(0x24157A, 0.40).cgColor)
    color(c.face[0]).setFill()
    page.fill()
    ctx.restoreGState()
    NSGradient(colors: [color(c.face[0]), color(c.face[1])])!.draw(in: page, angle: -90)

    let flap = placed(earOutline(), angle: c.angle, lift: c.lift)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: -6, height: -8), blur: 14, color: color(0x24157A, 0.25).cgColor)
    color(c.ear).setFill()
    flap.fill()
    ctx.restoreGState()

    // Front card content: a chunky smile-like arc and two text lines — friendly, not a face.
    if i == cards.count - 1 {
        func line(_ y: CGFloat, _ x0: CGFloat, _ x1: CGFloat, _ c: UInt32) {
            let p = NSBezierPath()
            p.move(to: NSPoint(x: x0, y: y)); p.line(to: NSPoint(x: x1, y: y))
            p.lineWidth = 34; p.lineCapStyle = .round
            p.transform(using: AffineTransform(translationByX: pivot.x, byY: pivot.y + c0lift))
            color(c).setStroke(); p.stroke()
        }
        let c0lift = c.lift
        line(300, -110, 110, 0xD9D3FF)
        line(220, -110, 40, 0xD9D3FF)
        // A big orange dot — the "one".
        let dot = NSBezierPath(ovalIn: NSRect(x: pivot.x - 110 - 4, y: pivot.y + c.lift + 360, width: 76, height: 76))
        NSGradient(colors: [color(0xFF9A5C), color(0xF2602E)])!.draw(in: dot, angle: -70)
    }
}

ctx.restoreGState()
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")
