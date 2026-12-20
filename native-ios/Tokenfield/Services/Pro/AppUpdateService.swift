import Foundation
import Observation
import TokenfieldCore

/// Reads the project release manifest without sending usage data.
@MainActor
@Observable
final class AppUpdateService {
    static let manifestURL = URL(string: "https://runezyq.github.io/fill/version.json")!

    enum State: Equatable {
        case idle
        case checking
        case upToDate(version: String, build: Int)
        case updateAvailable(RemoteReleaseManifest)
        case failed(String)
    }

    private(set) var state: State = .idle
    private(set) var lastCheckedAt: Date?

    var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
    }

    var currentBuild: Int {
        Int(Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "") ?? 23
    }

    var availableRelease: RemoteReleaseManifest? {
        if case .updateAvailable(let manifest) = state { return manifest }
        return nil
    }

    func checkNow() async {
        guard state != .checking else { return }
        state = .checking
        do {
            var request = URLRequest(url: Self.manifestURL)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.timeoutInterval = 8
            request.setValue("Fill/\(currentVersion)", forHTTPHeaderField: "User-Agent")

            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                state = .failed("更新服务暂时不可达，请稍后再试。")
                return
            }
            let manifest = try JSONDecoder().decode(RemoteReleaseManifest.self, from: data)
            lastCheckedAt = Date()
            switch AppUpdateEvaluator.evaluateSinceReset(
                currentVersion: currentVersion,
                currentBuild: currentBuild,
                manifest: manifest
            ) {
            case .upToDate:
                state = .upToDate(version: currentVersion, build: currentBuild)
            case .updateAvailable(let remote):
                state = .updateAvailable(remote)
            }
        } catch {
            state = .failed("检查更新失败：请检查网络连接。")
        }
    }
}
