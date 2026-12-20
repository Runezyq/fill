import Foundation
import Observation
import TokenfieldCore

struct PreparedAppRestore: Sendable {
    let transaction: PreparedSyncWrite
    let expectedRevision: Int
}

@MainActor @Observable
final class AppStore {
    private(set) var backup: Backup
    let pricing: PricingCatalogService
    var catalog: Catalog { pricing.catalog }
    var errorMessage: String?
    private(set) var revision = 0
    private let repository: SyncRepository
    private var document: SyncDocument
    private let deviceID: String
    private let fileURL: URL
    private var readFailed = false
    private(set) var restorationReceipt: SyncRestorationReceipt?

    init(fileURL: URL) {
        self.fileURL = fileURL
        pricing = PricingCatalogService(directory: fileURL.deletingLastPathComponent())
        let defaults = UserDefaults.standard
        let savedWriter = defaults.string(forKey: "tokenfield-sync-device")
        let writer = savedWriter.flatMap { UUID(uuidString: $0)?.uuidString.lowercased() } ?? UUID().uuidString.lowercased()
        defaults.set(writer, forKey: "tokenfield-sync-device")
        deviceID = writer
        repository = SyncRepository(fileURL: fileURL)
        // A localized default isn't a user edit. Only commit the first explicit transaction.
        let isFreshInstall = !FileManager.default.fileExists(atPath: fileURL.path)
        var seed = Backup()
        if isFreshInstall {
            let language = defaults.string(forKey: "appLanguage") ?? "system"
            Self.applyCurrency(SystemLocaleDefaults.defaultCurrency(forLanguagePreference: language), to: &seed.settings)
        }
        let empty = try! SyncDocument(backup: seed, deviceID: writer)
        document = empty
        backup = try! empty.materialized()
        guard !isFreshInstall else { return }
        do {
            let state = try repository.loadState(deviceID: writer)
            document = state.document
            restorationReceipt = state.restoration
            backup = try document.materialized()
        } catch {
            readFailed = true
            errorMessage = "无法读取本地数据，原文件已保留。请先检查备份或导入有效备份。\n\(error.localizedDescription)"
        }
    }

    var accounts: [Account] { backup.accounts }
    var expiries: [Expiry] { backup.expiries }
    var usage: [Usage] { backup.usage }
    var settings: AppSettings { backup.settings }
    var statements: [MonthlyStatement] { backup.statements }

    @discardableResult func saveAccount(_ account: Account) -> Bool {
        guard account.id == 0 || accounts.contains(where: { $0.id == account.id }) else {
            errorMessage = "这个账号已经被删除，请关闭编辑窗口后重新添加。"; return false
        }
        return transact { $0.saveAccount(account) }
    }
    @discardableResult func deleteAccount(id: Int) -> Bool { transact { $0.deleteAccount(id: id) } }

