import Observation
import SwiftUI
#if os(macOS)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

/// Canonical Design Tokens mirrored 1:1 from root `DESIGN.md`
/// (Apple HIG ergonomics · IBM Carbon 2/4/8/12/16/24/32pt spacing scale · M3 breakpoints).
enum FillDesignTokens {
    static let space1: CGFloat = 2
    static let space2: CGFloat = 4
    static let space3: CGFloat = 8
    static let space4: CGFloat = 12
    static let space5: CGFloat = 16
    static let space6: CGFloat = 24
    static let space7: CGFloat = 32

    static let radiusSM: CGFloat = 8
    static let radiusMD: CGFloat = 12
    static let radiusLG: CGFloat = 16
}

enum BrandPalette {
    /// Fixed platform accent aligned with DESIGN.md celadon-indigo (#1D3A4C light / #ECE9E0 dark).
    static var accent: Color {
        #if os(macOS)
        brandInk
        #else
        Color.accentColor
        #endif
    }

    static var control: Color { accent }

    /// DESIGN.md calibrated semantic status colors (shared across Website, Web App, Mac & iPhone).
    /// - Signal Pine: #087F6B (light) / #62DFC2 (dark) via Asset Catalog `SignalGreen`
    /// - Warm Amber:  #B86205 (light) / #F5A64A (dark)
    /// - Alert Crimson: #C53030 (light) / #F2716A (dark)
    static let signal = Color("SignalGreen")
    static let warning = adaptiveColor(
        name: "FillWarningAmber",
        light: (0.722, 0.384, 0.020),
        dark: (0.961, 0.651, 0.290)
    )
    static let critical = adaptiveColor(
        name: "FillAlertCrimson",
        light: (0.773, 0.188, 0.188),
        dark: (0.949, 0.443, 0.416)
    )
    /// Single brand accent policy (DESIGN.md): routes legacy Pro accent references to the active brand accent.
    static var proIndigo: Color { accent }

    /// A stable dark header keeps date and amount readable above the translucent grid.
    static let calendarHeader = adaptiveColor(
        name: "FillCalendarHeader",
        light: (0.222, 0.236, 0.257),
        dark: (0.115, 0.126, 0.141)
    )
    static var readingLabel: Color { Color.primary.opacity(0.72) }

    /// Shared hairline & meter track tokens honoring Increased Contrast accessibility.
    static func hairline(increasedContrast: Bool = false) -> Color {
        Color.primary.opacity(increasedContrast ? 0.30 : 0.075)
    }

    static func meterTrack(increasedContrast: Bool = false) -> Color {
        Color.primary.opacity(increasedContrast ? 0.24 : 0.085)
    }

    /// Calibrated monochrome-first quota semantics (abundant=ink, tight=ochre, critical=cinnabar).
    static var quotaAbundant: Color {
        #if os(macOS)
        ink.opacity(0.85)
        #else
        Color.primary.opacity(0.85)
        #endif
    }
    static let quotaTight = adaptiveColor(
        name: "FillQuotaOchre",
        light: (0.659, 0.384, 0.118),
        dark: (0.839, 0.588, 0.282)
    )
    static let quotaCritical = adaptiveColor(
        name: "FillQuotaCinnabar",
        light: (0.706, 0.243, 0.176),
        dark: (0.878, 0.424, 0.345)
    )

    static func quotaColor(for remaining: Double?) -> Color {
        guard let remaining, remaining.isFinite else { return Color.secondary }
        if remaining < 15 { return quotaCritical }
        if remaining < 40 { return quotaTight }
        return quotaAbundant
    }

    /// Harmonized celadon-indigo quota meter fill matched to DESIGN.md.
    static let meterFill = adaptiveColor(
        name: "FillMeterFill",
        light: (0.114, 0.227, 0.298),
        dark: (0.925, 0.914, 0.878)
    )
    static var meterSoft: Color { Color.primary.opacity(0.32) }

    /// Harmonious low-saturation mineral data palette (matched luminance & ~35% muted chroma, zero rainbow clash):
    /// Water Blue-Teal / Warm Sand Gold / Muted Moss Sage / Neutral Slate Mist.
    static let studioSky = adaptiveColor(
        name: "FillStudioSky",
        light: (0.180, 0.400, 0.502),
        dark: (0.435, 0.651, 0.749)
    )
    static let studioAmber = adaptiveColor(
        name: "FillStudioAmber",
        light: (0.612, 0.455, 0.188),
        dark: (0.820, 0.686, 0.447)
    )
    static let studioSage = adaptiveColor(
        name: "FillStudioSage",
        light: (0.180, 0.471, 0.329),
        dark: (0.431, 0.698, 0.557)
    )
    static let studioLilac = adaptiveColor(
        name: "FillStudioLilac",
        light: (0.388, 0.424, 0.494),
        dark: (0.557, 0.592, 0.671)
    )

