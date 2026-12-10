// Generates the VOLTLINE app icon set. Usage: swift Tools/make_icon.swift <output.iconset>
import AppKit
import CoreGraphics

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset"
try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

func drawIcon(size: Int) -> CGImage? {
    let s = CGFloat(size)
    let cs = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    let k = s / 1024
    ctx.clear(CGRect(x: 0, y: 0, width: s, height: s))

    // Rounded-square plate (macOS icon grid: 824/1024 content box)
    let inset = 100 * k
    let rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let plate = CGPath(roundedRect: rect, cornerWidth: 185 * k, cornerHeight: 185 * k, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10 * k), blur: 30 * k, color: CGColor(gray: 0, alpha: 0.6))
    ctx.addPath(plate)
    ctx.setFillColor(CGColor(red: 0.02, green: 0.025, blue: 0.04, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(plate)
    ctx.clip()
    // Deep gradient
    let grad = CGGradient(colorsSpace: cs, colors: [
        CGColor(red: 0.0, green: 0.09, blue: 0.16, alpha: 1),
        CGColor(red: 0.01, green: 0.015, blue: 0.03, alpha: 1)
    ] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(grad, start: CGPoint(x: s / 2, y: rect.minY), end: CGPoint(x: s / 2, y: rect.maxY), options: [])

    // Perspective floor grid
    let horizon = rect.minY + rect.height * 0.42
    ctx.setLineWidth(max(1, 3 * k))
    for i in -8...8 {
        let x0 = s / 2 + CGFloat(i) * 22 * k
        let x1 = s / 2 + CGFloat(i) * 190 * k
        ctx.setStrokeColor(CGColor(red: 0.1, green: 0.8, blue: 1, alpha: 0.28))
        ctx.move(to: CGPoint(x: x0, y: horizon))
        ctx.addLine(to: CGPoint(x: x1, y: rect.minY))
        ctx.strokePath()
    }
    var y = horizon
    var step: CGFloat = 12 * k
    while y > rect.minY {
        ctx.setStrokeColor(CGColor(red: 0.1, green: 0.8, blue: 1, alpha: 0.22))
        ctx.move(to: CGPoint(x: rect.minX, y: y))
        ctx.addLine(to: CGPoint(x: rect.maxX, y: y))
        ctx.strokePath()
        y -= step
        step *= 1.45
    }
    // Horizon glow
    let hg = CGGradient(colorsSpace: cs, colors: [
        CGColor(red: 0.1, green: 0.85, blue: 1, alpha: 0.55), CGColor(red: 0.1, green: 0.85, blue: 1, alpha: 0)
    ] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(hg, startCenter: CGPoint(x: s / 2, y: horizon), startRadius: 0,
                           endCenter: CGPoint(x: s / 2, y: horizon), endRadius: 420 * k, options: [])

    // Light trail forming a "V": two energy ribbons meeting at the bottom
    func neon(_ pts: [CGPoint], _ color: CGColor, _ width: CGFloat) {
        let path = CGMutablePath()
        path.addLines(between: pts)
        for (w, a) in [(width * 5, 0.12), (width * 2.6, 0.3), (width * 1.2, 0.9)] as [(CGFloat, CGFloat)] {
            ctx.saveGState()
            ctx.setShadow(offset: .zero, blur: w * 1.5, color: color)
            ctx.setStrokeColor(color.copy(alpha: a)!)
            ctx.setLineWidth(w)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.addPath(path)
            ctx.strokePath()
            ctx.restoreGState()
        }
        ctx.setStrokeColor(CGColor(red: 0.92, green: 1, blue: 1, alpha: 1))
        ctx.setLineWidth(width * 0.45)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.addPath(path)
        ctx.strokePath()
    }
    let cyan = CGColor(red: 0.08, green: 0.88, blue: 1, alpha: 1)
    let magenta = CGColor(red: 1, green: 0.15, blue: 0.8, alpha: 1)
    neon([CGPoint(x: 270 * k, y: 790 * k), CGPoint(x: 512 * k, y: 260 * k)], cyan, 26 * k)
    neon([CGPoint(x: 512 * k, y: 260 * k), CGPoint(x: 760 * k, y: 790 * k)], magenta, 26 * k)
    // Bike head: a bright spark where the trails meet
    let spark = CGGradient(colorsSpace: cs, colors: [
        CGColor(red: 1, green: 1, blue: 1, alpha: 1), CGColor(red: 0.4, green: 0.95, blue: 1, alpha: 0.6),
        CGColor(red: 0.1, green: 0.8, blue: 1, alpha: 0)
    ] as CFArray, locations: [0, 0.25, 1])!
    ctx.drawRadialGradient(spark, startCenter: CGPoint(x: 512 * k, y: 262 * k), startRadius: 0,
                           endCenter: CGPoint(x: 512 * k, y: 262 * k), endRadius: 110 * k, options: [])
    ctx.restoreGState()

    // Rim highlight
    ctx.addPath(plate)
    ctx.setStrokeColor(CGColor(red: 0.2, green: 0.85, blue: 1, alpha: 0.35))
    ctx.setLineWidth(4 * k)
    ctx.strokePath()
    return ctx.makeImage()
}

func write(_ img: CGImage, _ name: String) {
    let url = URL(fileURLWithPath: outDir).appendingPathComponent(name)
    let rep = NSBitmapImageRep(cgImage: img)
    if let data = rep.representation(using: .png, properties: [:]) { try? data.write(to: url) }
}

for base in [16, 32, 128, 256, 512] {
    if let a = drawIcon(size: base) { write(a, "icon_\(base)x\(base).png") }
    if let b = drawIcon(size: base * 2) { write(b, "icon_\(base)x\(base)@2x.png") }
}
print("icon set written to \(outDir)")
