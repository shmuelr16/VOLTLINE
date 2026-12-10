import AppKit
import Metal
import MetalKit

/// Generates the holographic billboard atlas: original fictional brands of the Vault.
enum TextureFactory {
    static let slotCount = 8
    static let atlasSize = CGSize(width: 2048, height: 1024)

    struct Brand {
        let name: String
        let tag: String
        let color: NSColor
        let logo: Int
    }

    static let brands: [Brand] = [
        Brand(name: "NEXACORE", tag: "COMPUTE BEYOND THE DIE", color: NSColor(red: 0.2, green: 0.9, blue: 1, alpha: 1), logo: 0),
        Brand(name: "QUBIT//9", tag: "NINE STATES. ONE TRUTH.", color: NSColor(red: 1, green: 0.25, blue: 0.85, alpha: 1), logo: 1),
        Brand(name: "HALCYON CACHE", tag: "YOUR MEMORIES, PREFETCHED", color: NSColor(red: 1, green: 0.7, blue: 0.2, alpha: 1), logo: 2),
        Brand(name: "VOLTLINE", tag: "RIDE THE CURRENT", color: NSColor(red: 0.1, green: 0.95, blue: 1, alpha: 1), logo: 3),
        Brand(name: "PULSE.SYS", tag: "CLOCKED AT THE SPEED OF NOW", color: NSColor(red: 0.6, green: 1, blue: 0.2, alpha: 1), logo: 4),
        Brand(name: "ORBITAL DYNAMO", tag: "SPIN UP. NEVER SLOW DOWN.", color: NSColor(red: 0.7, green: 0.4, blue: 1, alpha: 1), logo: 5),
        Brand(name: "KILOBYTE NOODLE", tag: "HOT PACKETS 24/7", color: NSColor(red: 1, green: 0.35, blue: 0.3, alpha: 1), logo: 6),
        Brand(name: "SIGIL TRUST", tag: "ENCRYPTED SINCE BOOT", color: NSColor(red: 0.9, green: 0.95, blue: 1, alpha: 1), logo: 7)
    ]

    /// Atlas rect (u, v, w, h) of slot i.
    static func rect(_ i: Int) -> SIMD4<Float> {
        let col = i % 2, row = i / 2
        return SIMD4(Float(col) * 0.5, Float(row) * 0.25, 0.5, 0.25)
    }

    static func makeAtlas(device: MTLDevice) -> MTLTexture? {
        let w = Int(atlasSize.width), h = Int(atlasSize.height)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        // Flip to a top-left origin so slot rows match texture v coordinates.
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        let gctx = NSGraphicsContext(cgContext: ctx, flipped: true)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = gctx
        for (i, b) in brands.enumerated() {
            let col = i % 2, row = i / 2
            let r = CGRect(x: CGFloat(col) * 1024, y: CGFloat(row) * 256, width: 1024, height: 256)
            drawBrand(b, in: r, ctx: ctx)
        }
        NSGraphicsContext.restoreGraphicsState()
        guard let image = ctx.makeImage() else { return nil }
        let loader = MTKTextureLoader(device: device)
        return try? loader.newTexture(cgImage: image, options: [
            .SRGB: false,
            .generateMipmaps: true,
            .textureStorageMode: MTLStorageMode.private.rawValue
        ])
    }

