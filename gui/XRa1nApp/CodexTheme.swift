import SwiftUI
import AppKit

// Select the SwiftUI property wrapper even on SDKs that also export a State
// macro. The macOS 14 app can then build without a compiler plugin process.
typealias ViewState<Value> = SwiftUI.State<Value>

enum XR {
    static let canvas = Color(rgb: 0x111315)
    static let panel = Color(rgb: 0x1B1E21)
    static let raised = Color(rgb: 0x262A2E)
    static let terminal = Color(rgb: 0x0C0E10)
    static let text = Color(rgb: 0xF3F5F7)
    static let secondary = Color(rgb: 0xAFB6BE)
    static let muted = Color(rgb: 0x9099A3)
    static let line = Color.white.opacity(0.095)
    static let mint = Color(rgb: 0x65EAC4)
    static let cyan = Color(rgb: 0x73D5ED)
    static let amber = Color(rgb: 0xF7C078)
    static let red = Color(rgb: 0xFF8889)
    static let ink = Color(rgb: 0x08281F)

    static func sans(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight)
    }

    static func mono(_ size: CGFloat = 12, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }

    static let hover = Animation.easeOut(duration: 0.15)
    static let spring = Animation.snappy(duration: 0.28)
}

extension Color {
    init(rgb: UInt32) {
        self.init(.sRGB, red: Double(rgb >> 16 & 255) / 255,
                  green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255)
    }
}

struct Hairline: View {
    var body: some View {
        Rectangle().fill(XR.line).frame(height: 1).accessibilityHidden(true)
    }
}

struct VerticalRule: View {
    var body: some View {
        Rectangle().fill(XR.line).frame(width: 1, height: 16).accessibilityHidden(true)
    }
}

private struct Panel: ViewModifier {
    let radius: CGFloat
    @ViewState private var hovered = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background {
                shape.fill(XR.panel)
                shape.fill(.white.opacity(hovered ? 0.025 : 0))
            }
            .overlay {
                shape.strokeBorder(.linearGradient(
                    colors: [.white.opacity(hovered ? 0.21 : 0.13), .white.opacity(hovered ? 0.12 : 0.065)],
                    startPoint: .top, endPoint: .bottom
                ))
                .allowsHitTesting(false)
            }
            .contentShape(shape)
            .onHover { hovered = $0 }
            .animation(XR.hover, value: hovered)
    }
}

extension View {
    func panel(radius: CGFloat = 14) -> some View {
        modifier(Panel(radius: radius))
    }
}

struct ControlStyle: ButtonStyle {
    enum Kind { case primary, secondary, quiet, destructive, accent, tile, tab }
    let kind: Kind
    let compact: Bool
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var hovering = false

    init(_ kind: Kind = .secondary, compact: Bool = false) {
        self.kind = kind
        self.compact = compact
    }

    private var hovered: Bool { hovering && enabled }
    private var radius: CGFloat { kind == .tile ? 14 : compact ? 7 : 9 }

    private var fill: Color {
        switch kind {
        case .primary: XR.mint
        case .secondary: XR.raised
        case .destructive: XR.red.opacity(0.12)
        case .accent: XR.mint.opacity(0.10)
        case .tile: XR.panel
        case .quiet, .tab: .clear
        }
    }

    private var foreground: Color {
        switch kind {
        case .primary: XR.ink
        case .destructive: XR.red
        case .accent: XR.mint
        case .secondary, .tile: XR.text
        case .quiet, .tab: hovered ? XR.text : XR.secondary
        }
    }

