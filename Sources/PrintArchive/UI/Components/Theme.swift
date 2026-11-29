import SwiftUI
import AppKit

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: opacity)
    }
}

/// Neon-noir palette: sodium-vapour amber on wet-street black, with cyan
/// holographic readouts and a hot magenta for alarms.
enum Theme {
    static let void = Color(hex: 0x05070A)
    static let panel = Color(hex: 0x0A0F14)
    static let panelHi = Color(hex: 0x101921)
    static let line = Color(hex: 0x1E2B35)
    static let amber = Color(hex: 0xFF9F2E)
    static let amberDim = Color(hex: 0x7D5220)
    static let cyan = Color(hex: 0x3FE6EE)
    static let cyanDim = Color(hex: 0x1A5E63)
    static let magenta = Color(hex: 0xFF3B7A)
    static let text = Color(hex: 0xD3DEE4)
    static let textDim = Color(hex: 0x667A88)

    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }

    static func color(for status: PrintStatus) -> Color {
        switch status {
        case .unprinted: return textDim
        case .queued: return amber
        case .printed: return cyan
        case .failed: return magenta
        }
    }

    static func color(for result: PrintResult) -> Color {
        switch result {
        case .success: return cyan
        case .partial: return amber
        case .failed: return magenta
        case .cancelled: return textDim
        }
    }
}

// MARK: - Glow

struct GlowModifier: ViewModifier {
    @AppStorage("glowAmount") private var glowAmount = 1.0
    let color: Color
    let radius: CGFloat

    @ViewBuilder
    func body(content: Content) -> some View {
        if glowAmount <= 0.01 {
            content
        } else {
            content
                .shadow(color: color.opacity(0.75 * glowAmount), radius: radius * 0.4)
                .shadow(color: color.opacity(0.35 * glowAmount), radius: radius)
        }
    }
}

extension View {
    func glow(_ color: Color, radius: CGFloat = 6) -> some View {
        modifier(GlowModifier(color: color, radius: radius))
    }

    func hudLabel(_ color: Color = Theme.textDim, size: CGFloat = 9) -> some View {
        font(Theme.mono(size, .semibold)).tracking(1.6).foregroundStyle(color)
    }
}

// MARK: - Corner brackets

struct CornerBrackets: Shape {
    var length: CGFloat = 10

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let l = min(length, rect.width / 3, rect.height / 3)
        p.move(to: CGPoint(x: rect.minX, y: rect.minY + l)); p.addLine(to: CGPoint(x: rect.minX, y: rect.minY)); p.addLine(to: CGPoint(x: rect.minX + l, y: rect.minY))
        p.move(to: CGPoint(x: rect.maxX - l, y: rect.minY)); p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY)); p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + l))
        p.move(to: CGPoint(x: rect.maxX, y: rect.maxY - l)); p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY)); p.addLine(to: CGPoint(x: rect.maxX - l, y: rect.maxY))
        p.move(to: CGPoint(x: rect.minX + l, y: rect.maxY)); p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY)); p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - l))
        return p
    }
}

// MARK: - HUD panel

struct HUDPanel<Content: View>: View {
    let title: String
    var code: String? = nil
    var accent: Color = Theme.amber
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Rectangle().fill(accent).frame(width: 3, height: 10).glow(accent, radius: 4)
                Text(title).hudLabel(accent)
                Rectangle().fill(Theme.line).frame(height: 1)
                if let code { Text(code).hudLabel(Theme.textDim, size: 8) }
            }
            content()
        }
        .padding(12)
        .background(Theme.panelHi.opacity(0.55))
        .overlay(Rectangle().stroke(Theme.line, lineWidth: 1))
        .overlay(CornerBrackets(length: 9).stroke(accent.opacity(0.85), lineWidth: 1.5))
    }
}

// MARK: - Readout (label / value)

struct Readout: View {
    let label: String
    let value: String
    var color: Color = Theme.text

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).hudLabel(Theme.textDim, size: 8)
            Text(value).font(Theme.mono(12, .medium)).foregroundStyle(color).lineLimit(1).truncationMode(.middle)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Buttons

struct HUDButtonStyle: ButtonStyle {
    var color: Color = Theme.amber
    var filled = false

    func makeBody(configuration: Configuration) -> some View {
        HUDButtonBody(configuration: configuration, color: color, filled: filled)
    }

