// Draws the GitHub social preview card (1280x640) in the style of GitHub's own repository cards:
// owner/name, description, owner avatar, a row of facts, the GitHub mark and a language bar.
// Usage: swift Tools/make_social_card.swift <avatar.png> <github-mark.svg> <out.png>
import AppKit

let args = CommandLine.arguments
guard args.count == 4 else {
    print("usage: make_social_card.swift <avatar.png> <github-mark.svg> <out.png>")
    exit(1)
}
guard let avatar = NSImage(contentsOfFile: args[1]) else { print("cannot read avatar"); exit(1) }
guard let mark = NSImage(contentsOfFile: args[2]) else { print("cannot read GitHub mark"); exit(1) }

let owner = "shmuelr16"
let repo = "VOLTLINE"
let summary = "Neon light-bike arena battles and street races. Native macOS game in Swift + Metal, everything generated in code."
// Same badges as the README (shields.io "for-the-badge" style), drawn locally.
let cyan = NSColor(srgbRed: 0x22 / 255, green: 0xD3 / 255, blue: 0xEE / 255, alpha: 1)
let badges: [(label: String, symbol: String?, value: String, color: NSColor, darkText: Bool)] = [
    ("RELEASE", nil, "V1.0.0", cyan, true),
    ("TESTS", nil, "PASSING", NSColor(srgbRed: 0x2E / 255, green: 0xA0 / 255, blue: 0x43 / 255, alpha: 1), false),
    ("MACOS", "apple.logo", "14+", NSColor(srgbRed: 0xE6 / 255, green: 0xE8 / 255, blue: 0xEB / 255, alpha: 1), true),
    ("APPLE SILICON + INTEL", nil, "UNIVERSAL", cyan, true),
    ("SWIFT", "swift", "5.9+", NSColor(srgbRed: 0xF0 / 255, green: 0x51 / 255, blue: 0x38 / 255, alpha: 1), false),
    ("RENDERING", nil, "METAL", NSColor(srgbRed: 0x8B / 255, green: 0x5C / 255, blue: 0xF6 / 255, alpha: 1), false),
    ("LICENSE", nil, "MIT", NSColor(srgbRed: 0xFA / 255, green: 0xCC / 255, blue: 0x15 / 255, alpha: 1), true),
]
let languages: [(share: CGFloat, color: NSColor)] = [
    (0.993, NSColor(srgbRed: 0xF0 / 255, green: 0x51 / 255, blue: 0x38 / 255, alpha: 1)),  // Swift
    (0.007, NSColor(srgbRed: 0x89 / 255, green: 0xE0 / 255, blue: 0x51 / 255, alpha: 1)),  // Shell
]

let W: CGFloat = 1280, H: CGFloat = 640, pad: CGFloat = 80
let ink = NSColor(srgbRed: 0x1F / 255, green: 0x23 / 255, blue: 0x28 / 255, alpha: 1)
let muted = NSColor(srgbRed: 0x59 / 255, green: 0x63 / 255, blue: 0x6E / 255, alpha: 1)

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W), pixelsHigh: Int(H), bitsPerSample: 8,
                           samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                           bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
// Flipped context so y grows downwards, like a page layout, with text drawn upright.
let cg = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
cg.translateBy(x: 0, y: H)
cg.scaleBy(x: 1, y: -1)
NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)

NSColor.white.setFill()
NSRect(x: 0, y: 0, width: W, height: H).fill()

func paragraph(_ lineHeight: CGFloat) -> NSParagraphStyle {
    let p = NSMutableParagraphStyle()
    p.minimumLineHeight = lineHeight
    p.maximumLineHeight = lineHeight
    p.lineBreakMode = .byWordWrapping
    return p
}

// Title: owner/ in regular weight, repository name in bold.
let textWidth = W - pad * 2 - 240
let title = NSMutableAttributedString(string: owner + "/", attributes: [
    .font: NSFont.systemFont(ofSize: 64, weight: .regular), .foregroundColor: ink, .paragraphStyle: paragraph(76),
])
title.append(NSAttributedString(string: repo, attributes: [
    .font: NSFont.systemFont(ofSize: 64, weight: .bold), .foregroundColor: ink, .paragraphStyle: paragraph(76),
]))
let titleRect = title.boundingRect(with: NSSize(width: textWidth, height: 400), options: [.usesLineFragmentOrigin])
title.draw(with: NSRect(x: pad, y: 96, width: textWidth, height: titleRect.height), options: [.usesLineFragmentOrigin])