    /// Automatically imports locally detected Codex / Antigravity / Claude Code accounts into the ledger once
    /// if no matching account is already present, so users never have to re-add detected tools manually.
    @discardableResult
    func autoImportDetectedLocalAccounts(
        codexDetected: Bool,
        antigravityDetected: Bool,
        claudeCodeDetected: Bool = false,
        now: Date = Date()
    ) -> Int {
        guard !readFailed, !ProcessInfo.processInfo.arguments.contains("--ui-testing") else { return 0 }
        let defaults = UserDefaults.standard
        let key = "ledger.auto-imported-sources.v1"
        var importedSources = Set(defaults.stringArray(forKey: key) ?? [])
        var addedCount = 0

        let calendar = Calendar(identifier: .gregorian)
        let nextMonth = calendar.date(byAdding: .month, value: 1, to: now).map { calendar.startOfDay(for: $0) }
        let renewISO = nextMonth.map(DateCodec.iso)

        if codexDetected && !importedSources.contains("codex") {
            let hasCodex = accounts.contains { account in
                account.provider == "chatgpt"
                    || account.name.localizedCaseInsensitiveContains("codex")
                    || account.name.localizedCaseInsensitiveContains("chatgpt")
            }
            if !hasCodex {
                let plan = catalog.plans.first { $0.id == "chatgpt-plus" }
                let model = catalog.models(for: "chatgpt").first { $0.tier == "balanced" } ?? catalog.models(for: "chatgpt").first
                let account = Account(
                    name: "ChatGPT Plus (Codex)",
                    provider: "chatgpt",
                    billing: .subscription,
                    monthlyCost: plan?.price ?? 20,
                    currency: plan?.currency ?? .usd,
                    renewAt: renewISO,
                    resetKind: .weekly,
                    resetHours: 5,
                    note: "已从本机 Codex 自动导入，可按实际套餐调整费用",
                    createdAt: DateCodec.iso(now),
                    planId: plan?.id ?? "chatgpt-plus",
                    modelId: model?.id
                )
                if saveAccount(account) { addedCount += 1 }
            }
            importedSources.insert("codex")
        }

        if antigravityDetected && !importedSources.contains("antigravity") {
            let hasAntigravity = accounts.contains { account in
                account.provider == "gemini"
                    || account.name.localizedCaseInsensitiveContains("antigravity")
                    || account.name.localizedCaseInsensitiveContains("gemini")
            }
            if !hasAntigravity {
                let plan = catalog.plans.first { $0.id == "gemini-pro" }
                let model = catalog.models(for: "gemini").first { $0.tier == "flagship" } ?? catalog.models(for: "gemini").first
                let account = Account(
                    name: "Antigravity (Gemini)",
                    provider: "gemini",
                    billing: .subscription,
                    monthlyCost: plan?.price ?? 19.99,
                    currency: plan?.currency ?? .usd,
                    renewAt: renewISO,
                    resetKind: .monthly,
                    resetHours: 5,
                    note: "已从本机 Antigravity 自动导入，可按实际套餐与重置周期编辑",
                    createdAt: DateCodec.iso(now),
                    planId: plan?.id ?? "gemini-pro",
                    modelId: model?.id
                )
                if saveAccount(account) { addedCount += 1 }
            }
            importedSources.insert("antigravity")
        }

        if claudeCodeDetected && !importedSources.contains("claude-code") {
            let hasClaude = accounts.contains { account in
                account.provider == "claude"
                    || account.name.localizedCaseInsensitiveContains("claude")
            }
            if !hasClaude {
                let plan = catalog.plans.first { $0.id == "claude-pro" }
                let model = catalog.models(for: "claude").first { $0.tier == "balanced" } ?? catalog.models(for: "claude").first
                let account = Account(
                    name: "Claude Pro (Claude Code)",
                    provider: "claude",
                    billing: .subscription,
                    monthlyCost: plan?.price ?? 20,
                    currency: plan?.currency ?? .usd,
                    renewAt: renewISO,
                    resetKind: .weekly,
                    resetHours: 5,
                    note: "已从本机 Claude Code 自动导入，可按实际套餐调整费用",
                    createdAt: DateCodec.iso(now),
                    planId: plan?.id ?? "claude-pro",
                    modelId: model?.id
                )
                if saveAccount(account) { addedCount += 1 }
            }
            importedSources.insert("claude-code")
        }

        defaults.set(Array(importedSources).sorted(), forKey: key)
        return addedCount
    }
    @discardableResult func saveExpiry(_ expiry: Expiry) -> Bool {
        guard expiry.id == 0 || expiries.contains(where: { $0.id == expiry.id }) else {
            errorMessage = "这个到期事项已经被删除，请关闭编辑窗口后重新添加。"; return false
        }
        return transact { $0.saveExpiry(expiry) }
    }
    @discardableResult func deleteExpiry(id: Int) -> Bool { transact { $0.deleteExpiry(id: id) } }
    @discardableResult func logUsage(accountID: Int, intensity: Intensity) -> Bool {
        transact { $0.logUsage(accountID: accountID, intensity: intensity) }
    }
    @discardableResult func updateSettings(_ settings: AppSettings) -> Bool { transact { $0.settings = settings } }
    @discardableResult func applyExchangeRate(_ rate: Double) -> Bool {
        guard rate.isFinite, rate > 0 else { return false }
        guard settings.usdRate != rate else { return true }
        var value = settings; value.usdRate = rate
        return updateSettings(value)
    }

    @discardableResult func applyExchangeRates(usdRate: Double, jpyRate: Double) -> Bool {
        guard usdRate.isFinite, usdRate > 0, jpyRate.isFinite, jpyRate > 0 else { return false }
        guard settings.usdRate != usdRate || settings.jpyRate != jpyRate else { return true }
        var value = settings
        value.usdRate = usdRate
        value.jpyRate = jpyRate
        return updateSettings(value)
    }

    @discardableResult func applyExchangeRateTable(_ table: ExchangeRateTable) -> Bool {
        guard table.usdToCNY.isFinite, table.usdToCNY > 0,
              table.jpyToCNY.isFinite, table.jpyToCNY > 0 else { return false }
        var value = settings
        value.usdRate = table.usdToCNY
        value.jpyRate = table.jpyToCNY
        value.exchangeRatesPerUSD = table.rates
        guard value != settings else { return true }
        return updateSettings(value)
    }