    /// DESIGN.md Flat Porcelain Paper (#FBFAF6 light) & Neutral Obsidian (#151514 dark)
    /// paired with Fill's Celadon-Indigo accent (#1D3A4C light / #ECE9E0 dark).
    #if os(macOS)
    static let paper = adaptiveColor(name: "FillPaper",
        light: (0.984, 0.980, 0.965), dark: (0.082, 0.082, 0.078))
    static let sheet = adaptiveColor(name: "FillSheet",
        light: (1.0, 1.0, 1.0), dark: (0.110, 0.110, 0.102))
    static let surfaceTile = adaptiveColor(name: "FillSurfaceTile",
        light: (1.0, 1.0, 1.0), dark: (0.110, 0.110, 0.102))
    static let brandInk = adaptiveColor(name: "FillBrandPorcelainInk",
        light: (0.114, 0.227, 0.298), dark: (0.925, 0.914, 0.878))
    static let brandTileFill = adaptiveColor(name: "FillBrandTileFill",
        light: (0.953, 0.941, 0.910), dark: (0.137, 0.137, 0.125))
    static let pillActiveFill = adaptiveColor(name: "FillPillActiveFill",
        light: (0.114, 0.227, 0.298), dark: (0.925, 0.914, 0.878))
    static let pillActiveInk = adaptiveColor(name: "FillPillActiveInk",
        light: (1.0, 1.0, 1.0), dark: (0.082, 0.082, 0.078))
    static let ink = adaptiveColor(name: "FillMacInk",
        light: (0.098, 0.098, 0.094), dark: (0.957, 0.949, 0.922))
    static let tide = Color.primary.opacity(0.84)
    static let mist = adaptiveColor(name: "FillMist",
        light: (0.890, 0.878, 0.847), dark: (0.212, 0.212, 0.196))

    /// Unified serene midnight-slate / warm-stone canvas across all workspaces.
    static func atmosphere(for page: Int) -> Color {
        paper
    }

    static func vesselGlaze(for page: Int) -> Color {
        brandInk
    }
    #else
    static let paper = adaptiveColor(name: "FillPaper",
        light: (0.959, 0.965, 0.971), dark: (0.066, 0.082, 0.105))
    static let sheet = adaptiveColor(name: "FillSheet",
        light: (1, 1, 1), dark: (0.108, 0.129, 0.159))
    static let ink = adaptiveColor(name: "FillInk",
        light: (0.064, 0.144, 0.210), dark: (0.922, 0.957, 0.993))
    static let tide = adaptiveColor(name: "FillTide",
        light: (0.070, 0.350, 0.588), dark: (0.429, 0.775, 1.0))
    static let mist = adaptiveColor(name: "FillMist",
        light: (0.711, 0.850, 0.943), dark: (0.117, 0.341, 0.494))
    #endif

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

/// Keep one reading size across the day view, shorter windows, and the ledger.
enum ReadingType {
    static var total: Font {
        #if os(macOS)
        Font.system(size: 40, weight: .semibold, design: .default)
        #else
        let title = Font.system(.largeTitle, design: .default, weight: .semibold)
        if #available(iOS 26, *) {
            return title.scaled(by: 1.48)
        }
        return title
        #endif
    }

    static let section = Font.system(.title3, weight: .semibold)
    static let amount = Font.system(.title2, design: .default, weight: .semibold)
}

/// Restrained porcelain-inspired subtitles and water-level phrases paired with
/// plain-language operational labels. Never used for buttons, errors, or VoiceOver.
enum PorcelainCopy {
    enum Page { case overview, activity, accounts, share, ledger }

    static func subtitle(for page: Page, english: Bool = false) -> String {
        switch (page, english) {
        case (.overview, false): "满盏有数，静候回流"
        case (.overview, true):  "Measured to the rim, quiet till reset"
        case (.activity, false): "炉火记下每一程"
        case (.activity, true):  "Every turn kept in view"
        case (.accounts, false): "诸窑釉色分明"
        case (.accounts, true):  "Each account in its glaze"
        case (.share, false):    "开片也可赠人"
        case (.share, true):     "Shareable in fine crackle"
        case (.ledger, false):   "一笔一笔入谱"
        case (.ledger, true):    "Every charge on the scroll"
        }
    }

    static func waterState(for remaining: Double?, english: Bool = false) -> String {
        guard let remaining, remaining.isFinite else {
            return english ? "Vessel awaiting fill" : "空盏待注"
        }
        if remaining < 15 { return english ? "Vessel nearly dry" : "盏已见底" }
        if remaining < 40 { return english ? "Waterline ebbing" : "水线渐低" }
        return english ? "Vessel still full" : "盏中尚满"
    }

    static func activityStandby(active: Bool, english: Bool = false) -> String {
        if active { return english ? "Kiln warm" : "炉火正温" }
        return english ? "Quiet, awaiting tea" : "静候添茶"
    }
}
