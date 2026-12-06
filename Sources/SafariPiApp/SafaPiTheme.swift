import AppKit
import SafariPiCore
import SwiftUI

/// Calm, Zotero-Pi-inspired light/dark palette with soft pale-blue chat surfaces.
enum SafaPiTheme {
    private static func dynamic(
        light: (CGFloat, CGFloat, CGFloat),
        dark: (CGFloat, CGFloat, CGFloat),
        highContrastLight: (CGFloat, CGFloat, CGFloat)? = nil,
        highContrastDark: (CGFloat, CGFloat, CGFloat)? = nil
    ) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [
                .accessibilityHighContrastDarkAqua,
                .accessibilityHighContrastAqua,
                .darkAqua,
                .aqua,
            ])
            let isDark = match == .darkAqua || match == .accessibilityHighContrastDarkAqua
            let isHighContrast = match == .accessibilityHighContrastDarkAqua
                || match == .accessibilityHighContrastAqua
                || NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            let c: (CGFloat, CGFloat, CGFloat)
            if isDark {
                c = (isHighContrast ? highContrastDark : nil) ?? dark
            } else {
                c = (isHighContrast ? highContrastLight : nil) ?? light
            }
            return NSColor(srgbRed: c.0 / 255, green: c.1 / 255, blue: c.2 / 255, alpha: 1)
        })
    }

    static let paper = dynamic(light: (247, 248, 250), dark: (37, 37, 38))
    static let surface = dynamic(light: (255, 255, 255), dark: (48, 49, 50), highContrastDark: (42, 43, 45))
    static let assistantCard = dynamic(light: (243, 247, 253), dark: (43, 49, 60))
    static let assistantBorder = dynamic(light: (212, 224, 238), dark: (67, 77, 94), highContrastLight: (146, 166, 192), highContrastDark: (116, 130, 152))
    static let userCard = dynamic(light: (229, 239, 252), dark: (51, 64, 85))
    static let userBorder = dynamic(light: (199, 216, 238), dark: (75, 92, 118), highContrastLight: (130, 156, 192), highContrastDark: (126, 146, 178))
    static let tint = dynamic(light: (237, 241, 247), dark: (53, 58, 67))
    static let line = dynamic(light: (214, 216, 220), dark: (80, 82, 88), highContrastLight: (150, 154, 162), highContrastDark: (132, 136, 145))
    static let accent = dynamic(light: (47, 94, 168), dark: (165, 197, 252), highContrastLight: (30, 70, 140), highContrastDark: (184, 212, 255))
    static let onAccent = dynamic(light: (255, 255, 255), dark: (16, 24, 40), highContrastLight: (255, 255, 255), highContrastDark: (10, 16, 28))
    static let ink = dynamic(light: (32, 33, 36), dark: (228, 228, 228), highContrastLight: (12, 13, 16), highContrastDark: (246, 246, 246))
    static let muted = dynamic(light: (98, 102, 107), dark: (177, 179, 184), highContrastLight: (68, 72, 78), highContrastDark: (208, 210, 214))
    static let error = dynamic(light: (180, 67, 67), dark: (245, 155, 143))
}

/// Subtle pointer hover and press feedback matching macOS tactile controls while honoring Reduce Motion.
struct SafaPiInteractiveButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        SafaPiInteractiveButtonBody(configuration: configuration)
    }

    private struct SafaPiInteractiveButtonBody: View {
        let configuration: Configuration
        @State private var isHovered = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .brightness(isHovered && isEnabled && !configuration.isPressed ? 0.05 : 0)
                .opacity(configuration.isPressed && isEnabled ? 0.82 : 1.0)
                .scaleEffect(!reduceMotion && configuration.isPressed && isEnabled ? 0.97 : 1.0)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
                .onHover { isHovered = $0 }
        }
    }
}

enum SafaPiTextSize { case body, small }
private struct SafaPiAdaptiveFont: ViewModifier {
    @AppStorage("SafaPi.uiFontSize") private var size: Double = 12
    @AppStorage("SafaPi.fontFamily") private var rawFamily = InterfaceFontFamily.system.rawValue
    let role: SafaPiTextSize
    let weight: Font.Weight
    func body(content: Content) -> some View {
        let clamped = size.isFinite ? min(18, max(10, size)) : 12
        content.font(SafaPiFont.body(size: CGFloat(role == .small ? max(9, clamped - 1) : clamped),
                                    family: InterfaceFontFamily.from(raw: rawFamily), weight: weight))
    }
}
extension View {
    func safapiFont(_ size: SafaPiTextSize = .body, weight: Font.Weight = .regular) -> some View {
        modifier(SafaPiAdaptiveFont(role: size, weight: weight))
    }
}

private struct InterfaceFontFamilyKey: EnvironmentKey { static let defaultValue: InterfaceFontFamily = .system }
extension EnvironmentValues {
    var interfaceFontFamily: InterfaceFontFamily {
        get { self[InterfaceFontFamilyKey.self] }
        set { self[InterfaceFontFamilyKey.self] = newValue }
    }
}

enum SafaPiFont {
    static func design(for family: InterfaceFontFamily) -> Font.Design {
        switch family {
        case .system: return .default
        case .serif: return .serif
        case .rounded: return .rounded
        case .mono: return .monospaced
        }
    }

    static func body(size: CGFloat, family: InterfaceFontFamily, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: design(for: family))
    }

    static func ui(chatSize: CGFloat, family: InterfaceFontFamily, weight: Font.Weight = .regular) -> Font {
        .system(size: CGFloat(ChatTypography.uiFontSize(for: Double(chatSize))), weight: weight, design: design(for: family))
    }

    static func uiSmall(chatSize: CGFloat, family: InterfaceFontFamily, weight: Font.Weight = .regular) -> Font {
        .system(size: CGFloat(ChatTypography.uiSmallFontSize(for: Double(chatSize))), weight: weight, design: design(for: family))
    }

    static func nsFont(size: CGFloat, family: InterfaceFontFamily) -> NSFont {
        switch family {
        case .system:
            return NSFont.systemFont(ofSize: size)
        case .serif:
            if let desc = NSFontDescriptor.preferredFontDescriptor(forTextStyle: .body).withDesign(.serif),
               let font = NSFont(descriptor: desc, size: size) { return font }
            return NSFont(name: "Songti SC", size: size) ?? NSFont.systemFont(ofSize: size)
        case .rounded:
            if let desc = NSFontDescriptor.preferredFontDescriptor(forTextStyle: .body).withDesign(.rounded),
               let font = NSFont(descriptor: desc, size: size) { return font }
            return NSFont.systemFont(ofSize: size)
        case .mono:
            return NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
        }
    }
}