    private var border: Color {
        switch kind {
        case .primary: .white.opacity(0.26)
        case .destructive: XR.red.opacity(hovered ? 0.52 : 0.25)
        case .accent: XR.mint.opacity(hovered ? 0.45 : 0.21)
        case .quiet, .tab: .clear
        case .tile, .secondary: .white.opacity(hovered ? 0.24 : 0.12)
        }
    }

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let pressed = configuration.isPressed && enabled
        let custom = kind == .tile || kind == .tab
        configuration.label
            .font(XR.sans(compact ? 12 : 13, .semibold))
            .foregroundStyle(foreground)
            .lineLimit(custom ? nil : 1)
            .padding(.horizontal, custom ? 0 : kind == .quiet ? 7 : compact ? 11 : 15)
            .frame(minHeight: custom ? 0 : compact ? 29 : 36)
            .background {
                shape.fill(fill)
                if kind != .quiet && kind != .tab {
                    shape.fill(.linearGradient(
                        colors: [.white.opacity(kind == .primary ? 0.13 : 0.023),
                                 .black.opacity(kind == .primary ? 0.065 : 0.025)],
                        startPoint: .top, endPoint: .bottom
                    ))
                }
                shape.fill(pressed ? .black.opacity(0.16) : .white.opacity(hovered ? 0.075 : 0))
                shape.strokeBorder(.linearGradient(colors: [border, border.opacity(0.57)],
                                                  startPoint: .top, endPoint: .bottom))
            }
            .contentShape(shape)
            .opacity(enabled || kind == .tile ? 1 : 0.48)
            .scaleEffect(pressed && !reduceMotion ? (kind == .tile ? 0.991 : 0.975) : 1)
            .onHover { hovering = $0 }
            .animation(XR.hover, value: hovered)
            .animation(.easeOut(duration: 0.10), value: pressed)
    }
}

struct SymbolButton: View {
    let title: String
    let icon: String
    let action: () -> Void

    init(_ title: String, icon: String, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(XR.sans(14, .medium))
                .frame(width: 16, height: 16)
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(ControlStyle(.quiet, compact: true))
        .accessibilityLabel(title)
        .help(title)
    }
}

struct OptionSwitch: View {
    let label: String
    @Binding var isOn: Bool
    @ViewState private var hovered = false

    var body: some View {
        Toggle(isOn: $isOn) {
            Text(label).font(XR.sans(12, .medium))
                .foregroundStyle(hovered || isOn ? XR.text : XR.secondary)
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .tint(XR.mint)
        .fixedSize()
        .onHover { hovered = $0 }
        .animation(XR.hover, value: hovered)
    }
}

struct LanguageSwitcher: View {
    @Binding var language: AppLanguage

    var body: some View {
        HStack(spacing: 2) {
            ForEach([AppLanguage.en, .ru]) { option in
                let selected = option == language
                let name = language[option == .en ? .english : .russian]
                Button { language = option } label: {
                    Text(option.rawValue.uppercased())
                        .font(XR.mono(11, .semibold))
                        .foregroundStyle(selected ? XR.mint : XR.secondary)
                        .frame(width: 30, height: 23)
                        .background(selected ? XR.mint.opacity(0.13) : .clear, in: RoundedRectangle(cornerRadius: 5))
                        .contentShape(Rectangle())
                }
                .buttonStyle(ControlStyle(.tab))
                .accessibilityLabel(name)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .help(name)
            }
        }
        .padding(3)
        .background(.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(XR.line))
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(language[.language])
    }
}

struct StatusLight: View {
    let color: Color
    var active = true
    var pulsing = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var pulse = false

    var body: some View {
        ZStack {
            if active && pulsing && !reduceMotion {
                Circle().stroke(color.opacity(pulse ? 0 : 0.65), lineWidth: 1)
                    .frame(width: 8, height: 8)
                    .scaleEffect(pulse ? 2.25 : 1)
                    .onAppear {
                        pulse = false
                        withAnimation(.easeOut(duration: 1.9).repeatForever(autoreverses: false)) {
                            pulse = true
                        }
                    }
            } else if active {
                Circle().stroke(color.opacity(0.32), lineWidth: 1)
                    .frame(width: 12, height: 12)
            }
            Circle().fill(color).frame(width: 7, height: 7)
                .shadow(color: color.opacity(active ? 0.72 : 0), radius: 4)
        }
        .frame(width: 14, height: 14)
        .accessibilityHidden(true)
    }
}

struct DeviceBadge: View {
    let mode: DeviceMode
    let language: AppLanguage

