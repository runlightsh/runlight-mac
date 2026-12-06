import SwiftUI

/// A small line of the period so far, over a faint line of the comparison period for context.
/// Today's line stops at now rather than stretching across the day, so where it ends says what
/// time it is, and a dot marks the latest point.
struct Sparkline: View {
    let values: [Double]
    var compare: [Double] = []
    /// How many points the whole period has; the line covers only the ones that have happened.
    var slots: Int = 0
    var tint: Color = Palette.series

    var body: some View {
        Canvas { context, size in
            let count = max(slots, values.count, compare.count)
            guard count > 1 else { return }
            let peak = max(values.max() ?? 0, compare.max() ?? 0, 1)
            let inset: CGFloat = 2
            func point(_ index: Int, _ value: Double) -> CGPoint {
                CGPoint(
                    x: inset + CGFloat(index) / CGFloat(count - 1) * (size.width - inset * 2),
                    y: size.height - inset - CGFloat(value / peak) * (size.height - inset * 2)
                )
            }

            if compare.count > 1 {
                let path = Self.smooth(compare.enumerated().map { point($0.offset, $0.element) })
                context.stroke(path, with: .color(.primary.opacity(0.16)), style: StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round))
            }

            guard values.count > 0 else { return }
            let points = values.enumerated().map { point($0.offset, $0.element) }
            if points.count > 1 {
                let line = Self.smooth(points)
                var area = line
                area.addLine(to: CGPoint(x: points.last!.x, y: size.height))
                area.addLine(to: CGPoint(x: points.first!.x, y: size.height))
                area.closeSubpath()
                context.fill(area, with: .linearGradient(
                    Gradient(colors: [tint.opacity(0.22), tint.opacity(0)]),
                    startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: 0, y: size.height)
                ))
                context.stroke(line, with: .color(tint), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            }
            let last = points.last!
            context.fill(Path(ellipseIn: CGRect(x: last.x - 2.25, y: last.y - 2.25, width: 4.5, height: 4.5)), with: .color(tint))
        }
        .accessibilityHidden(true)
    }

    /// A smooth curve through every point that never overshoots them (monotone cubic interpolation,
    /// as Fritsch and Carlson describe it), so a peak on the line is the real peak and the curve
    /// never dips below zero or above the highest value between two points.
    static func smooth(_ points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        guard points.count > 2 else {
            points.dropFirst().forEach { path.addLine(to: $0) }
            return path
        }
        let n = points.count
        var slopes = (0..<n - 1).map { i -> CGFloat in
            let dx = points[i + 1].x - points[i].x
            return dx == 0 ? 0 : (points[i + 1].y - points[i].y) / dx
        }
        var tangents = [CGFloat](repeating: 0, count: n)
        tangents[0] = slopes[0]
        tangents[n - 1] = slopes[n - 2]
        for i in 1..<n - 1 {
            tangents[i] = slopes[i - 1] * slopes[i] <= 0 ? 0 : (slopes[i - 1] + slopes[i]) / 2
        }
        for i in 0..<n - 1 {
            if slopes[i] == 0 {
                tangents[i] = 0
                tangents[i + 1] = 0
                continue
            }
            let a = tangents[i] / slopes[i]
            let b = tangents[i + 1] / slopes[i]
            let length = a * a + b * b
            if length > 9 {
                let scale = 3 / length.squareRoot()
                tangents[i] = scale * a * slopes[i]
                tangents[i + 1] = scale * b * slopes[i]
            }
        }
        slopes.removeAll()
        for i in 0..<n - 1 {
            let third = (points[i + 1].x - points[i].x) / 3
            path.addCurve(
                to: points[i + 1],
                control1: CGPoint(x: points[i].x + third, y: points[i].y + tangents[i] * third),
                control2: CGPoint(x: points[i + 1].x - third, y: points[i + 1].y - tangents[i + 1] * third)
            )
        }
        return path
    }
}
