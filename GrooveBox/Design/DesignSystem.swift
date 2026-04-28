import SwiftUI

// MARK: - Glass card modifier

extension View {
    /// Liquid Glass card — wraps content in the macOS 26 glass material with a subtle specular border.
    func glassCard(cornerRadius: CGFloat = 16) -> some View {
        self
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [.white.opacity(0.25), .white.opacity(0.05)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.5
                    )
            )
    }

    /// Applies the macOS 26 Liquid Glass effect to a view.
    func liquidGlass(cornerRadius: CGFloat = 12) -> some View {
        self.glassEffect(in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    /// Staggers a view's appearance using offset + opacity.
    func staggeredAppearance(delay: Double) -> some View {
        self
            .transition(.opacity.combined(with: .move(edge: .bottom)))
            .animation(.spring(duration: 0.5, bounce: 0.3).delay(delay), value: true)
    }
}

// MARK: - Pipeline stage colors

extension PipelineStage {
    var accentColor: Color {
        switch self {
        case .record:  return Color(red: 1.0, green: 0.27, blue: 0.27)
        case .cleanup: return Color(red: 0.68, green: 0.42, blue: 0.98)
        case .split:   return Color(red: 0.25, green: 0.60, blue: 1.00)
        case .tag:     return Color(red: 0.30, green: 0.85, blue: 0.55)
        case .export:  return Color(red: 1.00, green: 0.62, blue: 0.18)
        }
    }
}

// MARK: - Typography helpers

extension Font {
    static let grooveTitle   = Font.system(size: 28, weight: .bold, design: .rounded)
    static let grooveSection = Font.system(size: 13, weight: .semibold, design: .rounded).uppercaseSmallCaps()
    static let grooveMono    = Font.system(size: 40, weight: .ultraLight, design: .monospaced)
}

// MARK: - Reusable section header

struct SectionHeader: View {
    let title: String

    var body: some View {
        Text(title.uppercased())
            .font(.grooveSection)
            .foregroundStyle(.secondary)
            .padding(.leading, 4)
    }
}

// MARK: - Animated pulsing dot (recording indicator)

struct PulsingDot: View {
    let color: Color
    @State private var scale: CGFloat = 1

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 10, height: 10)
            .scaleEffect(scale)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                    scale = 1.4
                }
            }
    }
}
