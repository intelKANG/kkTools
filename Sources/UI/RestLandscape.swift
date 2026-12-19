import SwiftUI

/// An opaque, still scene. No desktop capture, network access or frame timer.
struct RestLandscape: View, Equatable {
    let longBreak: Bool

    var body: some View {
        Canvas(opaque: true) { context, size in
            let w = size.width, h = size.height, scale = min(w, h)
            guard scale > 0 else { return }
            let horizon = h * 0.66
            let moon = w < h ? CGPoint(x: w * 0.86, y: h * 0.09) : CGPoint(x: w * 0.80, y: h * 0.315)
            let paper = Color(red: 1, green: 0.96, blue: 0.84)
            let sky = longBreak ? [0x100f29, 0x302b57, 0x716099, 0xf3ab91]
                                 : [0x061427, 0x13334e, 0x407887, 0x9bd0be]
            let mountains = longBreak ? [0x605682, 0x453f68, 0x272847, 0x10172d]
                                       : [0x4f898b, 0x2a5a6b, 0x16384c, 0x0a2133]
            var seed: UInt64 = 723
            func noise() -> CGFloat {
                seed = seed &* 6364136223846793005 &+ 1
                return CGFloat(seed >> 40) / 16777216
            }
            func color(_ rgb: Int) -> Color {
                Color(red: Double(rgb >> 16) / 255, green: Double((rgb >> 8) & 255) / 255,
                      blue: Double(rgb & 255) / 255)
            }
            func wash(_ rgb: [Int], from y: CGFloat, to end: CGFloat) {
                context.fill(Path(CGRect(x: 0, y: y, width: w, height: end - y + 1)),
                             with: .linearGradient(Gradient(colors: rgb.map(color)),
                                                   startPoint: CGPoint(x: 0, y: y), endPoint: CGPoint(x: 0, y: end)))
            }
            func glow(_ center: CGPoint, radius: CGFloat, tint: Color) {
                context.fill(Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius,
                                                     width: radius * 2, height: radius * 2)),
                             with: .radialGradient(Gradient(colors: [tint, tint.opacity(0)]),
                                                   center: center, startRadius: 0, endRadius: radius))
            }
            wash(sky, from: 0, to: horizon)
            glow(CGPoint(x: moon.x, y: horizon), radius: scale * 0.5, tint: color(0xffcc90).opacity(0.88))
            for _ in 0..<145 {
                let x = noise() * w, y = noise() * h * 0.42
                let d = (0.55 + pow(noise(), 4) * 1.7) * min(1.6, scale / 750)
                context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: d, height: d)),
                             with: .color(.white.opacity(0.15 + noise() * 0.6)))
            }
            let r = scale * 0.039
            glow(moon, radius: r * 5, tint: paper.opacity(0.22))
            glow(moon, radius: r * 2, tint: paper.opacity(0.32))
            context.fill(Path(ellipseIn: CGRect(x: moon.x - r, y: moon.y - r, width: r * 2, height: r * 2)),
                         with: .color(paper))
            // Each ridge has its own uneven silhouette and soft reflected slope.
            wash([sky[2], mountains[2], 0x061222], from: horizon, to: h)
            let ridges: [[CGFloat]] = [
                [38, 36, 45, 48, 42, 51, 54, 48, 55, 50, 53, 50, 46, 50, 43, 46, 40],
                [42, 46, 50, 54, 52, 55, 51, 56, 58, 55, 58, 56, 51, 54, 52, 47, 44],
                [50, 54, 57, 55, 59, 60, 58, 61, 63, 62, 60, 58, 60, 57, 54, 52, 48],
                [54, 59, 60, 62, 64, 63, 65, 66, 67, 67, 65, 64, 63, 62, 59, 57, 55]
            ]
            for (index, ridge) in ridges.enumerated() {
                let tint = color(mountains[index])
                var path = Path()
                path.move(to: CGPoint(x: 0, y: horizon))
                var jitter: CGFloat = 0
                for i in 0...800 {
                    let a = CGFloat(i) / 50, n = min(Int(a), 15)
                    jitter = jitter * 0.91 + (noise() - 0.5) * 0.52
                    let y = ridge[n] + (ridge[n+1] - ridge[n]) * (a - CGFloat(n)) + jitter
                    path.addLine(to: CGPoint(x: w * a / 16, y: min(horizon, h * y / 100)))
                }
                path.addLine(to: CGPoint(x: w, y: horizon))
                path.closeSubpath()
                context.fill(path, with: .color(tint))
                let flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -0.72, tx: 0, ty: horizon * 1.72)
                context.fill(path.applying(flip), with: .color(tint.opacity(0.55)))
            }
            // Broken bands of moonlight on the lake.
            for i in 0..<420 {
                let t = noise()
                let x = i < 200 ? moon.x + (noise() - noise()) * (0.08 + t * 0.25) * scale : noise() * w
                let rect = CGRect(x: x, y: horizon + pow(t, 1.7) * h * 0.34,
                                  width: scale * (0.004 + noise() * 0.043), height: 0.4 + t)
                let strength = i < 200 ? (1 - t) * 0.6 : 0.13
                context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(paper.opacity(noise() * strength)))
            }
            // Conifers in silhouette frame the water without crossing the type.
            for side: CGFloat in [-1, 1] {
                for layer in 0...1 {
                    let tint = color(layer == 0 ? 0x0a1e2c : 0x061222)
                    var bank = Path()
                    let edge: CGFloat = side == 1 ? w : 0
                    bank.move(to: CGPoint(x: edge, y: h))
                    for i in 0...100 {
                        let t = CGFloat(i) / 100
                        let x = edge - side * t * w * (layer == 0 ? 0.29 : 0.36)
                        let y = (0.66 + 0.12 * CGFloat(layer) + t * (side == 1 ? 0.36 : 0.28) + 0.012 * noise()) * h
                        bank.addLine(to: CGPoint(x: x, y: y))
                        let height = scale * (0.018 + pow(1 - t, 3) * (0.04 + 0.20 * noise()))
                        let top = y - height
                        let span = height * (0.10 + noise() * 0.065)
                        var pine = Path()
                        pine.move(to: CGPoint(x: x, y: top))
                        for branch in 1...13 {
                            let f = CGFloat(branch) / 13
                            let width = span * f * (0.72 + noise() * 0.38)
                            pine.addLine(to: CGPoint(x: x - width, y: top + f * height))
                            pine.addLine(to: CGPoint(x: x - width * 0.43, y: top + (f - 0.032) * height))
                        }
                        pine.addLine(to: CGPoint(x: x, y: y + 2))
                        for branch in (1...13).reversed() {
                            let f = CGFloat(branch) / 13
                            let width = span * f * (0.72 + noise() * 0.38)
                            pine.addLine(to: CGPoint(x: x + width * 0.43, y: top + (f - 0.032) * height))
                            pine.addLine(to: CGPoint(x: x + width, y: top + f * height))
                        }
                        pine.closeSubpath()
                        context.fill(pine, with: .color(tint))
                    }
                    bank.addLine(to: CGPoint(x: edge - side * w * 0.36, y: h))
                    context.fill(bank, with: .color(tint))
                }
            }
            glow(CGPoint(x: w / 2, y: h * 0.48), radius: max(scale * 0.65, min(440, w)),
                 tint: color(0x041326).opacity(0.82))
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}
