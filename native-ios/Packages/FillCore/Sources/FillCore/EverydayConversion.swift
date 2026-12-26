import Foundation

/// Translates abstract token totals and API-equivalent dollar amounts into
/// relatable everyday objects backed by bundled open-source Lucide SVGs.
public struct EverydayConversionItem: Identifiable, Equatable {
    public let id: String
    public let assetName: String
    public let headline: String
    public let detail: String
}

public enum EverydayConversionPool {
    public enum Mode: Equatable {
        case tokens(Int64)
        case apiUSD(Double)
    }

    public static func items(for mode: Mode, english: Bool) -> [EverydayConversionItem] {
        func formatQuantity(_ value: Double) -> String { quantity(value, english: english) }
        switch mode {
        case .tokens(let raw):
            guard raw >= 5_000 else { return [] }
            let count = Double(raw)
            // ~25,000 tokens ≈ one copy of The Little Prince; ~120,000 tokens ≈ one 200-page notebook
            let books = count / 25_000.0
            let notebooks = count / 120_000.0
            let bookLabel = formatQuantity(books)
            let noteLabel = formatQuantity(notebooks)
            if english {
                return [
                    .init(
                        id: "book",
                        assetName: "conversion-book",
                        headline: "≈ \(bookLabel) \(books == 1 ? "copy" : "copies") of The Little Prince",
                        detail: "Estimated at ~25K tokens per book"
                    ),
                    .init(
                        id: "notebook",
                        assetName: "conversion-notebook",
                        headline: "≈ \(noteLabel) thick notebooks filled",
                        detail: "Estimated at ~120K tokens per 200-page notebook"
                    )
                ]
            }
            return [
                .init(
                    id: "book",
                    assetName: "conversion-book",
                    headline: "约等于 \(bookLabel) 本《小王子》",
                    detail: "按每本约 2.5 万 Token 粗略换算"
                ),
                .init(
                    id: "notebook",
                    assetName: "conversion-notebook",
                    headline: "约等于写满 \(noteLabel) 本厚笔记本",
                    detail: "按每本约 12 万 Token 粗略换算"
                )
            ]

        case .apiUSD(let usd):
            guard usd.isFinite, usd >= 1.0 else { return [] }
            let coffees = formatQuantity(usd / 4.5)
            let ramens = formatQuantity(usd / 9.0)
            let movies = formatQuantity(usd / 10.0)
            let teas = formatQuantity(usd / 3.5)
            if english {
                return [
                    .init(id: "coffee", assetName: "conversion-coffee",
                          headline: "≈ \(coffees) lattes", detail: "Based on ~$4.5 per latte"),
                    .init(id: "ramen", assetName: "conversion-ramen",
                          headline: "≈ \(ramens) bowls of ramen", detail: "Based on ~$9 per bowl"),
                    .init(id: "movie", assetName: "conversion-movie",
                          headline: "≈ \(movies) movie tickets", detail: "Based on ~$10 per ticket"),
                    .init(id: "tea", assetName: "conversion-tea",
                          headline: "≈ \(teas) cups of brewed tea", detail: "Based on ~$3.5 per cup")
                ]
            }
            return [
                .init(id: "coffee", assetName: "conversion-coffee",
                      headline: "相当于 \(coffees) 杯热拿铁", detail: "按每杯约 $4.5 粗略换算"),
                .init(id: "ramen", assetName: "conversion-ramen",
                      headline: "抵得上 \(ramens) 碗热乎拉面", detail: "按每碗约 $9 粗略换算"),
                .init(id: "movie", assetName: "conversion-movie",
                      headline: "相当于 \(movies) 张电影票", detail: "按每张约 $10 粗略换算"),
                .init(id: "tea", assetName: "conversion-tea",
                      headline: "相当于 \(teas) 杯现泡清茶", detail: "按每杯约 $3.5 粗略换算")
            ]
        }
    }

    private static func quantity(_ value: Double, english: Bool) -> String {
        guard value.isFinite, value > 0 else { return "0" }
        if value < 0.1 { return "<0.1" }
        if english, value >= 10_000 {
            return value.formatted(.number.notation(.compactName).precision(.fractionLength(0...1))
                .locale(Locale(identifier: "en_US")))
        }
        if value >= 100_000_000 { return String(format: "%.1f亿", value / 100_000_000) }
        if value >= 10_000 { return String(format: "%.1f万", value / 10_000) }
        if value >= 10 { return Int(value.rounded()).formatted() }
        return String(format: "%.1f", value)
    }
}
