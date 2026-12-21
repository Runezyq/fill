/// Relative URLs work in an existing profile README with either the light or dark variant.
/// Never interpolate a repository address, account, branch, or device into the snippet.
public enum GitHubCardReadmeSnippet {
    public enum Layout: Hashable, Sendable { case pair, totals, daily }

    /// Retain the original two-column sizing for callers that request the old format.
    public static func markdown(repository _: String = GitHubCardConfig.defaultRepository) -> String {
        markup(layout: .pair, language: .en, width: "49%")
    }

    /// GitHub constrains images to the column width. Giving each card its own natural
    /// width (with whitespace between pictures) lets the pair wrap on narrow screens.
    public static func profileMarkdown(layout: Layout = .pair, language: GitHubCardLanguage = .zhHans) -> String {
        markup(layout: layout, language: language, width: layout == .pair ? "400" : "500")
    }

    private static func markup(layout: Layout, language: GitHubCardLanguage, width: String) -> String {
        let en = language == .en
        func picture(_ file: String, alt: String) -> String {
            """
              <picture>
                <source media="(prefers-color-scheme: dark)" srcset="fill/\(file)-dark.svg" />
                <img alt="\(alt)" src="fill/\(file).svg" width="\(width)" />
              </picture>
            """
        }
        var lines = ["<p align=\"center\">"]
        if layout != .daily {
            lines.append(picture("stats", alt: en ? "Fill · Total tokens and usage by tool" : "盏 · Token 总量和各工具用量"))
        }
        if layout != .totals {
            lines.append(picture("daily", alt: en ? "Fill · Daily token usage and peak day" : "盏 · 每日 Token 用量和单日峰值"))
        }
        lines.append("</p>")
        return lines.joined(separator: "\n")
    }
}
