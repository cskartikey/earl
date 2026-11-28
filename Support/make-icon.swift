// Usage: swift Support/make-icon.swift out.png
import AppKit

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write("usage: make-icon.swift OUT.png\n".data(using: .utf8)!)
    exit(1)
}

let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024, bitsPerSample: 8,
    samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

// 100×100 design space, y down, mapped onto the 824 px icon body.
let unit: CGFloat = 8.24
func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: 100 + x * unit, y: 924 - y * unit) }
func curve(_ t0: CGFloat, _ t1: CGFloat, steps: Int, _ f: (CGFloat) -> (CGFloat, CGFloat)) -> CGPath {
    let path = CGMutablePath()
    for i in 0...steps {
        let (x, y) = f(t0 + (t1 - t0) * CGFloat(i) / CGFloat(steps))
        i == 0 ? path.move(to: p(x, y)) : path.addLine(to: p(x, y))
    }
    return path
}

let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let shape = CGPath(roundedRect: body, cornerWidth: 22.5 * unit, cornerHeight: 22.5 * unit, transform: nil)

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: rgb(0x000000, 0.35))
ctx.addPath(shape)
ctx.setFillColor(rgb(0x15161C))
ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(shape)
ctx.clip()
ctx.setLineCap(.round)
ctx.setLineJoin(.round)

ctx.setStrokeColor(rgb(0xFFFFFF, 0.06))
ctx.setLineWidth(0.5 * unit)
for v in stride(from: CGFloat(10), to: 100, by: 10) {
    ctx.move(to: p(v, 0)); ctx.addLine(to: p(v, 100))
    ctx.move(to: p(0, v)); ctx.addLine(to: p(100, v))
}
ctx.strokePath()

// 3:2 Lissajous.
ctx.addPath(curve(0, 2 * .pi, steps: 600) { t in (50 + 30 * sin(3 * t + .pi / 4), 54 - 22 * sin(2 * t)) })
ctx.closePath()
ctx.setStrokeColor(rgb(0x58C4DD, 0.22))
ctx.setLineWidth(1.4 * unit)
ctx.strokePath()

// Band: x = cos t, y = −cos 2t.
ctx.addPath(curve(0, .pi, steps: 200) { t in (50 + 30 * cos(t), 54 + 22 * cos(2 * t)) })
ctx.setStrokeColor(rgb(0x58C4DD))
ctx.setLineWidth(5.5 * unit)
ctx.strokePath()

ctx.setFillColor(rgb(0xFFD866))
for x: CGFloat in [12, 72] {
    let cup = CGRect(x: 100 + x * unit, y: 924 - 90 * unit, width: 16 * unit, height: 26 * unit)
    ctx.addPath(CGPath(roundedRect: cup, cornerWidth: 8 * unit, cornerHeight: 8 * unit, transform: nil))
    ctx.fillPath()
}
ctx.restoreGState()

NSGraphicsContext.current = nil
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
