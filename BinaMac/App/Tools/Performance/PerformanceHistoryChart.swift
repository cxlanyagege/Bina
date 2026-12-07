import SwiftUI

struct PerformanceHistoryChart: View {
    let samples: [PerformanceSample]
    let value: KeyPath<PerformanceSample, Double?>
    let tint: Color
    let gap: String?

    var body: some View {
        Canvas { context, size in
            drawGrid(in: context, size: size)
            drawCurve(in: context, size: size)
        }
        .background(tint.opacity(0.035))
        .overlay {
            Rectangle().strokeBorder(tint.opacity(0.24))
        }
        .overlay {
            if let gap {
                Text(gap)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(3)
                    .background(.background.opacity(0.85), in: .rect(cornerRadius: 4))
            }
        }
        .accessibilityHidden(true)
    }

    private func drawGrid(in context: GraphicsContext, size: CGSize) {
        let grid = Path { path in
            for division in 1...3 {
                let fraction = CGFloat(division) / 4
                path.move(to: CGPoint(x: 0, y: size.height * fraction))
                path.addLine(to: CGPoint(x: size.width, y: size.height * fraction))
                path.move(to: CGPoint(x: size.width * fraction, y: 0))
                path.addLine(to: CGPoint(x: size.width * fraction, y: size.height))
            }
        }
        context.stroke(grid, with: .color(tint.opacity(0.14)), lineWidth: 0.5)
    }

    private func drawCurve(in context: GraphicsContext, size: CGSize) {
        guard let end = samples.last?.time, size.width > 4, size.height > 4 else { return }
        let duration = PerformanceSample.historyDuration
        let start = end - duration
        let plot = CGRect(origin: .zero, size: size).insetBy(dx: 2, dy: 2)
        var line = Path()
        var fill = Path()
        var previous: (time: TimeInterval, point: CGPoint)?

        for sample in samples where sample.time >= start {
            guard let load = sample[keyPath: value] else {
                previous = nil
                continue
            }
            let point = CGPoint(
                x: plot.minX + (sample.time - start) / duration * plot.width, y: plot.maxY - load * plot.height)
            if let previous, sample.time - previous.time <= PerformanceSample.maximumInterval {
                line.move(to: previous.point)
                line.addLine(to: point)
                fill.move(to: CGPoint(x: previous.point.x, y: plot.maxY))
                fill.addLine(to: previous.point)
                fill.addLine(to: point)
                fill.addLine(to: CGPoint(x: point.x, y: plot.maxY))
                fill.closeSubpath()
            }
            previous = (sample.time, point)
        }

        context.fill(fill, with: .color(tint.opacity(0.12)))
        context.stroke(line, with: .color(tint), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
        if let previous, previous.time == end {
            let dot = CGRect(x: previous.point.x - 1.75, y: previous.point.y - 1.75, width: 3.5, height: 3.5)
            context.fill(Path(ellipseIn: dot), with: .color(tint))
        }
    }
}
