import SwiftUI

enum Theme {
    static let cyan = Color(red: 0.1, green: 0.88, blue: 1.0)
    static let cyanDim = Color(red: 0.1, green: 0.88, blue: 1.0).opacity(0.35)
    static let panel = Color(red: 0.01, green: 0.02, blue: 0.04).opacity(0.72)
    static let text = Color(red: 0.86, green: 0.95, blue: 1.0)
    static let subtle = Color(red: 0.55, green: 0.7, blue: 0.8)
    static let amber = Color(red: 1.0, green: 0.72, blue: 0.2)
    static let danger = Color(red: 1.0, green: 0.2, blue: 0.25)

    static func font(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .default).width(.expanded)
    }

    static func mono(_ size: CGFloat, _ weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

/// Neon text: a crisp face with a soft colored halo.
struct GlowText: View {
    let text: String
    var size: CGFloat = 20
    var weight: Font.Weight = .bold
    var color: Color = Theme.cyan
    var tracking: CGFloat = 2

    var body: some View {
        Text(text)
            .font(Theme.font(size, weight))
            .tracking(tracking)
            .foregroundColor(.white.opacity(0.95))
            .shadow(color: color.opacity(0.95), radius: size * 0.12)
            .shadow(color: color.opacity(0.7), radius: size * 0.35)
    }
}

/// Thin angular panel with glowing edges.
struct NeonPanel<Content: View>: View {
    var color: Color = Theme.cyan
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(18)
            .background(
                ZStack {
                    CutCornerShape(cut: 14).fill(Theme.panel)
                    CutCornerShape(cut: 14).stroke(color.opacity(0.55), lineWidth: 1)
                        .shadow(color: color.opacity(0.6), radius: 6)
                }
            )
    }
}

struct CutCornerShape: Shape {
    var cut: CGFloat
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX + cut, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - cut))
        p.addLine(to: CGPoint(x: r.maxX - cut, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + cut))
        p.closeSubpath()
        return p
    }
}

struct StatBar: View {
    let label: String
    let value: Float
    var color: Color = Theme.cyan

    var body: some View {
        HStack(spacing: 10) {
            Text(label).font(Theme.font(10, .semibold)).tracking(1.5).foregroundColor(Theme.subtle)
                .frame(width: 92, alignment: .leading)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Rectangle().fill(Color.white.opacity(0.08))
                    Rectangle().fill(color).frame(width: g.size.width * CGFloat(max(0.04, min(1, value))))
                        .shadow(color: color, radius: 4)
                }
            }
            .frame(height: 5)
        }
    }
}
