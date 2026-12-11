// Renders the FileOne app icon: an abstract, hand-drawn mark on warm paper.
// Usage: swift scripts/make-icon.swift <output.png>
// Regenerate Resources/AppIcon.icns with scripts/make-icon.sh.
import AppKit

let canvas: CGFloat = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon_1024.png"

/// Deterministic random numbers so the "hand-drawn" wobble is identical on every render.
struct Rand {
    var state: UInt64
    mutating func next() -> CGFloat {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return CGFloat((state >> 33) & 0xFFFFFF) / CGFloat(0xFFFFFF)
    }
    mutating func range(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * next() }
}
var rng = Rand(state: 424)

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

// MARK: Body — warm paper on Apple's 824 pt grid.
let body = NSRect(x: 100, y: 100, width: 824, height: 824)
let bodyPath = NSBezierPath(roundedRect: body, xRadius: 186, yRadius: 186)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 26, color: color(0x3A2A1A, 0.28).cgColor)
color(0xF3EDE2).setFill()
bodyPath.fill()
ctx.restoreGState()

ctx.saveGState()
bodyPath.addClip()
NSGradient(colors: [color(0xFAF6EE), color(0xF1E9DC), color(0xE9DFCF)], atLocations: [0, 0.6, 1],
           colorSpace: .sRGB)!.draw(in: body, angle: -90)
// Paper grain: tiny specks of light and dark.
for _ in 0..<5200 {
    let x = rng.range(body.minX, body.maxX), y = rng.range(body.minY, body.maxY)
    let s = rng.range(0.8, 2.2)
    (rng.next() > 0.5 ? color(0x6B5440, rng.range(0.03, 0.07)) : color(0xFFFFFF, rng.range(0.10, 0.25))).setFill()
    NSBezierPath(ovalIn: NSRect(x: x, y: y, width: s, height: s)).fill()
}

// MARK: Sun — an irregular, slightly lopsided terracotta blob.
func blob(center: NSPoint, radius: CGFloat, wobble: CGFloat, lobes: [CGFloat]) -> NSBezierPath {
    let path = NSBezierPath()
    let steps = 180
    for i in 0...steps {
        let t = CGFloat(i) / CGFloat(steps) * 2 * .pi
        var r = radius
        for (k, phase) in lobes.enumerated() { r += wobble / CGFloat(k + 1) * sin(CGFloat(k + 2) * t + phase) }
        let p = NSPoint(x: center.x + r * cos(t), y: center.y + r * sin(t))
        if i == 0 { path.move(to: p) } else { path.line(to: p) }
    }
    path.close()
    return path
}
let sun = blob(center: NSPoint(x: 612, y: 600), radius: 178, wobble: 14, lobes: [0.4, 2.1, 4.0])
ctx.saveGState()
sun.addClip()
NSGradient(colors: [color(0xF08A4B), color(0xE2582F)], atLocations: [0, 1], colorSpace: .sRGB)!
    .draw(in: NSRect(x: 420, y: 410, width: 390, height: 390), angle: -60)
// Dry-brush texture: lighter streaks inside the sun.
for _ in 0..<36 {
    let y = rng.range(420, 790), x = rng.range(420, 790)
    color(0xFFD9B8, rng.range(0.05, 0.11)).setStroke()
    let streak = NSBezierPath()
    streak.lineWidth = rng.range(2, 6)
    streak.lineCapStyle = .round
    streak.move(to: NSPoint(x: x, y: y))
    streak.line(to: NSPoint(x: x + rng.range(40, 120), y: y + rng.range(-14, 14)))
    streak.stroke()
}
ctx.restoreGState()

// MARK: Ink — one continuous brush stroke looping through the composition.
/// Catmull-Rom interpolation through control points.
func spline(_ pts: [NSPoint], samples: Int) -> [NSPoint] {
    var out: [NSPoint] = []
    for i in 0..<(pts.count - 1) {
        let p0 = pts[max(i - 1, 0)], p1 = pts[i], p2 = pts[i + 1], p3 = pts[min(i + 2, pts.count - 1)]
        for s in 0..<samples {
            let t = CGFloat(s) / CGFloat(samples), t2 = t * t, t3 = t2 * t
            func c(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat) -> CGFloat {
                0.5 * (2 * b + (-a + c) * t + (2 * a - 5 * b + 4 * c - d) * t2 + (-a + 3 * b - 3 * c + d) * t3)
            }
            out.append(NSPoint(x: c(p0.x, p1.x, p2.x, p3.x), y: c(p0.y, p1.y, p2.y, p3.y)))
        }
    }
    out.append(pts.last!)
    return out
}

let control: [NSPoint] = [
    NSPoint(x: 236, y: 300), NSPoint(x: 330, y: 248), NSPoint(x: 470, y: 268), NSPoint(x: 560, y: 360),
    NSPoint(x: 548, y: 478), NSPoint(x: 440, y: 520), NSPoint(x: 350, y: 452), NSPoint(x: 386, y: 352),
    NSPoint(x: 520, y: 318), NSPoint(x: 680, y: 350), NSPoint(x: 780, y: 300),
]
let path = spline(control, samples: 60)
ctx.saveGState()
let ink = color(0x231B15)
for (i, p) in path.enumerated() {
    let t = CGFloat(i) / CGFloat(path.count - 1)
    // Pressure: starts light, swells through the loop, tapers out at the end.
    let pressure = pow(sin(.pi * min(t * 1.08, 1)), 0.7)
    let r = 6 + 17 * pressure + rng.range(-0.8, 0.8)
    ink.setFill()
    let jitter = NSPoint(x: p.x + rng.range(-0.8, 0.8), y: p.y + rng.range(-0.8, 0.8))
    NSBezierPath(ovalIn: NSRect(x: jitter.x - r, y: jitter.y - r * 0.86, width: r * 2, height: r * 1.72)).fill()
}
ctx.restoreGState()
// Dry-brush tail: a few hairlines splitting off where the stroke lifts.
for k in 0..<4 {
    let tail = path.suffix(70)
    let hair = NSBezierPath()
    hair.lineWidth = rng.range(1.2, 2.4)
    hair.lineCapStyle = .round
    let offset = CGFloat(k - 2) * 4.5
    for (j, p) in tail.enumerated() {
        let q = NSPoint(x: p.x, y: p.y + offset * CGFloat(j) / 70)
        if j == 0 { hair.move(to: q) } else { hair.line(to: q) }
    }
    ink.withAlphaComponent(rng.range(0.35, 0.6)).setStroke()
    hair.stroke()
}

// MARK: Accent — a small hand-placed blue dot.
let dot = blob(center: NSPoint(x: 300, y: 690), radius: 34, wobble: 4, lobes: [1.0, 3.0])
color(0x2E5BD6).setFill()
dot.fill()

ctx.restoreGState()
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")
