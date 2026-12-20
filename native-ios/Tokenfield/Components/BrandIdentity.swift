import Observation
import SwiftUI
#if os(macOS)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

/// Curated calm macOS 27 accent color swatches for 1-click customization.
struct AppAccentSwatch: Identifiable, Hashable {
    let name: String
    let hex: String
    var id: String { hex }

    static let curated: [AppAccentSwatch] = [
        .init(name: "静谧蓝", hex: "#2468BA"),
        .init(name: "海雾青", hex: "#1F8696"),
        .init(name: "松针绿", hex: "#2B8A5B"),
        .init(name: "鼠尾草靛", hex: "#4E5EC2"),
        .init(name: "暖琥珀", hex: "#C4781A"),
        .init(name: "玫瑰莓", hex: "#BA456A")
    ]
}

/// User-selectable Apple HIG accent tone:
/// - `calmBlue`: Restrained macOS 27 Slate-Sapphire (#2468BA / #5B9BF0) matched to the Liquid Glass icon
/// - `system`: Follows macOS / iOS System Settings Accent Color natively
/// - `graphite`: Restrained Apple System Graphite for zero-distraction telemetry focus
/// - `custom`: User-picked custom color (curated swatches or full system ColorPicker)
enum AppAccentTone: String, CaseIterable, Identifiable {
    static let storageKey = "appearance.accent-tone.v1"
    static let customHexStorageKey = "appearance.custom-accent-hex.v1"
    static let defaultCustomHex = "#2468BA"

    case system = "system"
    case calmBlue = "calm-blue"
    case graphite = "graphite"
    case custom = "custom"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "跟随系统"
        case .calmBlue: "静谧蓝"
        case .graphite: "石墨钛"
        case .custom: "自定义"
        }
    }

    var symbol: String {
        switch self {
        case .system: "macwindow"
        case .calmBlue: "drop.fill"
        case .graphite: "circle.inset.filled"
        case .custom: "paintpalette"
        }
    }

    static func decode(_ raw: String?) -> AppAccentTone {
        guard let raw else { return .system }
        if raw == "apple-blue" { return .calmBlue }
        return AppAccentTone(rawValue: raw) ?? .system
    }

    func resolvedAccent(customHex: String) -> Color {
        switch self {
        case .calmBlue:
            return Color("ContentAccent")
        case .system:
            #if os(macOS)
            return Color(nsColor: .controlAccentColor)
            #else
            return Color.accentColor
            #endif
        case .graphite:
            return Self.graphiteAdaptive
        case .custom:
            return Self.color(fromHex: customHex)
        }
    }

    func resolvedControl(customHex: String) -> Color {
        switch self {
        case .calmBlue:
            return Color("AccentColor")
        case .system:
            #if os(macOS)
            return Color(nsColor: .controlAccentColor)
            #else
            return Color.accentColor
            #endif
        case .graphite:
            return Self.graphiteAdaptive
        case .custom:
            return Self.color(fromHex: customHex)
        }
    }

    static func normalizeHex(_ raw: String) -> String {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
            .uppercased()
        guard cleaned.count == 6, UInt64(cleaned, radix: 16) != nil else {
            return defaultCustomHex
        }
        return "#\(cleaned)"
    }

    static func color(fromHex hex: String) -> Color {
        let normalized = normalizeHex(hex).replacingOccurrences(of: "#", with: "")
        let value = UInt64(normalized, radix: 16) ?? 0x2468BA
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        return Color(.sRGB, red: r, green: g, blue: b, opacity: 1.0)
    }

    static func hex(from color: Color) -> String {
        #if os(macOS)
        guard let rgb = NSColor(color).usingColorSpace(.sRGB) else { return defaultCustomHex }
        let r = Int(round(min(max(rgb.redComponent, 0), 1) * 255))
        let g = Int(round(min(max(rgb.greenComponent, 0), 1) * 255))
        let b = Int(round(min(max(rgb.blueComponent, 0), 1) * 255))
        return String(format: "#%02X%02X%02X", r, g, b)
        #elseif canImport(UIKit)
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        guard UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a) else { return defaultCustomHex }
        return String(
            format: "#%02X%02X%02X",
            Int(round(min(max(r, 0), 1) * 255)),
            Int(round(min(max(g, 0), 1) * 255)),
            Int(round(min(max(b, 0), 1) * 255))
        )
        #else
        return defaultCustomHex
        #endif
    }

    private static var graphiteAdaptive: Color {
        #if os(macOS)
        return Color(nsColor: NSColor(name: NSColor.Name("TokenfieldGraphiteAccent")) { appearance in
            let match = appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua])
            let dark = match == .darkAqua || match == .accessibilityHighContrastDarkAqua
            return dark
                ? NSColor(srgbRed: 0.596, green: 0.596, blue: 0.616, alpha: 1.0)
                : NSColor(srgbRed: 0.388, green: 0.388, blue: 0.400, alpha: 1.0)
        })
        #elseif canImport(UIKit)
        return Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.596, green: 0.596, blue: 0.616, alpha: 1.0)
                : UIColor(red: 0.388, green: 0.388, blue: 0.400, alpha: 1.0)
        })
        #else
        return Color.gray
        #endif
    }
}

