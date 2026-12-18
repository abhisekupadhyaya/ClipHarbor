import SwiftUI

/// Two sheets and a folded paper clip, drawn from the same artwork at every icon size.
struct HarborMark: View {
    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 100, y: size.height / 100)
            let tile = RoundedRectangle(cornerRadius: 28, style: .continuous)
                .path(in: CGRect(x: 0, y: 0, width: 100, height: 100))
            context.fill(tile, with: .linearGradient(Gradient(colors: [
                Color(red: 0.21, green: 0.85, blue: 1),
                Color(red: 0.02, green: 0.44, blue: 0.98),
                Color(red: 0.19, green: 0.18, blue: 0.81)
            ]), startPoint: CGPoint(x: 15, y: 0), endPoint: CGPoint(x: 77, y: 104)))
            context.clip(to: tile)
            context.stroke(tile, with: .color(.white.opacity(0.33)), lineWidth: 2)
            var back = context
            back.translateBy(x: 45, y: 45)
            back.rotate(by: .degrees(-12))
            let page = Path(roundedRect: CGRect(x: -24, y: -27, width: 48, height: 54), cornerRadius: 9)
            back.fill(page, with: .color(.white.opacity(0.56)))
            let front = Path(roundedRect: CGRect(x: 31, y: 28, width: 50, height: 56), cornerRadius: 10)
            context.drawLayer { layer in
                layer.addFilter(.shadow(color: .indigo.opacity(0.52), radius: 5, y: 3))
                layer.fill(front, with: .color(.white))
            }
            context.translateBy(x: 55, y: 56)
            context.rotate(by: .degrees(34))
            var wire = Path()
            wire.move(to: CGPoint(x: -12, y: -5))
            wire.addLine(to: CGPoint(x: -12, y: 7))
            wire.addCurve(to: CGPoint(x: 12, y: 7), control1: CGPoint(x: -12, y: 23), control2: CGPoint(x: 12, y: 23))
            wire.addLine(to: CGPoint(x: 12, y: -10))
            wire.addCurve(to: CGPoint(x: -4, y: -10), control1: CGPoint(x: 12, y: -21), control2: CGPoint(x: -4, y: -21))
            wire.addLine(to: CGPoint(x: -4, y: 7))
            wire.addCurve(to: CGPoint(x: 4, y: 7), control1: CGPoint(x: -4, y: 12.4), control2: CGPoint(x: 4, y: 12.4))
            wire.addLine(to: CGPoint(x: 4, y: -9))
            let metal = Gradient(colors: [Color(red: 0.05, green: 0.61, blue: 0.98), Color.indigo])
            context.stroke(wire, with: .linearGradient(metal, startPoint: CGPoint(x: 0, y: -18),
                                                        endPoint: CGPoint(x: 0, y: 20)),
                           style: StrokeStyle(lineWidth: 4.8, lineCap: .round))
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}
