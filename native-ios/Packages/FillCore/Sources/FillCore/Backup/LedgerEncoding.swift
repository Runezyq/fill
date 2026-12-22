import Foundation
import CryptoKit

public enum BackupFingerprint {
    public static func value(_ backup: Backup) throws -> String {
        var canonical = try backup.validated()
        canonical.version = 2
        canonical.exportedAt = "1970-01-01T00:00:00.000Z"
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return SHA256.hash(data: try encoder.encode(canonical)).map { String(format: "%02x", $0) }.joined()
    }
}

extension Backup {
    /// Keep account-switch exports bounded, including the compact form.
    public func portableEncoded(maximumBytes: Int = 20 * 1024 * 1024) throws -> Data {
        let checked = try validated()
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let compact = try encoder.encode(checked)
        guard compact.count <= maximumBytes else { throw CocoaError(.fileReadTooLarge) }
        encoder.outputFormatting.insert(.prettyPrinted)
        let readable = try encoder.encode(checked)
        return readable.count <= maximumBytes ? readable : compact
    }
}