    private struct HUDButtonBody: View {
        let configuration: ButtonStyleConfiguration
        let color: Color
        let filled: Bool
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .font(Theme.mono(10, .bold))
                .tracking(1.2)
                .textCase(.uppercase)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .foregroundStyle(filled || hovering ? Theme.void : color)
                .background(Rectangle().fill(color.opacity(filled || hovering ? (configuration.isPressed ? 0.7 : 1) : 0.06)))
                .overlay(Rectangle().stroke(color.opacity(0.9), lineWidth: 1))
                .glow(color, radius: hovering ? 8 : 0)
                .opacity(isEnabled ? 1 : 0.35)
                .onHover { hovering = $0 && isEnabled }
                .animation(.easeOut(duration: 0.12), value: hovering)
        }
    }
}

struct IconButton: View {
    let symbol: String
    var color: Color = Theme.amber
    var help: String = ""
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 26, height: 22)
                .foregroundStyle(hovering ? Theme.void : color)
                .background(Rectangle().fill(color.opacity(hovering ? 1 : 0.07)))
                .overlay(Rectangle().stroke(color.opacity(0.6), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { hovering = $0 }
    }
}

// MARK: - Badges / chips

struct KindBadge: View {
    let kind: FileKind
    var body: some View {
        Text(kind.label)
            .font(Theme.mono(9, .bold))
            .tracking(1)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .foregroundStyle(Theme.cyan)
            .overlay(Rectangle().stroke(Theme.cyanDim, lineWidth: 1))
    }
}

struct StatusPill: View {
    let status: PrintStatus
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(Theme.color(for: status)).frame(width: 6, height: 6).glow(Theme.color(for: status), radius: 3)
            Text(status.label).font(Theme.mono(9, .semibold)).tracking(1).foregroundStyle(Theme.color(for: status))
        }
    }
}

struct TagChip: View {
    let tag: String
    var onRemove: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 4) {
            Text("#" + tag).font(Theme.mono(10, .medium))
            if let onRemove {
                Button(action: onRemove) { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)) }
                    .buttonStyle(.plain)
            }
        }
        .foregroundStyle(Theme.cyan)
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Theme.cyan.opacity(0.08))
        .overlay(Rectangle().stroke(Theme.cyanDim, lineWidth: 1))
    }
}

struct HUDTextField: View {
    let placeholder: String
    @Binding var text: String
    var symbol: String? = nil
    var onSubmit: () -> Void = {}
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            if let symbol {
                Image(systemName: symbol).font(.system(size: 11)).foregroundStyle(focused ? Theme.amber : Theme.textDim)
            }
            TextField("", text: $text, prompt: Text(placeholder).foregroundColor(Theme.textDim))
                .textFieldStyle(.plain)
                .font(Theme.mono(11))
                .foregroundStyle(Theme.text)
                .focused($focused)
                .onSubmit(onSubmit)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.textDim) }
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Theme.void.opacity(0.8))
        .overlay(Rectangle().stroke(focused ? Theme.amber : Theme.line, lineWidth: 1))
        .glow(Theme.amber, radius: focused ? 5 : 0)
    }
}

/// Simple flowing layout for tag chips.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 300
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x + size.width > width, x > 0 {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

// MARK: - CRT overlay

struct ScanlineOverlay: View {
    @AppStorage("scanlineAmount") private var amount = 0.5

    var body: some View {
        ZStack {
            Canvas { context, size in
                var y: CGFloat = 0
                while y < size.height {
                    context.fill(Path(CGRect(x: 0, y: y, width: size.width, height: 1)), with: .color(.black.opacity(0.22 * amount)))
                    y += 3
                }
            }
            RadialGradient(colors: [.clear, .black.opacity(0.45 * amount)], center: .center, startRadius: 380, endRadius: 1100)
        }
        .allowsHitTesting(false)
        .blendMode(.multiply)
    }
}

/// Sweeping radar/scan indicator used for idle and loading states.
struct ScanSweep: View {
    var label: String
    var color: Color = Theme.cyan

    var body: some View {
        TimelineView(.animation) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            VStack(spacing: 14) {
                ZStack {
                    ForEach(0..<3) { i in
                        Circle().stroke(color.opacity(0.18), lineWidth: 1).frame(width: CGFloat(40 + i * 40), height: CGFloat(40 + i * 40))
                    }
                    Rectangle().fill(color.opacity(0.15)).frame(width: 120, height: 1)
                    Rectangle().fill(color.opacity(0.15)).frame(width: 1, height: 120)
                    AngularGradient(colors: [color.opacity(0.55), .clear, .clear], center: .center)
                        .mask(Circle().frame(width: 120, height: 120))
                        .frame(width: 120, height: 120)
                        .rotationEffect(.radians(t * 1.6))
                }
                .frame(width: 130, height: 130)
                Text(label)
                    .hudLabel(color, size: 10)
                    .opacity(0.55 + 0.45 * abs(sin(t * 2)))
            }
        }
    }
}