    private static func applyCurrency(_ currency: Currency, to value: inout AppSettings) {
        if currency == .jpy {
            value.useCustomDisplayCurrency = true
            value.customDisplayCurrency = .jpy
            value.displayCurrency = .cny
        } else {
            value.useCustomDisplayCurrency = false
            value.displayCurrency = currency
        }
    }

    @discardableResult func setDisplayCurrency(_ currency: Currency) -> Bool {
        var value = settings
        Self.applyCurrency(currency, to: &value)
        guard value != settings else { return true }
        return updateSettings(value)
    }

    @discardableResult func setCustomDisplayCurrency(_ custom: DisplayCurrency, manualRatePerUSD: Double? = nil) -> Bool {
        var value = settings
        if custom.code == "CNY" {
            value.useCustomDisplayCurrency = false
            value.displayCurrency = .cny
        } else if custom.code == "USD" {
            value.useCustomDisplayCurrency = false
            value.displayCurrency = .usd
        } else {
            value.useCustomDisplayCurrency = true
            value.customDisplayCurrency = custom
            if let rate = manualRatePerUSD, rate.isFinite, rate > 0 {
                value.customCurrencyRatesPerUSD[custom.code] = rate
            }
        }
        guard value != settings else { return true }
        return updateSettings(value)
    }

    @discardableResult func setManualCurrencyRate(code: String, ratePerUSD: Double?) -> Bool {
        let normalized = DisplayCurrency.normalizedCode(code)
        guard !normalized.isEmpty, normalized != "USD" else { return false }
        var value = settings
        if let rate = ratePerUSD, rate.isFinite, rate > 0 {
            value.customCurrencyRatesPerUSD[normalized] = rate
        } else {
            value.customCurrencyRatesPerUSD.removeValue(forKey: normalized)
        }
        guard value != settings else { return true }
        return updateSettings(value)
    }

    func undoableUsage(accountID: Int) -> Usage? {
        guard let operation = document.latestUndoableUsage(accountID: accountID),
              case .usage(let entry, _) = operation.payload else { return nil }
        return entry
    }
    @discardableResult func undoLastUsage(accountID: Int) -> Bool {
        guard !readFailed, let operation = document.latestUndoableUsage(accountID: accountID) else { return false }
        do {
            var next = document
            try next.undoUsage(operationID: operation.id)
            try commit(next)
            return true
        } catch {
            errorMessage = "撤销失败，原记录已保留。\n\(error.localizedDescription)"
            return false
        }
    }
    @discardableResult func saveStatement(_ statement: MonthlyStatement) -> Bool {
        guard !document.operations.contains(where: { $0.entityKey == "statement-" + statement.id && $0.payload == .deleteStatement }) else {
            errorMessage = "这份账本已被删除，请关闭窗口后重新补录。"; return false
        }
        return transact { backup in
            var value = statement
            if let index = backup.statements.firstIndex(where: { $0.month == value.month }) {
                value.id = backup.statements[index].id
                backup.statements[index] = value
            } else { backup.statements.append(value) }
        }
    }
    @discardableResult func deleteStatement(id: String) -> Bool {
        transact { $0.statements.removeAll { $0.id == id } }
    }

    @discardableResult func importData(_ data: Data) -> Bool {
        do {
            let imported = try Backup.decode(data)
            try restoreBackup(imported, expectedRevision: revision)
            return true
        } catch {
            errorMessage = "导入失败，现有数据未变更。\n\(error.localizedDescription)"
            return false
        }
    }

