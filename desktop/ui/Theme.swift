import AppKit
import SwiftUI

// Adaptive color tokens matching the refined light/dark palette.
enum CampusTheme {
    static func bg(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: 0x0F141C) : Color(hex: 0xECEFF4)
    }
    static func panel(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: 0x171E29) : Color(hex: 0xFFFFFF)
    }
    static func side(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: 0x131A24) : Color(hex: 0xF6F8FB)
    }
    static func hover(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: 0xEAEFF7).opacity(0.06) : Color(hex: 0x18212F).opacity(0.05)
    }
    static func focusFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: 0x4C7BFF).opacity(0.16) : Color(hex: 0x2F5BEA).opacity(0.10)
    }
    static func ink(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: 0xEAEFF7) : Color(hex: 0x18212F)
    }
    static func muted(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: 0x8C98AC) : Color(hex: 0x6A7587)
    }
    static func line(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: 0x262F3E) : Color(hex: 0xDCE1E9)
    }
    static func accent(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: 0x4C7BFF) : Color(hex: 0x2F5BEA)
    }
    static func onAccent(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: 0x0B1020) : Color(hex: 0xFFFFFF)
    }
    static func primaryButton(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: 0xEEF1F6) : Color(hex: 0x18212F)
    }
    static func primaryButtonInk(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: 0x111824) : Color(hex: 0xFFFFFF)
    }
    static func warning(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: 0xF0A070) : Color(hex: 0xC2602D)
    }
    static func error(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: 0xF0836F) : Color(hex: 0xBE392B)
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        let r = Double((hex >> 16) & 0xFF) / 255
        let g = Double((hex >> 8) & 0xFF) / 255
        let b = Double(hex & 0xFF) / 255
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}

// Disable macOS system blue focus rings on all text inputs so mouse clicks
// never paint a focus outline; focused inputs get a subtle background tint instead.
extension NSTextField {
    open override var focusRingType: NSFocusRingType {
        get { .none }
        set { }
    }
}

struct DisableSystemFocusRing: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 14.0, *) {
            content.focusEffectDisabled()
        } else {
            content
        }
    }
}

struct NumericTextTransition: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 14.0, *) {
            content.contentTransition(.numericText())
        } else {
            content
        }
    }
}

extension View {
    func noFocusOutline() -> some View {
        modifier(DisableSystemFocusRing())
    }

    func smoothNumericText() -> some View {
        modifier(NumericTextTransition())
    }
}

struct PressSpringButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.96

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .animation(.spring(response: 0.24, dampingFraction: 0.72), value: configuration.isPressed)
    }
}

struct PillButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var scheme
    @State private var hovered = false
    var prominent: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(prominent ? CampusTheme.onAccent(scheme) : (hovered ? CampusTheme.accent(scheme) : CampusTheme.ink(scheme)))
            .padding(.horizontal, 15)
            .padding(.vertical, 7)
            .background(
                Capsule()
                    .fill(prominent ? CampusTheme.accent(scheme).opacity(hovered ? 0.9 : 1) : CampusTheme.panel(scheme))
            )
            .overlay(
                Capsule()
                    .strokeBorder(prominent ? CampusTheme.accent(scheme) : (hovered ? CampusTheme.accent(scheme) : CampusTheme.line(scheme)), lineWidth: 1)
            )
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.78), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.16), value: hovered)
            .onHover { hovered = $0 }
    }
}

struct SoftInputFieldStyle: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    let focused: Bool
    var cornerRadius: CGFloat = 12
    var height: CGFloat = 44

    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .font(.system(size: 14.5))
            .foregroundStyle(CampusTheme.ink(scheme))
            .padding(.horizontal, 16)
            .frame(height: height)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(focused ? CampusTheme.focusFill(scheme) : CampusTheme.side(scheme).opacity(scheme == .dark ? 0.75 : 0.6))
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(CampusTheme.line(scheme), lineWidth: 1)
            )
            .animation(.easeOut(duration: 0.16), value: focused)
    }
}
