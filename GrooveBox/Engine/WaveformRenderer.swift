import SwiftUI

/// Real-time animated waveform view for the Record screen.
/// Draws a smooth, gradient-colored oscilloscope with a soft glow halo.
struct WaveformRenderer: View {
    let samples: [Float]
    let isActive: Bool          // true while recording (drives color saturation + amplitude scale)
    let accentColor: Color

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60)) { _ in
            Canvas(opaque: false, colorMode: .linear, rendersAsynchronously: true) { ctx, size in
                render(ctx: ctx, size: size)
            }
        }
        .accessibilityHidden(true)
    }

    // MARK: - Drawing

    private func render(ctx: GraphicsContext, size: CGSize) {
        guard samples.count > 1 else { return }

        let mid   = size.height / 2
        let ampScale: CGFloat = isActive ? 0.85 : 0.25
        let steps  = samples.count
        let xStep  = size.width / CGFloat(steps - 1)

        // Build the waveform path using Catmull-Rom–style smoothing (every 4th point)
        var path = waveformPath(size: size, mid: mid, ampScale: ampScale, xStep: xStep)

        // Layer 3 – wide blur halo
        ctx.drawLayer { layer in
            layer.stroke(
                path,
                with: glassGradient(size: size, opacity: 0.12),
                lineWidth: 18
            )
        }
        // Layer 2 – medium glow
        ctx.drawLayer { layer in
            layer.stroke(
                path,
                with: glassGradient(size: size, opacity: 0.30),
                lineWidth: 6
            )
        }
        // Layer 1 – sharp main line
        ctx.stroke(path, with: glassGradient(size: size, opacity: 1.0), lineWidth: 1.5)

        // Flat center hairline when idle
        if !isActive {
            var center = Path()
            center.move(to: CGPoint(x: 0, y: mid))
            center.addLine(to: CGPoint(x: size.width, y: mid))
            ctx.stroke(center, with: .color(.white.opacity(0.08)), lineWidth: 0.5)
        }
    }

    private func waveformPath(size: CGSize, mid: CGFloat, ampScale: CGFloat, xStep: CGFloat) -> Path {
        var path = Path()
        let stride = max(1, samples.count / 512)   // downsample for perf when buffer is large

        var points: [CGPoint] = []
        var i = 0
        while i < samples.count {
            let x = CGFloat(i) * xStep
            let y = mid - CGFloat(samples[i]) * mid * ampScale
            points.append(CGPoint(x: x, y: y))
            i += stride
        }

        guard let first = points.first else { return path }
        path.move(to: first)

        for k in 1..<points.count {
            let p0 = points[max(k - 2, 0)]
            let p1 = points[k - 1]
            let p2 = points[k]
            let p3 = points[min(k + 1, points.count - 1)]

            // Catmull-Rom → cubic Bezier conversion
            let cp1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
            let cp2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
            path.addCurve(to: p2, control1: cp1, control2: cp2)
        }
        return path
    }

    private func glassGradient(size: CGSize, opacity: Double) -> GraphicsContext.Shading {
        .linearGradient(
            Gradient(stops: [
                .init(color: accentColor.opacity(opacity * 0.6),  location: 0.00),
                .init(color: Color.pink.opacity(opacity * 0.85),  location: 0.30),
                .init(color: Color.purple.opacity(opacity),       location: 0.60),
                .init(color: Color.blue.opacity(opacity * 0.70),  location: 1.00),
            ]),
            startPoint: CGPoint(x: 0, y: size.height / 2),
            endPoint:   CGPoint(x: size.width, y: size.height / 2)
        )
    }
}

// MARK: - Preview

#Preview {
    WaveformRenderer(
        samples: (0..<512).map { i in sin(Float(i) / 20) * 0.6 },
        isActive: true,
        accentColor: .purple
    )
    .frame(width: 600, height: 160)
    .background(.black)
}