    /// The recovery center validates and protects the previous state before this
    /// final synchronous transaction. No await may separate this check and commit.
    func restoreBackup(_ imported: Backup, expectedRevision: Int) throws {
        guard revision == expectedRevision else { throw BackupRestoreIssue.dataChanged }
        var next = readFailed ? try SyncDocument(backup: Backup(), deviceID: deviceID) : document
        try next.replace(with: imported)
        let prepared = try repository.prepare(next, restoredFingerprint: BackupFingerprint.value(imported))
        try commitPreparedRestore(PreparedAppRestore(transaction: prepared, expectedRevision: expectedRevision))
    }
    func prepareRestore(_ imported: Backup, expectedRevision: Int) async throws -> PreparedAppRestore {
        guard revision == expectedRevision else { throw BackupRestoreIssue.dataChanged }
        let source = document, unreadable = readFailed, writer = deviceID, repository = repository
        return try await Task.detached(priority: .userInitiated) {
            var next = unreadable ? try SyncDocument(backup: Backup(), deviceID: writer) : source
            try next.replace(with: imported)
            let transaction = try repository.prepare(next, restoredFingerprint: BackupFingerprint.value(imported))
            return PreparedAppRestore(transaction: transaction, expectedRevision: expectedRevision)
        }.value
    }
    func commitPreparedRestore(_ prepared: PreparedAppRestore) throws {
        guard revision == prepared.expectedRevision else { throw BackupRestoreIssue.dataChanged }
        try commitPrepared(prepared.transaction)
        readFailed = false
        errorMessage = nil
    }
    var dataFileURL: URL { fileURL }

    var cloudAccountID: String? { document.cloudAccountID }
    var syncDeviceID: String { deviceID }
    var syncJournalID: String { document.journalID }
    var canSynchronize: Bool { !readFailed }
    var syncOperations: [SyncOperation] { document.operations }

    func bindCloudAccount(_ accountID: String) throws {
        guard !readFailed else { throw StoreIssue.unreadable }
        if document.cloudAccountID == accountID { return }
        var next = document
        try next.bindCloudAccount(accountID)
        try commit(next)
    }

    func mergeCloudOperations(_ operations: [SyncOperation]) throws {
        guard !readFailed else { throw StoreIssue.unreadable }
        var next = document
        try next.merge(operations)
        if next != document { try commit(next) }
    }

    /// Stage the file on a utility thread. An intervening edit requires a fresh
    /// merge, and a disconnected folder must never commit its prepared state.
    func mergeFolderOperations(_ operations: [SyncOperation], isConnected: () -> Bool) async throws -> Bool {
        let journalID = document.journalID
        while isConnected(), cloudAccountID == nil, document.journalID == journalID {
            try Task.checkCancellation()
            guard !readFailed else { throw StoreIssue.unreadable }
            let expectedRevision = revision
            let current = document
            let repository = repository
            let prepared = try await Task.detached(priority: .utility) { () -> PreparedSyncWrite? in
                var next = current
                try next.merge(operations)
                guard next != current else { return nil }
                return try repository.prepare(next)
            }.value
            try Task.checkCancellation()
            guard isConnected() else { return false }
            guard revision == expectedRevision else { continue }
            if let prepared { try commitPrepared(prepared) }
            return true
        }
        return false
    }

    /// The previous account gets a recoverable local backup before switching.
    func switchCloudAccount(to accountID: String) throws -> URL {
        guard !readFailed else { throw StoreIssue.unreadable }
        let archive = fileURL.deletingLastPathComponent()
            .appendingPathComponent("切换前备份-\(UUID().uuidString.prefix(8)).json")
        try FileManager.default.createDirectory(at: archive.deletingLastPathComponent(), withIntermediateDirectories: true)
        try exportData().write(to: archive, options: .atomic)
        var next = try SyncDocument(backup: Backup(), deviceID: deviceID)
        try next.bindCloudAccount(accountID)
        try commit(next)
        return archive
    }

    private func commit(_ next: SyncDocument) throws {
        try commitPrepared(repository.prepare(next))
    }

    private func commitPrepared(_ prepared: PreparedSyncWrite) throws {
        try repository.commitPrepared(prepared)
        document = prepared.document
        backup = prepared.backup
        restorationReceipt = prepared.restoration
        revision += 1
    }

    func exportData() throws -> Data {
        guard !readFailed else { throw StoreIssue.unreadable }
        var exported = backup
        exported.exportedAt = DateCodec.iso(Date())
        return try exported.portableEncoded()
    }

    private func transact(_ change: (inout Backup) -> Void) -> Bool {
        guard !readFailed else {
            errorMessage = "本地数据读取失败，已暂停写入以保留原文件。请导入有效备份后继续。"
            return false
        }
        var next = backup
        change(&next)
        do {
            var updated = document
            try updated.recordChange(from: backup, to: next)
            if updated == document { return true }
            try commit(updated)
            return true
        } catch {
            errorMessage = "保存失败，请检查输入或可用存储空间。\n\(error.localizedDescription)"
            return false
        }
    }
}

private enum StoreIssue: LocalizedError {
    case unreadable
    var errorDescription: String? { "本地数据未能读取，无法生成备份。原文件已保留，请先恢复有效备份。" }
}
