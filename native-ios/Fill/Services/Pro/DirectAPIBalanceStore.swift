import Foundation
import Observation
import FillCore

/// Read the last saved balances for the budget and team summaries. Loading an
/// archived reading must not query a provider or prompt for Keychain access.
@MainActor @Observable
final class DirectAPIBalanceStore {
    let allReadingsSorted: [DirectAPIBalanceReading]

    init(defaults: UserDefaults = .standard) {
        guard let data = defaults.data(forKey: "api-balance.readings.v1"),
              let saved = try? JSONDecoder().decode([DirectAPIBalanceReading].self, from: data) else {
            allReadingsSorted = []
            return
        }
        let latest = Dictionary(saved.map { ($0.provider, $0) }, uniquingKeysWith: { _, last in last })
        allReadingsSorted = DirectBalanceProvider.allCases.compactMap { latest[$0] }
    }
}
