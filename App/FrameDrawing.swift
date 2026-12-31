import SwiftUI

/// A bare frame with a young tree, for the empty window. Lines only.
struct FrameDrawing: View {
    private static let size = CGSize(width: 150, height: 104)

    var body: some View {
        // One even grey: the grey lets the paper through, so lines drawn over each other would be darker where they cross.
        Rectangle()
            .fill(.secondary)
            .frame(width: Self.size.width, height: Self.size.height)
            .mask {
                ZStack {
                    lines(1.6) { path in
                        for x in [22.0, 128] {
                            path.move(to: CGPoint(x: x, y: 12))
                            path.addLine(to: CGPoint(x: x, y: 94))
                        }
                        path.move(to: CGPoint(x: 10, y: 94))
                        path.addLine(to: CGPoint(x: 140, y: 94))
                    }
                    lines(1.1) { path in
                        for y in [28.0, 52, 76] {
                            path.move(to: CGPoint(x: 22, y: y))
                            path.addLine(to: CGPoint(x: 128, y: y))
                        }
                    }
                    lines(2) { path in
                        path.move(to: CGPoint(x: 75, y: 94))
                        path.addLine(to: CGPoint(x: 75, y: 70))
                    }
                    lines(1.3) { path in
                        leaf(&path, from: 78, to: CGPoint(x: 66, y: 65), CGPoint(x: 69, y: 75), CGPoint(x: 66, y: 70), CGPoint(x: 72, y: 66), CGPoint(x: 75, y: 70))
                        leaf(&path, from: 72, to: CGPoint(x: 83, y: 61), CGPoint(x: 80, y: 70), CGPoint(x: 83, y: 66), CGPoint(x: 78, y: 62), CGPoint(x: 75, y: 65))
                    }
                }
            }
            .accessibilityHidden(true)
    }

    private func lines(_ width: CGFloat, _ draw: (inout Path) -> Void) -> some View {
        Path(draw).stroke(style: StrokeStyle(lineWidth: width, lineCap: .round))
    }

    /// From the trunk out to the tip and back.
    private func leaf(_ path: inout Path, from y: CGFloat, to tip: CGPoint, _ a: CGPoint, _ b: CGPoint, _ c: CGPoint, _ d: CGPoint) {
        path.move(to: CGPoint(x: 75, y: y))
        path.addCurve(to: tip, control1: a, control2: b)
        path.addCurve(to: CGPoint(x: 75, y: y), control1: c, control2: d)
        path.closeSubpath()
    }
}