@Observable
final class BrandThemeStore {
    static let shared = BrandThemeStore()

    var tone: AppAccentTone {
        didSet {
            UserDefaults.standard.set(tone.rawValue, forKey: AppAccentTone.storageKey)
        }
    }

    var customHex: String {
        didSet {
            let normalized = AppAccentTone.normalizeHex(customHex)
            if normalized != customHex {
                customHex = normalized
                return
            }
            UserDefaults.standard.set(normalized, forKey: AppAccentTone.customHexStorageKey)
        }
    }

    var customColor: Color {
        get { AppAccentTone.color(fromHex: customHex) }
        set {
            let hex = AppAccentTone.hex(from: newValue)
            customHex = hex
            if tone != .custom {
                tone = .custom
            }
        }
    }

    private init() {
        let rawTone = UserDefaults.standard.string(forKey: AppAccentTone.storageKey)
        self.tone = AppAccentTone.decode(rawTone)
        let savedHex = UserDefaults.standard.string(forKey: AppAccentTone.customHexStorageKey)
        self.customHex = AppAccentTone.normalizeHex(savedHex ?? AppAccentTone.defaultCustomHex)
    }
}

enum BrandPalette {
    /// Active Apple HIG accent color (tracks `BrandThemeStore.shared` reactively in SwiftUI).
    static var accent: Color {
        let store = BrandThemeStore.shared
        return store.tone.resolvedAccent(customHex: store.customHex)
    }

    static var control: Color {
        let store = BrandThemeStore.shared
        return store.tone.resolvedControl(customHex: store.customHex)
    }

    /// DESIGN.md calibrated semantic status colors (shared across Website, Web App, Mac & iPhone).
    /// - Signal Pine: #087F6B (light) / #62DFC2 (dark) via Asset Catalog `SignalGreen`
    /// - Warm Amber:  #B86205 (light) / #F5A64A (dark)
    /// - Alert Crimson: #C53030 (light) / #F2716A (dark)
    static let signal = Color("SignalGreen")
    static let warning = adaptiveColor(
        name: "TokenfieldWarningAmber",
        light: (0.722, 0.384, 0.020),
        dark: (0.961, 0.651, 0.290)
    )
    static let critical = adaptiveColor(
        name: "TokenfieldAlertCrimson",
        light: (0.773, 0.188, 0.188),
        dark: (0.949, 0.443, 0.416)
    )
    /// Single brand accent policy (DESIGN.md): routes legacy Pro accent references to the active brand accent.
    static var proIndigo: Color { accent }

    /// A stable dark header keeps date and amount readable above the translucent grid.
    static let calendarHeader = adaptiveColor(
        name: "TokenfieldCalendarHeader",
        light: (0.222, 0.236, 0.257),
        dark: (0.115, 0.126, 0.141)
    )
    static var readingLabel: Color { Color.primary.opacity(0.72) }

    /// Shared hairline & meter track tokens honoring Increased Contrast accessibility.
    static func hairline(increasedContrast: Bool = false) -> Color {
        Color.primary.opacity(increasedContrast ? 0.30 : 0.085)
    }

    static func meterTrack(increasedContrast: Bool = false) -> Color {
        Color.primary.opacity(increasedContrast ? 0.22 : 0.085)
    }

    private static func adaptiveColor(
        name: String,
        light: (Double, Double, Double),
        dark: (Double, Double, Double)
    ) -> Color {
        #if os(macOS)
        return Color(nsColor: NSColor(name: NSColor.Name(name)) { appearance in
            let match = appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua])
            let isDark = match == .darkAqua || match == .accessibilityHighContrastDarkAqua
            let c = isDark ? dark : light
            return NSColor(srgbRed: c.0, green: c.1, blue: c.2, alpha: 1.0)
        })
        #elseif canImport(UIKit)
        return Color(uiColor: UIColor { traits in
            let c = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: c.0, green: c.1, blue: c.2, alpha: 1.0)
        })
        #else
        return Color(.sRGB, red: light.0, green: light.1, blue: light.2, opacity: 1.0)
        #endif
    }
}
