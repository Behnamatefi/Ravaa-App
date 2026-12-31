// Carbon visual system for the native app: neutral surfaces, orange accent, native type.
import SwiftUI
import AppKit
import RavaaKit

extension Color {
    init(hex: String, alpha: Double = 1) {
        let s = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        let r = Double((v >> 16) & 0xFF) / 255.0
        let g = Double((v >> 8) & 0xFF) / 255.0
        let b = Double(v & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}

struct Theme {
    let scheme: ColorScheme
    let accent: Color
    let action: Color
    let accentSoft: Color
    let accentText: Color
    let window: Color
    let sidebar: Color
    let content: Color
    let panel: Color
    let raised: Color
    let control: Color
    let overlay: Color
    let hover: Color
    let hairline: Color
    let hairlineStrong: Color
    let text: Color
    let text2: Color
    let text3: Color
    let green: Color
    let greenSoft: Color
    let amber: Color
    let amberSoft: Color
    let red: Color
    let redSoft: Color
    let record: Color
    let isDark: Bool

    init(scheme: ColorScheme) {
        let dark = scheme == .dark
        self.scheme = scheme
        self.isDark = dark
        let accentHex = dark ? "#FF4A1C" : "#F0430F"
        self.accent = Color(hex: accentHex)
        action = accent
        self.accentSoft = Color(hex: accentHex, alpha: dark ? 0.10 : 0.08)
        self.accentText = Color(hex: dark ? "#FF6B3D" : "#B8330A")
        if dark {
            window = Color(hex: "#0B0B0C"); sidebar = Color(hex: "#121214"); content = Color(hex: "#0B0B0C")
            panel = Color(hex: "#121214"); raised = Color(hex: "#1A1A1D"); control = Color(hex: "#2E2E33")
            overlay = Color(hex: "#08080A"); hover = Color.white.opacity(0.04)
            hairline = Color(hex: "#202024"); hairlineStrong = Color(hex: "#2E2E33")
            text = Color(hex: "#EFEDEA"); text2 = Color(hex: "#A3A09B"); text3 = Color(hex: "#8A8681")
            green = Color(hex: "#4FC287"); greenSoft = Color(hex: "#4FC287", alpha: 0.14)
            amber = Color(hex: "#E2A84A"); amberSoft = Color(hex: "#E2A84A", alpha: 0.14)
            red = Color(hex: "#FF7A7E"); redSoft = Color(hex: "#FF7A7E", alpha: 0.13)
            record = Color(hex: "#FF646B")
        } else {
            window = Color(hex: "#F3F2F0"); sidebar = Color(hex: "#EAE8E5"); content = Color(hex: "#F3F2F0")
            panel = Color(hex: "#FFFFFF"); raised = Color(hex: "#FFFFFF"); control = Color(hex: "#E6E4E1")
            overlay = Color(hex: "#FFFFFF"); hover = Color(hex: "#14181F", alpha: 0.05)
            hairline = Color(hex: "#E0DEDA"); hairlineStrong = Color(hex: "#C6C2BC")
            text = Color(hex: "#111112"); text2 = Color(hex: "#56534E"); text3 = Color(hex: "#6B6862")
            green = Color(hex: "#23895A"); greenSoft = Color(hex: "#23895A", alpha: 0.12)
            amber = Color(hex: "#A66A0E"); amberSoft = Color(hex: "#BE7C16", alpha: 0.14)
            red = Color(hex: "#C63A3F"); redSoft = Color(hex: "#C63A3F", alpha: 0.10)
            record = Color(hex: "#D93443")
        }
    }
}

/// Environment key for Carbon theme.
private struct ThemeKey: EnvironmentKey {
    static let defaultValue = Theme(scheme: .light)
}
extension EnvironmentValues {
    var theme: Theme { get { self[ThemeKey.self] } set { self[ThemeKey.self] = newValue } }
}

enum AppFont {
    static func font(for lang: UILanguage, size: CGFloat, weight: Font.Weight = .regular) -> Font {
        guard lang == .fa else { return .system(size: size, weight: weight) }
        let name: String
        switch weight {
        case .bold, .heavy, .black: name = "Vazirmatn-Bold"
        case .semibold: name = "Vazirmatn-SemiBold"
        case .medium: name = "Vazirmatn-Medium"
        default: name = "Vazirmatn-Regular"
        }
        return .custom(name, size: size)
    }
}

enum Format {
    static func duration(_ seconds: Double) -> String {
        let t = max(0, Int(seconds.rounded()))
        let h = t / 3600, m = (t % 3600) / 60, s = t % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }
    static func size(_ bytes: Int64) -> String {
        let mb = Double(bytes) / 1_000_000.0
        return mb >= 1000 ? String(format: "%.2f GB", mb / 1000.0) : String(format: "%.1f MB", mb)
    }
    static func dateShort(_ d: Date, _ lang: UILanguage) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: lang.localeIdentifier)
        f.dateFormat = lang == .fa ? "d MMM" : "MMM d"
        return f.string(from: d)
    }
    static func dateTime(_ d: Date, _ lang: UILanguage) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: lang.localeIdentifier)
        f.dateStyle = .medium; f.timeStyle = .short
        return f.string(from: d)
    }
}
