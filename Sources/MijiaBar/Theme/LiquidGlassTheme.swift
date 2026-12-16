import AppKit
import SwiftUI

enum GlassPalette {
    static func primaryText(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 240 / 255, green: 240 / 255, blue: 242 / 255) // #F0F0F2
            : Color(red: 29 / 255, green: 29 / 255, blue: 31 / 255)   // #1D1D1F
    }

    static func secondaryText(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 155 / 255, green: 161 / 255, blue: 166 / 255) // #9BA1A6
            : Color(red: 110 / 255, green: 110 / 255, blue: 115 / 255) // #6E6E73
    }

    static func accent(_ scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 10 / 255, green: 132 / 255, blue: 255 / 255) // #0A84FF
            : Color(red: 0 / 255, green: 113 / 255, blue: 227 / 255)   // #0071E3
    }

    static func frostedCardFill(_ scheme: ColorScheme, active: Bool = false) -> Color {
        if scheme == .dark {
            return Color(red: 34 / 255, green: 34 / 255, blue: 42 / 255)
                .opacity(active ? 0.84 : 0.66)
        }
        return Color.white.opacity(active ? 0.88 : 0.72)
    }

    static func clearGlassFill(_ scheme: ColorScheme, hovered: Bool = false) -> Color {
        if scheme == .dark {
            return Color.white.opacity(hovered ? 0.16 : 0.09)
        }
        return Color.white.opacity(hovered ? 0.44 : 0.24)
    }

    static func dividerColor(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06)
    }

    static let statusOnline = Color(red: 52 / 255, green: 199 / 255, blue: 89 / 255)   // #34C759
    static let statusOffline = Color(red: 142 / 255, green: 142 / 255, blue: 147 / 255) // #8E8E93
    static let statusWarning = Color(red: 255 / 255, green: 159 / 255, blue: 10 / 255)  // #FF9F0A
    static let statusError = Color(red: 255 / 255, green: 69 / 255, blue: 58 / 255)

    /// Traffic-light color scale for quota utilization: <60% green, 60–85% amber, >=85% red.
    static func usageColor(for percent: Double) -> Color {
        if percent >= 85 { return statusError }
        if percent >= 60 { return statusWarning }
        return statusOnline
    }
}

struct VisualEffectBackdrop: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        view.isEmphasized = true
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}

struct GlassPanelModifier: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    var cornerRadius: CGFloat = 20

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background {
                ZStack {
                    VisualEffectBackdrop(material: .hudWindow, blendingMode: .behindWindow)
                    shape.fill(
                        scheme == .dark
                            ? Color(red: 22 / 255, green: 22 / 255, blue: 28 / 255).opacity(0.46)
                            : Color.white.opacity(0.34)
                    )
                }
                .clipShape(shape)
            }
            .overlay {
                // Inner specular rim
                shape
                    .strokeBorder(
                        LinearGradient(
                            colors: scheme == .dark
                                ? [Color.white.opacity(0.28), Color.white.opacity(0.06), Color.white.opacity(0.14)]
                                : [Color.white.opacity(0.95), Color.white.opacity(0.22), Color.white.opacity(0.55)],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
            }
            .overlay {
                // Outer hairline rim
                shape
                    .strokeBorder(
                        scheme == .dark ? Color.black.opacity(0.40) : Color.black.opacity(0.10),
                        lineWidth: 0.5
                    )
            }
            .clipShape(shape)
    }
}

struct FrostedCardModifier: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    var cornerRadius: CGFloat = 16
    var active: Bool = false
    var hovered: Bool = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background {
                shape.fill(GlassPalette.frostedCardFill(scheme, active: active || hovered))
            }
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        colors: scheme == .dark
                            ? [
                                Color.white.opacity(active ? 0.24 : 0.18),
                                Color.white.opacity(0.05)
                            ]
                            : [
                                Color.white.opacity(0.95),
                                Color.white.opacity(0.42)
                            ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 1
                )
            }
            .shadow(
                color: Color.black.opacity(scheme == .dark ? 0.20 : 0.06),
                radius: active ? 14 : 10,
                x: 0,
                y: active ? 6 : 4
            )
    }
}

