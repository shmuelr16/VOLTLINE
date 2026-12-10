// Generates the README logo banner and the social preview image.
// Usage: swift Tools/make_brand.swift <icon-1024.png> <background-screenshot.png> <output-dir>
// Writes <output-dir>/logo.png (1600x400) and <output-dir>/social-neon.png (1280x640, a neon alternative;
// the GitHub social preview itself comes from make_social_card.swift).
import AppKit
import CoreGraphics

let args = CommandLine.arguments
guard args.count >= 4,
      let icon = NSImage(contentsOfFile: args[1])?.cgImage(forProposedRect: nil, context: nil, hints: nil),
      let shot = NSImage(contentsOfFile: args[2])?.cgImage(forProposedRect: nil, context: nil, hints: nil)
else {
    print("usage: swift Tools/make_brand.swift <icon.png> <screenshot.png> <out-dir>")
    exit(1)
}
let outDir = args[3]
try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

let cyan = NSColor(red: 0.2, green: 0.92, blue: 1.0, alpha: 1)
let magenta = NSColor(red: 1.0, green: 0.25, blue: 0.85, alpha: 1)
let subtle = NSColor(red: 0.62, green: 0.78, blue: 0.9, alpha: 1)

func font(_ size: CGFloat) -> NSFont {
    for name in ["Futura-CondensedExtraBold", "AvenirNextCondensed-Heavy", "DINCondensed-Bold"] {
        if let f = NSFont(name: name, size: size) { return f }
    }
    return NSFont.systemFont(ofSize: size, weight: .black)
}

func canvas(_ w: Int, _ h: Int, _ draw: (CGContext) -> Void) -> CGImage {
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    draw(ctx)
    NSGraphicsContext.restoreGraphicsState()
    return ctx.makeImage()!
}

func save(_ img: CGImage, _ name: String) {
    let rep = NSBitmapImageRep(cgImage: img)
    let data = rep.representation(using: .png, properties: [:])!
    try! data.write(to: URL(fileURLWithPath: outDir).appendingPathComponent(name))
    print("wrote \(name) \(img.width)x\(img.height)")
}

/// Neon wordmark: wide glow, tight glow, then a bright core. Returns the text width.
@discardableResult
func wordmark(_ ctx: CGContext, _ text: String, at p: CGPoint, size: CGFloat, kern: CGFloat) -> CGFloat {
    let f = font(size)
    func attrs(_ c: NSColor) -> [NSAttributedString.Key: Any] { [.font: f, .foregroundColor: c, .kern: kern] }
    let str = NSAttributedString(string: text, attributes: attrs(.white))
    for (blur, color) in [(size * 0.45, cyan.withAlphaComponent(0.9)), (size * 0.16, cyan), (size * 0.05, cyan)] {
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: blur, color: color.cgColor)
        NSAttributedString(string: text, attributes: attrs(cyan.withAlphaComponent(0.85))).draw(at: p)
        ctx.restoreGState()
    }
    NSAttributedString(string: text, attributes: attrs(NSColor(red: 0.88, green: 0.99, blue: 1, alpha: 1))).draw(at: p)
    return str.size().width
}

func spaced(_ ctx: CGContext, _ text: String, at p: CGPoint, size: CGFloat, color: NSColor, kern: CGFloat = 4) {
    let f = NSFont.systemFont(ofSize: size, weight: .semibold)
    NSAttributedString(string: text, attributes: [.font: f, .foregroundColor: color, .kern: kern]).draw(at: p)
}

/// Light trail: a glowing line that fades from cyan to magenta.
func trail(_ ctx: CGContext, from a: CGPoint, to b: CGPoint, width: CGFloat) {
    ctx.saveGState()
    ctx.setLineCap(.round)
    ctx.setShadow(offset: .zero, blur: width * 5, color: cyan.cgColor)
    ctx.setStrokeColor(cyan.withAlphaComponent(0.9).cgColor)
    ctx.setLineWidth(width)
    ctx.move(to: a); ctx.addLine(to: b); ctx.strokePath()
    ctx.restoreGState()
    let grad = CGGradient(colorsSpace: nil, colors: [NSColor.white.cgColor, cyan.cgColor,
                                                     magenta.withAlphaComponent(0).cgColor] as CFArray,
                          locations: [0, 0.55, 1])!
    ctx.saveGState()
    ctx.addRect(CGRect(x: a.x, y: a.y - width * 0.3, width: b.x - a.x, height: width * 0.6))
    ctx.clip()
    ctx.drawLinearGradient(grad, start: b, end: a, options: [])
    ctx.restoreGState()
}

