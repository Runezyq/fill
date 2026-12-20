#if os(macOS)
import Foundation
import TokenfieldCore

struct CodexQuotaRecoveryIntent: Codable, Equatable, Sendable {
    let identifier: String
    let watchID: String
}

struct CodexQuotaHistorySavedState: Codable, Equatable, Sendable {
    var schemaVersion = 1
    var recordingEnabled = false
    var requiresConfirmation = false
    var scopes: [CodexQuotaHistoryScope] = []
    var currentScopeID: String?
    var observations: [CodexQuotaObservation] = []
    var recovery: CodexQuotaRecoveryWatch?
    var intent: CodexQuotaRecoveryIntent?
    var lastQueuedAt: Date?
    var interrupted = false

    var currentScope: CodexQuotaHistoryScope? { scopes.first { $0.id == currentScopeID } }
    var isValid: Bool {
        guard schemaVersion == 1, scopes.count <= 128, observations.count <= CodexQuotaHistoryPolicy.maximumPoints,
              Set(scopes.map(\.id)).count == scopes.count, !recordingEnabled || currentScope != nil,
              currentScopeID == nil || currentScope != nil else { return false }
        let scopeIDs = Set(scopes.map(\.id))
        guard scopes.allSatisfy({ !$0.id.isEmpty && $0.id.utf8.count <= 128 && $0.sourceID.count == 64 &&
            $0.sourceID.allSatisfy { $0.isHexDigit } && $0.createdAt.timeIntervalSince1970.isFinite &&
            ($0.reportAfter?.timeIntervalSince1970.isFinite ?? true) }),
              observations.allSatisfy({ $0.isStructurallyValid && scopeIDs.contains($0.scopeID) }),
              Set(observations.map(\.id)).count == observations.count,
              lastQueuedAt?.timeIntervalSince1970.isFinite ?? true else { return false }
        if let watch = recovery {
            guard watch.scopeID == currentScopeID, !watch.id.isEmpty, watch.id.utf8.count <= 128,
                  (1...525_600).contains(watch.durationMinutes), watch.armedAt.timeIntervalSince1970.isFinite else { return false }
        }
        if let intent {
            guard intent.watchID == recovery?.id, intent.identifier == CodexQuotaNotificationRequest.recoveryPrefix + intent.watchID else { return false }
        }
        return true
    }
    mutating func prune(now: Date) {
        observations = CodexQuotaHistoryPolicy.retaining(observations, now: now)
        let used = Set(observations.map(\.scopeID))
        scopes = scopes.filter { used.contains($0.id) || $0.id == currentScopeID }
        if scopes.count > 128 {
            let keep = Set(scopes.sorted { $0.createdAt > $1.createdAt }.prefix(127).map(\.id)).union(currentScopeID.map { [$0] } ?? [])
            scopes.removeAll { !keep.contains($0.id) }; observations.removeAll { !keep.contains($0.scopeID) }
        }
    }
}
#endif
