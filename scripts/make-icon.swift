// Renders the FileOne app icon: a hand-drawn ink ensō on warm ivory paper with watercolor washes.
// Usage: swift scripts/make-icon.swift <output.png>
// Regenerate Resources/AppIcon.icns with scripts/make-icon.sh.
import AppKit

let canvas: CGFloat = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon_1024.png"

/// Deterministic random numbers so the brush texture is identical on every render.
struct Rand {
    var state: UInt64
    mutating func next() -> CGFloat {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return CGFloat((state >> 33) & 0xFFFFFF) / CGFloat(0xFFFFFF)
    }
    mutating func range(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * next() }
}
var rng = Rand(state: 2026)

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

// MARK: Body — warm ivory paper on Apple's 824 pt grid.
let body = NSRect(x: 100, y: 100, width: 824, height: 824)
let bodyPath = NSBezierPath(roundedRect: body, xRadius: 186, yRadius: 186)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 26, color: color(0x5A4630, 0.14).cgColor)
color(0xF6F1E8).setFill()
bodyPath.fill()
ctx.restoreGState()

ctx.saveGState()
bodyPath.addClip()
NSGradient(colors: [color(0xFDFBF7), color(0xF7F1E7), color(0xEEE5D7)], atLocations: [0, 0.55, 1],
           colorSpace: .sRGB)!.draw(in: body, angle: -90)
// Watercolor washes: soft, irregular pools of pale peach and pale blue behind the circle.
func wash(_ c: NSColor, at center: NSPoint, radius: CGFloat, blobs: Int) {
    for _ in 0..<blobs {
        let o = NSPoint(x: center.x + rng.range(-0.25, 0.25) * radius, y: center.y + rng.range(-0.25, 0.25) * radius)
        let r = radius * rng.range(0.55, 0.95)
        NSGradient(colors: [c, c.withAlphaComponent(0)])!
            .draw(fromCenter: o, radius: 0, toCenter: o, radius: r, options: [])
    }
}
wash(color(0xF6B98F, 0.16), at: NSPoint(x: 600, y: 612), radius: 330, blobs: 6)
wash(color(0xA9C3EE, 0.15), at: NSPoint(x: 420, y: 410), radius: 310, blobs: 6)
// Fine grain.
for _ in 0..<4200 {
    let x = rng.range(body.minX, body.maxX), y = rng.range(body.minY, body.maxY), s = rng.range(0.8, 2.0)
    (rng.next() > 0.5 ? color(0xFFFFFF, rng.range(0.20, 0.40)) : color(0x6B5440, rng.range(0.03, 0.07))).setFill()
    NSBezierPath(ovalIn: NSRect(x: x, y: y, width: s, height: s)).fill()
}

// MARK: Ensō — one brush stroke, blunt entry, full body, dissolving into a dry-brush tail.
let center = NSPoint(x: 512, y: 512)
let baseRadius: CGFloat = 238
let startAngle: CGFloat = 1.08 * .pi         // enters on the left, just below horizontal
let sweep: CGFloat = 1.86 * .pi              // clockwise, leaving an open gap at the lower left
let steps = 1400
let cream = color(0x1F2738)   // brush ink (name kept for the stroke code below)

func point(_ t: CGFloat, radialOffset: CGFloat = 0) -> NSPoint {
    let a = startAngle - sweep * t
    // A hand-held circle: slightly egg-shaped and drifting inward as the brush travels.
    let r = baseRadius + 6 * sin(2 * a + 0.9) + 3 * sin(3 * a + 2.0) - 10 * t + radialOffset
    return NSPoint(x: center.x + r * cos(a), y: center.y + r * sin(a))
}

/// Brush half-width: blunt press, slight swell, then a long taper handed over to the bristles.
func width(_ t: CGFloat) -> CGFloat {
    let entry = 26 + 10 * min(t / 0.05, 1)
    let swell = 1 + 0.10 * sin(.pi * min(t / 0.6, 1))
    let taper = t < 0.58 ? 1 : max(1 - (t - 0.58) / 0.36, 0)
    return entry * swell * (0.25 + 0.75 * taper)
}

// Solid body with slightly rough edges.
for i in 0...steps {
    let t = CGFloat(i) / CGFloat(steps)
    guard t <= 0.84 else { break }
    let w = width(t) * (t > 0.6 ? 0.9 : 1) + rng.range(-1.2, 1.2)
    let p = point(t)
    cream.setFill()
    NSBezierPath(ovalIn: NSRect(x: p.x - w, y: p.y - w, width: w * 2, height: w * 2)).fill()
}

// Bristles: strands spread across the brush that take over as the body thins, then break apart.
let strands = 24
for k in 0..<strands {
    let lane = (CGFloat(k) / CGFloat(strands - 1)) * 2 - 1
    let strandEnd = rng.range(0.92, 1.0) - abs(lane) * 0.06
    var segment: NSBezierPath?
    func flush() { if let seg = segment { cream.setStroke(); seg.stroke() }; segment = nil }
    for i in Int(0.50 * CGFloat(steps))...steps {
        let t = CGFloat(i) / CGFloat(steps)
        if t > strandEnd { break }
        let dryness = max(0, (t - 0.80) / 0.20)
        if rng.next() < 0.004 + 0.06 * dryness { flush(); continue }
        // Strands keep the brush's original spread even as the solid body narrows.
        let spread = max(width(t), 15) * 0.95
        let p = point(t, radialOffset: lane * spread)
        if let seg = segment { seg.line(to: p) } else {
            let seg = NSBezierPath()
            seg.lineCapStyle = .round
            seg.lineJoinStyle = .round
            seg.lineWidth = rng.range(3.0, 5.5) * (1 - 0.4 * dryness)
            seg.move(to: p)
            segment = seg
        }
    }
    flush()
}

// Hair grain: faint lines running with the stroke, as left by individual brush hairs.
for k in 0..<9 {
    let lane = rng.range(-0.75, 0.75)
    let from = rng.range(0.03, 0.25), to = rng.range(0.45, 0.75)
    let grain = NSBezierPath()
    grain.lineWidth = rng.range(1.0, 2.0)
    grain.lineCapStyle = .round
    var i = Int(from * CGFloat(steps))
    grain.move(to: point(from, radialOffset: lane * width(from)))
    while CGFloat(i) / CGFloat(steps) < to {
        let t = CGFloat(i) / CGFloat(steps)
        grain.line(to: point(t, radialOffset: lane * width(t)))
        i += 4
    }
    color(0x6A7590, k % 2 == 0 ? 0.45 : 0.28).setStroke()
    grain.stroke()
}

// MARK: Accent — a small warm seal dot at the heart of the circle.
let dotCenter = NSPoint(x: 512, y: 512)
let dot = NSBezierPath()
for i in 0...120 {
    let a = CGFloat(i) / 120 * 2 * .pi
    let r = 25 + 0.8 * sin(3 * a + 0.4) + 0.6 * sin(2 * a + 1.3)
    let p = NSPoint(x: dotCenter.x + r * cos(a), y: dotCenter.y + r * sin(a))
    if i == 0 { dot.move(to: p) } else { dot.line(to: p) }
}
dot.close()
NSGradient(colors: [color(0xFF8A4C), color(0xEE5A2A)])!.draw(in: dot, angle: -70)

ctx.restoreGState()
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")
