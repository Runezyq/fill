import Foundation

/// A read-only projection of a validated file. No authorization, connection or
/// transfer is inferred from an account name, a note, or a saved plan.
public struct LedgerRestoreReview: Equatable, Sendable {
    public enum Change: Int, Sendable { case remove, modify, add, keep, uncompared }
    public enum Setting: Sendable { case currency, rates, reminders, displayName }

    public struct Terms: Equatable, Sendable {
        public let name: String
        public let provider: String
        public let billing: Billing
        public let cost: Double
        public let currency: Currency
        public let renewal: Date?
        public let balance: Double?

        fileprivate init(_ account: Account) {
            name = account.name
            provider = account.provider
            billing = account.billing
            cost = account.monthlyCost
            currency = account.currency
            renewal = DateCodec.date(account.renewAt)
            balance = account.balance
        }
    }

    public struct Row: Equatable, Identifiable, Sendable {
        public let id: Int
        public let change: Change
        public let before: Terms?
        public let after: Terms?
        public let otherDetailsChanged: Bool
    }

    public struct Fee: Equatable, Sendable {
        public let currency: Currency
        /// nil means the total would be out of decimal range. Keep the individual entries visible.
        public let monthlyAmount: Decimal?
    }

    public let rows: [Row]
    public let subscriptionCount: Int
    public let fees: [Fee]
    public let settings: [Setting]
    public let providers: Set<String>

    public init(current: Backup?, candidate: Backup) {
        let accounts = candidate.accounts
        let subscriptions = accounts.filter { $0.billing == .subscription }
        subscriptionCount = subscriptions.count
        fees = Currency.allCases.compactMap { code in
            let amounts = subscriptions.filter { $0.currency == code }.map(\.monthlyCost)
            guard !amounts.isEmpty else { return nil }
            return Fee(currency: code, monthlyAmount: Self.total(amounts))
        }
        providers = Set(accounts.map(\.provider))
        var existing = Dictionary((current?.accounts ?? []).map { ($0.id, $0) },
                                  uniquingKeysWith: { first, _ in first })
        var review = [Row]()
        for account in accounts {
            let before = existing.removeValue(forKey: account.id)
            let change: Change
            if current == nil { change = .uncompared }
            else if before == nil { change = .add }
            else { change = before == account ? .keep : .modify }
            let previous = before.map(Terms.init)
            let next = Terms(account)
            let more = before.map {
                $0.notifyReset != account.notifyReset || $0.resetKind != account.resetKind ||
                $0.resetHours != account.resetHours || $0.resetAnchor != account.resetAnchor ||
                $0.weeklyResetAnchor != account.weeklyResetAnchor || $0.planId != account.planId ||
                $0.modelId != account.modelId || $0.note != account.note || $0.models != account.models ||
                $0.createdAt != account.createdAt
            } ?? false
            review.append(.init(id: account.id, change: change, before: previous, after: next,
                                otherDetailsChanged: more || (change == .modify && previous == next)))
        }
        for account in existing.values {
            review.append(.init(id: account.id, change: .remove, before: Terms(account), after: nil,
                                otherDetailsChanged: false))
        }
        rows = review.sorted { ($0.change.rawValue, $0.id) < ($1.change.rawValue, $1.id) }

        var settings = [Setting]()
        if let a = current?.settings {
            let b = candidate.settings
            if a.displayCurrency != b.displayCurrency || a.useCustomDisplayCurrency != b.useCustomDisplayCurrency ||
                a.customDisplayCurrency != b.customDisplayCurrency { settings.append(.currency) }
            if a.usdRate != b.usdRate || a.jpyRate != b.jpyRate || a.exchangeRatesPerUSD != b.exchangeRatesPerUSD ||
                a.customCurrencyRatesPerUSD != b.customCurrencyRatesPerUSD { settings.append(.rates) }
            if a.remindHours != b.remindHours { settings.append(.reminders) }
            if a.handle != b.handle { settings.append(.displayName) }
        }
        self.settings = settings
    }

    private static func total(_ amounts: [Double]) -> Decimal? {
        var sum = Decimal.zero
        let locale = Locale(identifier: "en_US_POSIX")
        for amount in amounts {
            guard var value = Decimal(string: String(amount), locale: locale),
                  Double(NSDecimalNumber(decimal: value).stringValue) == amount else { return nil }
            var result = Decimal.zero
            guard NSDecimalAdd(&result, &sum, &value, .plain) == .noError else { return nil }
            sum = result
        }
        return sum
    }
}