/// Perspective floor grid toward a horizon.
func grid(_ ctx: CGContext, rect r: CGRect, horizon: CGFloat, alpha: CGFloat) {
    ctx.saveGState()
    ctx.clip(to: CGRect(x: r.minX, y: r.minY, width: r.width, height: horizon - r.minY))
    ctx.setStrokeColor(cyan.withAlphaComponent(alpha).cgColor)
    ctx.setLineWidth(1.5)
    let vx = r.midX
    for k in -24...24 {
        ctx.move(to: CGPoint(x: vx + CGFloat(k) * 18, y: horizon))
        ctx.addLine(to: CGPoint(x: vx + CGFloat(k) * 260, y: r.minY))
    }
    var y = horizon
    var step: CGFloat = 6
    while y > r.minY {
        ctx.move(to: CGPoint(x: r.minX, y: y)); ctx.addLine(to: CGPoint(x: r.maxX, y: y))
        y -= step
        step *= 1.32
    }
    ctx.strokePath()
    ctx.restoreGState()
    // horizon glow
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 24, color: cyan.cgColor)
    ctx.setStrokeColor(cyan.withAlphaComponent(0.8).cgColor)
    ctx.setLineWidth(2)
    ctx.move(to: CGPoint(x: r.minX, y: horizon)); ctx.addLine(to: CGPoint(x: r.maxX, y: horizon))
    ctx.strokePath()
    ctx.restoreGState()
}

// ---- README logo banner
let logo = canvas(1600, 400) { ctx in
    let r = CGRect(x: 0, y: 0, width: 1600, height: 400)
    let plate = CGPath(roundedRect: r.insetBy(dx: 4, dy: 4), cornerWidth: 36, cornerHeight: 36, transform: nil)
    ctx.addPath(plate)
    ctx.clip()
    let bg = CGGradient(colorsSpace: nil, colors: [NSColor(red: 0.01, green: 0.02, blue: 0.05, alpha: 1).cgColor,
                                                   NSColor(red: 0.03, green: 0.07, blue: 0.13, alpha: 1).cgColor] as CFArray,
                        locations: [0, 1])!
    ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: 400), end: CGPoint(x: 0, y: 0), options: [])
    grid(ctx, rect: r, horizon: 150, alpha: 0.16)
    ctx.draw(icon, in: CGRect(x: 70, y: 50, width: 300, height: 300))
    let w = wordmark(ctx, "VOLTLINE", at: CGPoint(x: 400, y: 150), size: 190, kern: 14)
    trail(ctx, from: CGPoint(x: 404, y: 132), to: CGPoint(x: 404 + w, y: 132), width: 7)
    spaced(ctx, "LIGHT-BIKE ARENA RACING  ·  NATIVE macOS  ·  METAL", at: CGPoint(x: 408, y: 74), size: 30,
           color: subtle, kern: 5)
    ctx.resetClip()
    ctx.addPath(plate)
    ctx.setStrokeColor(cyan.withAlphaComponent(0.35).cgColor)
    ctx.setLineWidth(3)
    ctx.strokePath()
}
save(logo, "logo.png")

// ---- Social preview (GitHub recommends 1280x640)
let social = canvas(1280, 640) { ctx in
    // Screenshot, aspect-filled
    let sw = CGFloat(shot.width), sh = CGFloat(shot.height)
    let scale = max(1280 / sw, 640 / sh)
    let dw = sw * scale, dh = sh * scale
    ctx.draw(shot, in: CGRect(x: (1280 - dw) / 2 + 200, y: (640 - dh) / 2, width: dw, height: dh))
    // Darken toward the left for the text
    let shade = CGGradient(colorsSpace: nil, colors: [NSColor(white: 0, alpha: 0.92).cgColor,
                                                      NSColor(white: 0, alpha: 0.7).cgColor,
                                                      NSColor(white: 0, alpha: 0.05).cgColor] as CFArray,
                           locations: [0, 0.45, 1])!
    ctx.drawLinearGradient(shade, start: .zero, end: CGPoint(x: 1280, y: 0), options: [])
    let bottom = CGGradient(colorsSpace: nil, colors: [NSColor(white: 0, alpha: 0.7).cgColor,
                                                       NSColor(white: 0, alpha: 0).cgColor] as CFArray,
                            locations: [0, 1])!
    ctx.drawLinearGradient(bottom, start: .zero, end: CGPoint(x: 0, y: 220), options: [])
    ctx.draw(icon, in: CGRect(x: 64, y: 400, width: 170, height: 170))
    let w = wordmark(ctx, "VOLTLINE", at: CGPoint(x: 70, y: 245), size: 150, kern: 10)
    trail(ctx, from: CGPoint(x: 74, y: 232), to: CGPoint(x: 74 + w, y: 232), width: 6)
    spaced(ctx, "Neon light-bike arena battles and street races", at: CGPoint(x: 74, y: 170), size: 30,
           color: .white, kern: 0.5)
    spaced(ctx, "NATIVE macOS  ·  SWIFT + METAL  ·  APPLE SILICON & INTEL", at: CGPoint(x: 74, y: 70), size: 22,
           color: cyan, kern: 3)
}
save(social, "social-neon.png")