    var body: some View {
        HStack(spacing: 6) {
            StatusLight(color: mode.badgeColor, active: mode != .disconnected, pulsing: false)
            Text(language[mode.badgeText])
                .font(XR.sans(12, .medium))
                .foregroundStyle(mode == .disconnected ? XR.secondary : mode.badgeColor)
                .lineLimit(1)
                .accessibilityLabel(language[mode.title])
        }
        .fixedSize()
    }
}

// The split diagonal is also used by the standalone Core Graphics icon generator.
struct Ra1nMark: View {
    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            func facet(_ points: [(CGFloat, CGFloat)], _ colors: [Color]) {
                var path = Path()
                path.addLines(points.map { CGPoint(x: $0.0 * w, y: $0.1 * h) })
                path.closeSubpath()
                context.fill(path, with: .linearGradient(Gradient(colors: colors),
                             startPoint: .zero, endPoint: CGPoint(x: w * 0.7, y: h)))
            }
            facet([(0.03,0.06), (0.32,0.06), (0.45,0.26), (0.305,0.46)],
                  [.white, XR.cyan, XR.mint])
            facet([(0.55,0.74), (0.695,0.54), (0.97,0.94), (0.68,0.94)],
                  [XR.mint, Color(rgb: 0x208883), Color(rgb: 0x88EEEF)])
            facet([(0.01,0.94), (0.68,0.06), (0.99,0.06), (0.32,0.94)],
                  [Color(rgb: 0xD6FFF7), XR.mint, Color(rgb: 0x20CDB4)])
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

// MARK: - Shared hardware illustration

struct InstrumentField: View {
    let tint: Color

    var body: some View {
        ZStack {
            RadialGradient(colors: [tint.opacity(0.18), tint.opacity(0.06), .clear],
                           center: .center, startRadius: 16, endRadius: 218)
            Canvas { context, size in
                let center = CGPoint(x: size.width / 2, y: size.height / 2)
                let radius = min(size.width * 0.39, size.height * 0.46)
                context.translateBy(x: center.x, y: center.y)
                let rows = Int(ceil(center.y / 14)), columns = Int(ceil(center.x / 14))
                var grid = Path()
                for x in -columns...columns {
                    for y in -rows...rows {
                        grid.addEllipse(in: CGRect(x: CGFloat(x) * 14 - 0.75, y: CGFloat(y) * 14 - 0.75,
                                                   width: 1.5, height: 1.5))
                    }
                }
                context.fill(grid, with: .color(tint.opacity(0.16)))

                for scale in [0.82, 1, 1.32] {
                    let r = radius * CGFloat(scale)
                    let ring = Path(ellipseIn: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r))
                    context.stroke(ring, with: .color(tint.opacity(scale == 1 ? 0.21 : 0.105)), lineWidth: 0.75)
                }
                for n in 0..<72 {
                    let major = n.isMultiple(of: 9)
                    var mark = Path()
                    mark.move(to: CGPoint(x: radius + 3, y: 0))
                    mark.addLine(to: CGPoint(x: radius + (major ? 10 : 5), y: 0))
                    context.stroke(mark, with: .color(tint.opacity(major ? 0.56 : 0.23)), lineWidth: 1)
                    context.rotate(by: .degrees(5))
                }
            }
            .mask(RadialGradient(colors: [.white, .white.opacity(0.95), .clear],
                                 center: .center, startRadius: 64, endRadius: 234))
        }
        .drawingGroup()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A 100 × 200 drawing in device space. The screen content and the physical
/// switches share the same coordinates on the dashboard and in the timer.
struct XRPhone<Display: View>: View {
    let height: CGFloat
    let tint: Color
    var sidePressed = false
    var volumePressed = false
    @ViewBuilder let display: () -> Display

    private var scale: CGFloat { height / 200 }

    var body: some View {
        ZStack {
            Canvas { context, _ in
                context.scaleBy(x: scale, y: scale)
                drawEnclosure(in: &context)
            }
            .shadow(color: .black.opacity(0.48), radius: 11, y: 7)
            display()
                .frame(width: 84 * scale, height: 155 * scale)
            if volumePressed {
                buttonCue(left: true, centerY: 83)
            }
            if sidePressed {
                buttonCue(left: false, centerY: 66)
            }
        }
        .frame(width: height / 2, height: height)
    }

    private func buttonCue(left: Bool, centerY: CGFloat) -> some View {
        HardwareCue(left: left, tint: tint, scale: scale)
            .offset(x: (left ? -1 : 1) * 50 * scale, y: (centerY - 100) * scale)
    }

