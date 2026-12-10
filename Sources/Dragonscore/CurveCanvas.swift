import SwiftUI

struct CurveCanvas: View {
    var vertices: [Curve.Point]

    var body: some View {
        Canvas { context, size in
            guard vertices.count >= 2 else { return }
            let xs = vertices.map(\.x)
            let ys = vertices.map(\.y)
            guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else {
                return
            }
            let spanX = CGFloat(max(maxX - minX, 1))
            let spanY = CGFloat(max(maxY - minY, 1))
            let pad: CGFloat = 28
            let scale = min((size.width - pad * 2) / spanX, (size.height - pad * 2) / spanY)
            let originX = (size.width - spanX * scale) / 2
            let originY = (size.height - spanY * scale) / 2

            func convert(_ point: Curve.Point) -> CGPoint {
                CGPoint(
                    x: originX + CGFloat(point.x - minX) * scale,
                    y: originY + CGFloat(maxY - point.y) * scale
                )
            }

            var curve = Path()
            let start = convert(vertices[0])
            curve.move(to: start)
            for point in vertices.dropFirst() {
                curve.addLine(to: convert(point))
            }
            context.stroke(
                curve,
                with: .color(Theme.brass),
                style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round)
            )
            let radius: CGFloat = 4
            context.fill(
                Path(ellipseIn: CGRect(x: start.x - radius, y: start.y - radius, width: radius * 2, height: radius * 2)),
                with: .color(Theme.cream)
            )
        }
        .background(Theme.paper)
    }
}

struct RollNote: Equatable {
    var start: Double
    var end: Double
    var pitch: Int
    var channel: Int
}

struct RollCanvas: View {
    var notes: [RollNote]
    var playhead: Double
    var folded: Bool

    var body: some View {
        Canvas { context, size in
            guard !notes.isEmpty else { return }
            let pitches = notes.map(\.pitch)
            let low = (pitches.min() ?? 60) - 2
            let high = max((pitches.max() ?? 72) + 2, low + 12)
            let span = CGFloat(max(high - low, 1))
            var grid = Path()
            var pitch = low
            while pitch <= high {
                if pitch % 12 == 0 {
                    let y = size.height - (CGFloat(pitch - low) / span) * size.height
                    grid.move(to: CGPoint(x: 0, y: y))
                    grid.addLine(to: CGPoint(x: size.width, y: y))
                }
                pitch += 1
            }
            context.stroke(grid, with: .color(Theme.dim.opacity(0.35)), lineWidth: 1)

            let shown = notes.count > 12_000 ? stride(from: 0, to: notes.count, by: notes.count / 12_000).map { notes[$0] } : notes
            for note in shown {
                let y = size.height - (CGFloat(note.pitch - low) / span) * size.height
                let x0 = size.width * CGFloat(min(max(note.start, 0), 1))
                let x1 = size.width * CGFloat(min(max(note.end, note.start), 1))
                let width = max(2, x1 - x0)
                let height = max(3, size.height / span)
                let rect = CGRect(x: x0, y: y - height / 2, width: width, height: height)
                let odd = note.channel % 2 == 1
                let color = odd ? Theme.steel : (folded ? Theme.brass : Theme.cream)
                context.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(color.opacity(0.92)))
            }

            if playhead > 0, playhead < 1 {
                let x = size.width * playhead
                var head = Path()
                head.move(to: CGPoint(x: x, y: 4))
                head.addLine(to: CGPoint(x: x, y: size.height - 4))
                context.stroke(head, with: .color(Theme.cream.opacity(0.9)), lineWidth: 1)
            }
        }
        .background(Theme.paper)
    }
}