    private static func drawBrand(_ b: Brand, in r: CGRect, ctx: CGContext) {
        let c = b.color
        ctx.saveGState()
        // Logo mark
        let lr = CGRect(x: r.minX + 40, y: r.minY + 38, width: 180, height: 180)
        ctx.setStrokeColor(c.cgColor)
        ctx.setFillColor(c.withAlphaComponent(0.25).cgColor)
        ctx.setLineWidth(10)
        let cx = lr.midX, cy = lr.midY
        switch b.logo {
        case 0: // concentric hex core
            for k in 0..<3 {
                let rad = CGFloat(80 - k * 26)
                let path = CGMutablePath()
                for j in 0..<6 {
                    let a = CGFloat(j) / 6 * 2 * .pi + .pi / 6
                    let p = CGPoint(x: cx + cos(a) * rad, y: cy + sin(a) * rad)
                    if j == 0 { path.move(to: p) } else { path.addLine(to: p) }
                }
                path.closeSubpath()
                ctx.addPath(path)
                ctx.strokePath()
            }
        case 1: // split qubit sphere
            ctx.strokeEllipse(in: lr.insetBy(dx: 12, dy: 12))
            ctx.move(to: CGPoint(x: cx - 80, y: cy + 30)); ctx.addLine(to: CGPoint(x: cx + 80, y: cy - 30)); ctx.strokePath()
            ctx.fillEllipse(in: CGRect(x: cx - 18, y: cy - 18, width: 36, height: 36))
        case 2: // stacked cache bars
            for k in 0..<4 {
                let y = lr.minY + 25 + CGFloat(k) * 36
                ctx.fill(CGRect(x: lr.minX + 20 + CGFloat(k) * 12, y: y, width: 140 - CGFloat(k) * 24, height: 22))
                ctx.stroke(CGRect(x: lr.minX + 20 + CGFloat(k) * 12, y: y, width: 140 - CGFloat(k) * 24, height: 22))
            }
        case 3: // lightning chevron V
            let path = CGMutablePath()
            path.move(to: CGPoint(x: cx - 70, y: cy - 70))
            path.addLine(to: CGPoint(x: cx - 10, y: cy + 75))
            path.addLine(to: CGPoint(x: cx + 10, y: cy + 10))
            path.addLine(to: CGPoint(x: cx + 70, y: cy - 70))
            ctx.addPath(path)
            ctx.setLineJoin(.miter)
            ctx.strokePath()
        case 4: // pulse wave
            let path = CGMutablePath()
            path.move(to: CGPoint(x: lr.minX, y: cy))
            path.addLine(to: CGPoint(x: lr.minX + 50, y: cy))
            path.addLine(to: CGPoint(x: lr.minX + 75, y: cy - 70))
            path.addLine(to: CGPoint(x: lr.minX + 105, y: cy + 70))
            path.addLine(to: CGPoint(x: lr.minX + 130, y: cy))
            path.addLine(to: CGPoint(x: lr.maxX, y: cy))
            ctx.addPath(path)
            ctx.strokePath()
        case 5: // orbit rings
            ctx.strokeEllipse(in: CGRect(x: cx - 85, y: cy - 35, width: 170, height: 70))
            ctx.strokeEllipse(in: CGRect(x: cx - 35, y: cy - 85, width: 70, height: 170))
            ctx.fillEllipse(in: CGRect(x: cx - 20, y: cy - 20, width: 40, height: 40))
        case 6: // bowl
            ctx.addArc(center: CGPoint(x: cx, y: cy - 10), radius: 75, startAngle: 0, endAngle: .pi, clockwise: false)
            ctx.closePath()
            ctx.drawPath(using: .fillStroke)
            for k in 0..<3 {
                let x = cx - 40 + CGFloat(k) * 40
                ctx.move(to: CGPoint(x: x, y: cy - 30)); ctx.addLine(to: CGPoint(x: x + 10, y: cy - 80)); ctx.strokePath()
            }
        default: // sigil diamond with key notch
            let path = CGMutablePath()
            path.move(to: CGPoint(x: cx, y: cy - 85))
            path.addLine(to: CGPoint(x: cx + 85, y: cy))
            path.addLine(to: CGPoint(x: cx, y: cy + 85))
            path.addLine(to: CGPoint(x: cx - 85, y: cy))
            path.closeSubpath()
            ctx.addPath(path)
            ctx.drawPath(using: .fillStroke)
            ctx.strokeEllipse(in: CGRect(x: cx - 22, y: cy - 22, width: 44, height: 44))
        }
        ctx.restoreGState()

        let nameFont = NSFont.systemFont(ofSize: 92, weight: .black).withWidth(.expanded)
        let tagFont = NSFont.monospacedSystemFont(ofSize: 30, weight: .semibold)
        let shadow = NSShadow()
        shadow.shadowColor = c
        shadow.shadowBlurRadius = 18
        let nameAttr: [NSAttributedString.Key: Any] = [.font: nameFont, .foregroundColor: c, .shadow: shadow, .kern: 4]
        let tagAttr: [NSAttributedString.Key: Any] = [.font: tagFont, .foregroundColor: NSColor(white: 0.85, alpha: 1), .kern: 6]
        var name = NSAttributedString(string: b.name, attributes: nameAttr)
        let maxW = r.width - 300
        if name.size().width > maxW {
            let scaled = NSFont.systemFont(ofSize: 92 * maxW / name.size().width, weight: .black).withWidth(.expanded)
            var a = nameAttr
            a[.font] = scaled
            name = NSAttributedString(string: b.name, attributes: a)
        }
        name.draw(at: CGPoint(x: r.minX + 260, y: r.minY + 40))
        NSAttributedString(string: b.tag, attributes: tagAttr).draw(at: CGPoint(x: r.minX + 264, y: r.minY + 170))
        ctx.setStrokeColor(c.withAlphaComponent(0.6).cgColor)
        ctx.setLineWidth(3)
        ctx.stroke(r.insetBy(dx: 8, dy: 8))
    }
}

extension NSFont {
    func withWidth(_ width: NSFont.Width) -> NSFont {
        let d = fontDescriptor.addingAttributes([.traits: [NSFontDescriptor.TraitKey.width: width.rawValue,
                                                            NSFontDescriptor.TraitKey.weight: NSFont.Weight.black.rawValue]])
        return NSFont(descriptor: d, size: pointSize) ?? self
    }
}
