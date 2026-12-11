// Renders the FileOne app icon. Usage: swift scripts/make-icon.swift <output.png>
// Regenerate Resources/AppIcon.icns with scripts/make-icon.sh.
import AppKit

let canvas: CGFloat = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon_1024.png"
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(canvas), pixelsHigh: Int(canvas), bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext

func color(_ hex: UInt32, _ a: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

// Body on Apple's 824 pt grid with a continuous-corner rounded rect.
let body = NSRect(x: 100, y: 100, width: 824, height: 824)
let bodyPath = NSBezierPath(roundedRect: body, xRadius: 186, yRadius: 186)

// Drop shadow for the body.
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: color(0x0B1E4A, 0.35).cgColor)
color(0x2F63E8).setFill()
bodyPath.fill()
ctx.restoreGState()

// Background gradient: bright blue at the top to deep indigo at the bottom.
ctx.saveGState()
bodyPath.addClip()
NSGradient(colors: [color(0x5AA2FF), color(0x3D74F2), color(0x3346D6)], atLocations: [0, 0.55, 1],
           colorSpace: .sRGB)!.draw(in: body, angle: -90)
// Soft top highlight.
NSGradient(colors: [color(0xFFFFFF, 0.22), color(0xFFFFFF, 0)])!.draw(in: NSRect(x: 100, y: 560, width: 824, height: 364), angle: -90)
ctx.restoreGState()

// Page with a folded top-right corner.
let page = NSRect(x: 292, y: 214, width: 440, height: 580)
let fold: CGFloat = 132
let r: CGFloat = 44
let pagePath = NSBezierPath()
pagePath.move(to: NSPoint(x: page.minX + r, y: page.minY))
pagePath.line(to: NSPoint(x: page.maxX - r, y: page.minY))
pagePath.appendArc(withCenter: NSPoint(x: page.maxX - r, y: page.minY + r), radius: r, startAngle: 270, endAngle: 360)
pagePath.line(to: NSPoint(x: page.maxX, y: page.maxY - fold))
pagePath.line(to: NSPoint(x: page.maxX - fold, y: page.maxY))
pagePath.line(to: NSPoint(x: page.minX + r, y: page.maxY))
pagePath.appendArc(withCenter: NSPoint(x: page.minX + r, y: page.maxY - r), radius: r, startAngle: 90, endAngle: 180)
pagePath.line(to: NSPoint(x: page.minX, y: page.minY + r))
pagePath.appendArc(withCenter: NSPoint(x: page.minX + r, y: page.minY + r), radius: r, startAngle: 180, endAngle: 270)
pagePath.close()

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 40, color: color(0x0A1A55, 0.38).cgColor)
color(0xFFFFFF).setFill()
pagePath.fill()
ctx.restoreGState()
ctx.saveGState()
pagePath.addClip()
NSGradient(colors: [color(0xFFFFFF), color(0xE9EFFD)])!.draw(in: page, angle: -90)
ctx.restoreGState()

// Folded corner flap.
let flap = NSBezierPath()
flap.move(to: NSPoint(x: page.maxX - fold, y: page.maxY))
flap.line(to: NSPoint(x: page.maxX - fold + 10, y: page.maxY - fold + 30))
flap.curve(to: NSPoint(x: page.maxX - fold + 30, y: page.maxY - fold + 10),
           controlPoint1: NSPoint(x: page.maxX - fold + 12, y: page.maxY - fold + 16),
           controlPoint2: NSPoint(x: page.maxX - fold + 16, y: page.maxY - fold + 12))
flap.line(to: NSPoint(x: page.maxX, y: page.maxY - fold))
flap.close()
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: -6, height: -6), blur: 14, color: color(0x0A1A55, 0.22).cgColor)
color(0xC9D7FB).setFill()
flap.fill()
ctx.restoreGState()

// Bold "1" in the brand blue.
let font = NSFont.systemFont(ofSize: 350, weight: .heavy)
let style = NSMutableParagraphStyle()
style.alignment = .center
let one = NSAttributedString(string: "1", attributes: [.font: font, .foregroundColor: color(0x3A62EA), .paragraphStyle: style])
let size = one.size()
one.draw(at: NSPoint(x: page.midX - size.width / 2 - 6, y: page.midY - size.height / 2 + 40))

// Two short text lines under the numeral.
color(0x3A62EA, 0.28).setFill()
NSBezierPath(roundedRect: NSRect(x: page.minX + 92, y: page.minY + 78, width: 256, height: 26), xRadius: 13, yRadius: 13).fill()
color(0x3A62EA, 0.18).setFill()
NSBezierPath(roundedRect: NSRect(x: page.minX + 92, y: page.minY + 128, width: 180, height: 26), xRadius: 13, yRadius: 13).fill()

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")