let desc = NSAttributedString(string: summary, attributes: [
    .font: NSFont.systemFont(ofSize: 30, weight: .regular), .foregroundColor: muted, .paragraphStyle: paragraph(44),
])
let descY = 96 + titleRect.height + 24
let descH = desc.boundingRect(with: NSSize(width: textWidth, height: 400), options: [.usesLineFragmentOrigin]).height
desc.draw(with: NSRect(x: pad, y: descY, width: textWidth, height: descH), options: [.usesLineFragmentOrigin])

// Owner avatar, top right, rounded like GitHub's cards.
let av = NSRect(x: W - pad - 200, y: 80, width: 200, height: 200)
NSGraphicsContext.saveGraphicsState()
NSBezierPath(roundedRect: av, xRadius: 24, yRadius: 24).addClip()
avatar.draw(in: av, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
NSGraphicsContext.restoreGraphicsState()

// Badges, wrapped into rows that leave room for the GitHub mark on the right.
let badgeH: CGFloat = 46, gap: CGFloat = 14, padX: CGFloat = 16
let badgeFont = NSFont.systemFont(ofSize: 19, weight: .bold)
let labelBg = NSColor(srgbRed: 0x0B / 255, green: 0x12 / 255, blue: 0x20 / 255, alpha: 1)
let rowMax = W - pad * 2 - 110
func badgeText(_ s: String, _ color: NSColor) -> NSAttributedString {
    NSAttributedString(string: s, attributes: [.font: badgeFont, .foregroundColor: color, .kern: 1.4])
}
var x = pad, y: CGFloat = max(descY + descH + 40, 310)
for b in badges {
    let label = badgeText(b.label, .white)
    let value = badgeText(b.value, b.darkText ? ink : .white)
    let cfg = NSImage.SymbolConfiguration(pointSize: 20, weight: .semibold)
        .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
    let icon = b.symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil)?.withSymbolConfiguration(cfg) }
    let iconW = icon.map { $0.size.width + 10 } ?? 0
    let lw = padX * 2 + iconW + label.size().width, vw = padX * 2 + value.size().width
    if x + lw + vw > pad + rowMax { x = pad; y += badgeH + gap }
    let whole = NSBezierPath(roundedRect: NSRect(x: x, y: y, width: lw + vw, height: badgeH), xRadius: 6, yRadius: 6)
    NSGraphicsContext.saveGraphicsState()
    whole.addClip()
    labelBg.setFill(); NSRect(x: x, y: y, width: lw, height: badgeH).fill()
    b.color.setFill(); NSRect(x: x + lw, y: y, width: vw, height: badgeH).fill()
    NSGraphicsContext.restoreGraphicsState()
    var tx = x + padX
    if let icon {
        icon.draw(in: NSRect(x: tx, y: y + (badgeH - icon.size.height) / 2, width: icon.size.width, height: icon.size.height),
                  from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        tx += iconW
    }
    label.draw(at: NSPoint(x: tx, y: y + (badgeH - label.size().height) / 2))
    value.draw(at: NSPoint(x: x + lw + padX, y: y + (badgeH - value.size().height) / 2))
    x += lw + vw + gap
}
let rowY = y

// GitHub mark, bottom right.
let markSize: CGFloat = 72
mark.draw(in: NSRect(x: W - pad - markSize, y: rowY + 20 - markSize / 2, width: markSize, height: markSize),
          from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)

// Language bar along the bottom edge.
var bx: CGFloat = 0
for l in languages {
    l.color.setFill()
    NSRect(x: bx, y: H - 20, width: W * l.share, height: 20).fill()
    bx += W * l.share
}

NSGraphicsContext.restoreGraphicsState()
let png = rep.representation(using: .png, properties: [:])!
try! png.write(to: URL(fileURLWithPath: args[3]))
print("wrote \(args[3])")