    private func drawEnclosure(in context: inout GraphicsContext) {
        func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> Path {
            Path(roundedRect: CGRect(x: x, y: y, width: w, height: h),
                 cornerRadius: r, style: .continuous)
        }
        func metal(_ colors: [UInt32], from a: CGPoint, to b: CGPoint) -> GraphicsContext.Shading {
            .linearGradient(Gradient(colors: colors.map { Color(rgb: $0) }), startPoint: a, endPoint: b)
        }
        let edge = metal([0x626C74, 0xD6DDE0, 0x71777C, 0x272D31, 0x9CA7AC, 0x4F595E, 0xBAC3C9],
                         from: CGPoint(x: 0, y: 4), to: CGPoint(x: 75, y: 196))
        let steel = metal([0xDCE2E6, 0x677278, 0xB9C1C7], from: .zero, to: CGPoint(x: 1, y: 90))
        for (x, y, h) in [(0, 32, 9), (0, 50, 20), (0, 73, 20), (96, 51, 30)] {
            context.fill(rect(CGFloat(x), CGFloat(y), 4, CGFloat(h), 1.3), with: steel)
        }
        context.fill(rect(1.7, 0, 96.6, 200, 21), with: edge)
        context.fill(rect(3.2, 1.5, 93.6, 197, 19.8), with: .color(Color(rgb: 0x07090B)))
        context.stroke(rect(4, 2.4, 92, 195.2, 19.2), with: .color(.white.opacity(0.15)), lineWidth: 0.7)

        let glass = rect(7.1, 5.6, 85.8, 188.8, 16)
        context.fill(glass, with: metal([0x212B30, 0x101619, 0x090D10, 0x101519],
                                        from: .zero, to: CGPoint(x: 72, y: 186)))
        context.fill(glass, with: .radialGradient(Gradient(colors: [tint.opacity(0.105), .clear]),
                                                  center: CGPoint(x: 50, y: 98), startRadius: 2, endRadius: 68))
        var reflection = Path()
        reflection.addLines([.zero, CGPoint(x: 100, y: 0), CGPoint(x: 100, y: 40), CGPoint(x: 0, y: 153)])
        reflection.closeSubpath()
        context.drawLayer { layer in
            layer.clip(to: glass)
            layer.fill(reflection, with: .linearGradient(Gradient(colors: [.white.opacity(0.09), .clear]),
                                                        startPoint: .zero, endPoint: CGPoint(x: 53, y: 105)))
        }
        var notch = Path()
        notch.move(to: CGPoint(x: 23, y: 5.4))
        notch.addCurve(to: CGPoint(x: 33, y: 14.5), control1: CGPoint(x: 28, y: 5.4),
                       control2: CGPoint(x: 24, y: 14.5))
        notch.addLine(to: CGPoint(x: 67, y: 14.5))
        notch.addCurve(to: CGPoint(x: 77, y: 5.4), control1: CGPoint(x: 76, y: 14.5),
                       control2: CGPoint(x: 72, y: 5.4))
        notch.closeSubpath()
        context.fill(notch, with: .color(Color(rgb: 0x07090B)))
        context.fill(rect(42, 8.3, 16, 1.9, 0.95), with: .color(.white.opacity(0.20)))
        context.fill(rect(61, 7.5, 3.4, 3.4, 1.7), with: .color(Color(rgb: 0x273440)))
        context.fill(rect(62, 8, 1.4, 1.4, 0.7), with: .color(XR.cyan.opacity(0.34)))
        context.fill(rect(34, 188.7, 32, 1.8, 0.9), with: .color(.white.opacity(0.40)))
    }
}

private struct HardwareCue: View {
    let left: Bool
    let tint: Color
    let scale: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var approach = false

    var body: some View {
        ZStack {
            Capsule()
                .fill(tint)
                .frame(width: 4.5 * scale, height: (left ? 20 : 30) * scale)
                .shadow(color: tint, radius: 6)
            Image(systemName: left ? "arrow.right" : "arrow.left")
                .font(XR.sans(16 * scale, .bold))
                .foregroundStyle(tint)
                .offset(x: (left ? -1 : 1) * (approach ? 15 : 21) * scale)
        }
        .onAppear {
            if !reduceMotion {
                withAnimation(.easeInOut(duration: 0.65).repeatForever(autoreverses: true)) {
                    approach = true
                }
            }
        }
    }
}

