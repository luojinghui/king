// Renders the FileOne app icon: a minimal cartoon "file buddy" — a white page with a folded corner
// and two tilted capsule eyes, peeking out of a dark ink tile.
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

// MARK: Tile — dark ink squircle on Apple's 824 pt grid.
let body = NSRect(x: 100, y: 100, width: 824, height: 824)
let bodyPath = NSBezierPath(roundedRect: body, xRadius: 186, yRadius: 186)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 26, color: color(0x000000, 0.25).cgColor)
color(0x1B2130).setFill()
bodyPath.fill()
ctx.restoreGState()

ctx.saveGState()
bodyPath.addClip()
NSGradient(colors: [color(0x2A3247), color(0x141925)])!.draw(in: body, angle: -90)

// MARK: Page — a big soft white sheet filling the tile, rounded top-left, dog-eared top-right.
let top: CGFloat = 800           // top edge of the page
let left: CGFloat = 196          // left edge of the page
let foldX: CGFloat = 650         // where the top edge meets the fold
let foldY: CGFloat = 520         // where the right edge meets the fold
let right: CGFloat = 1000        // bleeds past the tile's right edge
let corner: CGFloat = 170
let foldDepth = right - foldX    // fold is 45°, so the flap is a right isosceles triangle
let foldEndY = top - foldDepth

let page = NSBezierPath()
page.move(to: NSPoint(x: left, y: 0))
page.line(to: NSPoint(x: left, y: top - corner))
page.curve(to: NSPoint(x: left + corner, y: top),
           controlPoint1: NSPoint(x: left, y: top - corner * 0.45),
           controlPoint2: NSPoint(x: left + corner * 0.45, y: top))
page.line(to: NSPoint(x: foldX - 18, y: top))
page.curve(to: NSPoint(x: foldX + 12, y: top - 12),
           controlPoint1: NSPoint(x: foldX - 4, y: top), controlPoint2: NSPoint(x: foldX + 4, y: top - 4))
page.line(to: NSPoint(x: right, y: foldEndY))
page.line(to: NSPoint(x: right, y: 0))
page.close()
_ = foldY

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: -6, height: -14), blur: 40, color: color(0x000000, 0.35).cgColor)
color(0xFFFFFF).setFill()
page.fill()
ctx.restoreGState()
ctx.saveGState()
page.addClip()
NSGradient(colors: [color(0xFFFFFF), color(0xF4F5F8), color(0xE4E7EE)], atLocations: [0, 0.6, 1],
           colorSpace: .sRGB)!.draw(in: NSRect(x: left, y: 0, width: right - left, height: top), angle: -60)

// Soft shadow the flap casts on the page.
let flap = NSBezierPath()
flap.move(to: NSPoint(x: foldX, y: top))
flap.line(to: NSPoint(x: right, y: foldEndY))
flap.line(to: NSPoint(x: foldX + 34, y: foldEndY + 34))
flap.close()
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: -8, height: -12), blur: 30, color: color(0x1B2130, 0.30).cgColor)
color(0xFFFFFF).setFill()
flap.fill()
ctx.restoreGState()
ctx.restoreGState()

// The folded flap itself: a warm orange accent, rounded at its inner corner.
let flapShape = NSBezierPath()
let inner = NSPoint(x: foldX + 34, y: foldEndY + 34)
flapShape.move(to: NSPoint(x: foldX + 6, y: top - 4))
flapShape.line(to: NSPoint(x: inner.x, y: inner.y + 60))
flapShape.curve(to: NSPoint(x: inner.x + 60, y: inner.y),
                controlPoint1: NSPoint(x: inner.x, y: inner.y + 18), controlPoint2: NSPoint(x: inner.x + 18, y: inner.y))
flapShape.line(to: NSPoint(x: right + 4, y: foldEndY - 4))
flapShape.close()
NSGradient(colors: [color(0xFFA066), color(0xF0602C)])!.draw(in: flapShape, angle: -45)

// MARK: Face — two tilted capsule eyes, glancing up and to the right.
func capsule(center: NSPoint, width: CGFloat, height: CGFloat, angle: CGFloat) -> NSBezierPath {
    let p = NSBezierPath(roundedRect: NSRect(x: -width / 2, y: -height / 2, width: width, height: height),
                         xRadius: width / 2, yRadius: width / 2)
    var t = AffineTransform(translationByX: center.x, byY: center.y)
    t.rotate(byDegrees: angle)
    p.transform(using: t)
    return p
}
let eyeColor = color(0x1B2130)
for c in [NSPoint(x: 420, y: 470), NSPoint(x: 604, y: 494)] {
    let eye = capsule(center: c, width: 82, height: 176, angle: -28)
    eyeColor.setFill()
    eye.fill()
    // Tiny catch-light so the eyes feel alive.
    color(0xFFFFFF, 0.9).setFill()
    capsule(center: NSPoint(x: c.x + 18, y: c.y + 48), width: 20, height: 36, angle: -28).fill()
}

ctx.restoreGState()
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")
