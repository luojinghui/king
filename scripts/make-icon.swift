// Renders the King app icon: a chubby, rounded little crown with a tiny face on a warm sunny tile —
// abstract, simple and cute.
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

// MARK: Tile — warm squircle on Apple's 824 pt grid, lit from the top.
let body = NSRect(x: 100, y: 100, width: 824, height: 824)
let bodyPath = NSBezierPath(roundedRect: body, xRadius: 186, yRadius: 186)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 26, color: color(0x7A3A10, 0.28).cgColor)
color(0xFFB347).setFill()
bodyPath.fill()
ctx.restoreGState()

ctx.saveGState()
bodyPath.addClip()
NSGradient(colors: [color(0xFFE08A), color(0xFFB04F), color(0xFF8A5C)], atLocations: [0, 0.55, 1],
           colorSpace: .sRGB)!.draw(in: body, angle: -90)
NSGradient(colors: [color(0xFFFFFF, 0.35), color(0xFFFFFF, 0)])!
    .draw(fromCenter: NSPoint(x: 512, y: 560), radius: 0, toCenter: NSPoint(x: 512, y: 560), radius: 420, options: [])

// MARK: Crown — a chunky polygon softened by a fat round-joined stroke.
let pts: [NSPoint] = [
    NSPoint(x: 320, y: 300), NSPoint(x: 704, y: 300),   // base
    NSPoint(x: 736, y: 610),                             // right peak
    NSPoint(x: 618, y: 515),                             // right valley
    NSPoint(x: 512, y: 660),                             // middle peak
    NSPoint(x: 406, y: 515),                             // left valley
    NSPoint(x: 288, y: 610),                             // left peak
]
let crown = NSBezierPath()
crown.move(to: pts[0])
for p in pts.dropFirst() { crown.line(to: p) }
crown.close()
crown.lineJoinStyle = .round
crown.lineWidth = 90

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 34, color: color(0x9A4A12, 0.35).cgColor)
color(0xFFF9EE).setFill(); color(0xFFF9EE).setStroke()
crown.fill(); crown.stroke()
ctx.restoreGState()

// Soft shading toward the bottom of the crown, confined to the crown's silhouette.
ctx.beginTransparencyLayer(auxiliaryInfo: nil)
crown.fill(); crown.stroke()
ctx.setBlendMode(.sourceAtop)
NSGradient(colors: [color(0xFFFFFF), color(0xFFE6CC)])!
    .draw(in: NSRect(x: 200, y: 240, width: 624, height: 480), angle: -90)
ctx.endTransparencyLayer()

// Round jewels on the peaks.
func ball(_ c: NSPoint, _ r: CGFloat, _ top: UInt32, _ bottom: UInt32) {
    let o = NSBezierPath(ovalIn: NSRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -8), blur: 14, color: color(0x9A4A12, 0.30).cgColor)
    color(top).setFill(); o.fill()
    ctx.restoreGState()
    NSGradient(colors: [color(top), color(bottom)])!.draw(in: o, angle: -90)
    // Little highlight.
    color(0xFFFFFF, 0.65).setFill()
    NSBezierPath(ovalIn: NSRect(x: c.x - r * 0.48, y: c.y + r * 0.18, width: r * 0.42, height: r * 0.30)).fill()
}
ball(NSPoint(x: 278, y: 640), 50, 0x7BE3C4, 0x3CC4A0)   // mint
ball(NSPoint(x: 512, y: 702), 58, 0xFF8FA8, 0xFF5C7F)   // pink
ball(NSPoint(x: 746, y: 640), 50, 0x8CC8FF, 0x5A9CF5)   // sky

// MARK: Face — two beady eyes, rosy cheeks and a tiny smile.
color(0x4A2A1C).setFill()
for x in [446.0, 578.0] {
    NSBezierPath(ovalIn: NSRect(x: x - 22, y: 388, width: 44, height: 56)).fill()
    color(0xFFFFFF, 0.9).setFill()
    NSBezierPath(ovalIn: NSRect(x: x - 8, y: 420, width: 14, height: 14)).fill()
    color(0x4A2A1C).setFill()
}
color(0xFF8C8C, 0.55).setFill()
for x in [382.0, 642.0] {
    NSBezierPath(ovalIn: NSRect(x: x - 40, y: 350, width: 80, height: 44)).fill()
}
let smile = NSBezierPath()
smile.move(to: NSPoint(x: 488, y: 376))
smile.curve(to: NSPoint(x: 536, y: 376), controlPoint1: NSPoint(x: 496, y: 350), controlPoint2: NSPoint(x: 528, y: 350))
smile.lineWidth = 14; smile.lineCapStyle = .round
color(0x4A2A1C).setStroke(); smile.stroke()

ctx.restoreGState()
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")
