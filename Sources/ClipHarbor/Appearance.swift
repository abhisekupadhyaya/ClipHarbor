import AppKit
import SwiftUI

enum HarborAppearance: String, CaseIterable {
    case system, light, dark, oled

    var title: String { self == .oled ? "OLED" : rawValue.capitalized }

    var native: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark, .oled: return NSAppearance(named: .darkAqua)
        }
    }
}

struct HarborPalette {
    let canvas: Color
    let rail: Color
    let surface: Color
    let well: Color
    let line: Color
    let secondary: Color
    let accent: Color
    let selection: Color
    let dark: Bool

    init(_ mode: HarborAppearance, scheme: ColorScheme) {
        let oled = mode == .oled
        dark = oled || mode == .dark || (mode == .system && scheme == .dark)
        if dark {
            canvas = oled ? .black : Color(hex: 0x15171e)
            rail = oled ? .black : Color(hex: 0x1b1e27)
            surface = oled ? Color(hex: 0x08090b) : Color(hex: 0x222631)
            well = oled ? Color(hex: 0x121317) : Color(hex: 0x2b303c)
            line = Color(hex: oled ? 0x292b30 : 0x373d49)
            secondary = Color(hex: 0xa7aebb)
            accent = Color(hex: 0x69baff)
            selection = Color(hex: oled ? 0x061d32 : 0x193851)
        } else {
            canvas = Color(hex: 0xf8f9fc)
            rail = Color(hex: 0xeff2f7)
            surface = .white
            well = Color(hex: 0xebeff6)
            line = Color(hex: 0xdde2eb)
            secondary = Color(hex: 0x626c7e)
            accent = Color(hex: 0x0866ce)
            selection = Color(hex: 0xe1efff)
        }
    }
}

extension Color {
    init(hex: Int) {
        self.init(red: Double((hex >> 16) & 255) / 255,
                  green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

private struct PaletteKey: EnvironmentKey {
    static let defaultValue = HarborPalette(.light, scheme: .light)
}

extension EnvironmentValues {
    var harbor: HarborPalette {
        get { self[PaletteKey.self] }
        set { self[PaletteKey.self] = newValue }
    }
}

private struct HarborTheme: ViewModifier {
    @ObservedObject var app: AppCoordinator
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let palette = HarborPalette(app.appearance, scheme: scheme)
        content.environment(\.harbor, palette).tint(Color(hex: 0x0874e8))
    }
}

extension View {
    func harborTheme(_ app: AppCoordinator) -> some View {
        modifier(HarborTheme(app: app))
    }
}

struct ClipStack: View {
    var body: some View {
        ZStack {
            sheet("link", colors: [0x36d2c4, 0x048c9a])
                .rotationEffect(.degrees(-17)).offset(x: -37, y: 4)
            sheet("photo.fill", colors: [0xb997ff, 0x7846ef])
                .rotationEffect(.degrees(17)).offset(x: 37, y: 4)
            HarborMark().frame(width: 65, height: 65)
                .shadow(color: .black.opacity(0.2), radius: 7, y: 5)
        }
        .frame(width: 156, height: 88)
        .accessibilityHidden(true)
    }

    private func sheet(_ symbol: String, colors: [Int]) -> some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        return Image(systemName: symbol)
            .font(.system(size: 18, weight: .medium))
            .foregroundStyle(.white)
            .frame(width: 51, height: 55)
            .background(LinearGradient(colors: colors.map { Color(hex: $0) }, startPoint: .topLeading,
                                       endPoint: .bottomTrailing), in: shape)
            .overlay(shape.strokeBorder(.white.opacity(0.28)))
            .shadow(color: .black.opacity(0.15), radius: 5, y: 3)
    }
}

struct HarborPanel: ViewModifier {
    @Environment(\.harbor) private var palette
    var radius: CGFloat = 22

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(palette.canvas)
            .clipShape(shape)
            .overlay(shape.strokeBorder(palette.dark ? Color.white.opacity(0.19) : Color.black.opacity(0.14)))
    }
}

struct HarborButtonStyle: ButtonStyle {
    @Environment(\.harbor) private var palette
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        let shape = Capsule()
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(prominent ? Color.white : Color.primary)
            .padding(.horizontal, 12).frame(height: 29)
            .background(prominent ? Color(hex: 0x0874e8) : (hovering ? palette.well : palette.surface), in: shape)
            .overlay(shape.strokeBorder(prominent ? .white.opacity(0.14) : palette.line))
            .contentShape(shape)
            .opacity(enabled ? (pressed ? 0.72 : 1) : 0.45)
            .onHover { hovering = $0 }
    }
}

struct HarborIconButton: View {
    @Environment(\.harbor) private var palette
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false
    let symbol: String
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(hovering ? Color.primary : palette.secondary)
                .frame(width: 28, height: 28)
                .background(hovering ? palette.well : .clear, in: Circle())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .opacity(enabled ? 1 : 0.38)
        .help(title)
        .accessibilityLabel(title)
    }
}

struct HarborToast: View {
    let message: String

    var body: some View {
        HStack(spacing: 12) {
            HarborMark().frame(width: 32, height: 32)
            Text(message).font(.system(size: 13, weight: .medium)).frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(HarborPanel(radius: 17))
    }
}