struct GlassSegmentedTrackModifier: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    var cornerRadius: CGFloat = 99

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .padding(3)
            .background {
                shape.fill(
                    scheme == .dark
                        ? Color.black.opacity(0.24)
                        : Color.black.opacity(0.06)
                )
            }
            .overlay {
                shape.strokeBorder(
                    scheme == .dark ? Color.white.opacity(0.08) : Color.white.opacity(0.55),
                    lineWidth: 0.8
                )
            }
    }
}

struct GlassIconButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var scheme
    var size: CGFloat = 28
    var highlighted: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(width: size, height: size)
            .background(
                highlighted
                    ? GlassPalette.accent(scheme)
                    : GlassPalette.clearGlassFill(scheme, hovered: configuration.isPressed)
            )
            .clipShape(Circle())
            .overlay {
                Circle().strokeBorder(
                    Color.white.opacity(highlighted ? 0.35 : (scheme == .dark ? 0.14 : 0.65)),
                    lineWidth: 0.8
                )
            }
            .scaleEffect(configuration.isPressed ? 0.94 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct ControlCenterSlider: View {
    @Environment(\.colorScheme) private var scheme
    let title: String
    let value: Double
    let range: ClosedRange<Double>
    let step: Double
    let unit: String
    let onCommit: (Double) -> Void

    @State private var draftValue: Double = 0
    @State private var isDragging = false

    private var displayedValue: Double {
        isDragging ? draftValue : value
    }

    private var progress: CGFloat {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return 0 }
        let clamped = min(range.upperBound, max(range.lowerBound, displayedValue))
        return CGFloat((clamped - range.lowerBound) / span)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(GlassPalette.primaryText(scheme))
                Spacer()
                Text("\(Int(displayedValue.rounded()))\(unit)")
                    .font(.system(size: 13, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(GlassPalette.secondaryText(scheme))
            }

            GeometryReader { geo in
                let trackWidth = max(1, geo.size.width)
                let fillWidth = max(28, trackWidth * progress)

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(
                            scheme == .dark
                                ? Color.white.opacity(0.10)
                                : Color.black.opacity(0.08)
                        )

                    Capsule()
                        .fill(GlassPalette.accent(scheme))
                        .frame(width: progress == 0 ? 0 : min(trackWidth, fillWidth))

                    Capsule()
                        .strokeBorder(
                            Color.white.opacity(scheme == .dark ? 0.14 : 0.65),
                            lineWidth: 0.8
                        )
                }
                .frame(height: 28)
                .clipShape(Capsule())
                .contentShape(Capsule())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { gesture in
                            isDragging = true
                            let ratio = min(1, max(0, gesture.location.x / trackWidth))
                            let raw = range.lowerBound + Double(ratio) * (range.upperBound - range.lowerBound)
                            let stepped = (raw / step).rounded() * step
                            draftValue = min(range.upperBound, max(range.lowerBound, stepped))
                        }
                        .onEnded { _ in
                            let committed = draftValue
                            isDragging = false
                            onCommit(committed)
                        }
                )
            }
            .frame(height: 28)
        }
    }
}

extension View {
    func liquidGlassPanel(cornerRadius: CGFloat = 20) -> some View {
        modifier(GlassPanelModifier(cornerRadius: cornerRadius))
    }

    func frostedGlassCard(cornerRadius: CGFloat = 16, active: Bool = false, hovered: Bool = false) -> some View {
        modifier(FrostedCardModifier(cornerRadius: cornerRadius, active: active, hovered: hovered))
    }

    func glassSegmentedTrack(cornerRadius: CGFloat = 99) -> some View {
        modifier(GlassSegmentedTrackModifier(cornerRadius: cornerRadius))
    }
}
