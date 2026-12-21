import Foundation

public struct SystemLocaleResolution: Equatable, Sendable {
    public let languageCode: String
    public let currency: Currency
    public let matchedSystemLanguage: Bool
    public let matchedSystemCurrency: Bool

    public init(
        languageCode: String,
        currency: Currency,
        matchedSystemLanguage: Bool,
        matchedSystemCurrency: Bool
    ) {
        self.languageCode = languageCode
        self.currency = currency
        self.matchedSystemLanguage = matchedSystemLanguage
        self.matchedSystemCurrency = matchedSystemCurrency
    }
}

/// Resolves initial app language and display currency from system locale settings.
/// Falls back cleanly to Simplified Chinese + CNY or English + USD when unavailable or unsupported.
public enum SystemLocaleDefaults {
    public static func resolve(
        preferredLanguages: [String] = Locale.preferredLanguages,
        locale: Locale = .autoupdatingCurrent
    ) -> SystemLocaleResolution {
        let primaryLanguage = preferredLanguages
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty })
            ?? locale.language.languageCode?.identifier

        let languageCode: String
        let matchedLanguage: Bool
        if let raw = primaryLanguage?.lowercased(), !raw.isEmpty {
            if raw.hasPrefix("zh") {
                languageCode = "zh-Hans"
                matchedLanguage = true
            } else if raw.hasPrefix("en") {
                languageCode = "en"
                matchedLanguage = true
            } else {
                // App ships Simplified Chinese and English; non-Chinese locales default to English.
                languageCode = "en"
                matchedLanguage = false
            }
        } else {
            languageCode = "zh-Hans"
            matchedLanguage = false
        }

        let rawCurrency = locale.currency?.identifier.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let currency: Currency
        let matchedCurrency: Bool
        if let rawCurrency, let supported = Currency(rawValue: rawCurrency) {
            currency = supported
            matchedCurrency = true
        } else {
            currency = (languageCode == "en") ? .usd : .cny
            matchedCurrency = false
        }

        return SystemLocaleResolution(
            languageCode: languageCode,
            currency: currency,
            matchedSystemLanguage: matchedLanguage,
            matchedSystemCurrency: matchedCurrency
        )
    }

    public static func defaultCurrency(
        forLanguagePreference preference: String,
        preferredLanguages: [String] = Locale.preferredLanguages,
        locale: Locale = .autoupdatingCurrent
    ) -> Currency {
        switch preference {
        case "zh-Hans":
            return .cny
        case "en":
            return .usd
        default:
            return resolve(preferredLanguages: preferredLanguages, locale: locale).currency
        }
    }
}

public enum WelcomePolicy {
    public static func shouldPresent(backup: Backup, completed: Bool, hasLoadError: Bool = false) -> Bool {
        guard !completed, !hasLoadError,
              backup.accounts.isEmpty, backup.expiries.isEmpty,
              backup.usage.isEmpty, backup.statements.isEmpty else {
            return false
        }
        var normalized = backup.settings
        normalized.displayCurrency = AppSettings().displayCurrency
        return normalized == AppSettings()
    }
}

/// Keeps local edits through background refreshes, while explicit replacements win.
public struct SettingsEditSession: Equatable, Sendable {
    public var draft: AppSettings
    private var baseline: AppSettings?
    public init() { draft = AppSettings() }
    public var hasChanges: Bool { baseline.map { draft != $0 } ?? false }
    public mutating func receive(_ incoming: AppSettings) {
        guard baseline == nil || !hasChanges else { return }
        baseline = incoming
        draft = incoming
    }
    public mutating func acceptReplacement(_ incoming: AppSettings) {
        baseline = incoming
        draft = incoming
    }
}
