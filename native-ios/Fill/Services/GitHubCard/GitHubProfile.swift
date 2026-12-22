#if os(macOS)
import Foundation

/// Resolve the authenticated GitHub.com user and only that user's public
/// profile. No token, personal address, project search or account picker.
struct GitHubProfile: Sendable, Equatable {
    let login: String
    let branch: String
    var slug: String { "\(login)/\(login)" }

    private static func valid(_ name: String) -> Bool {
        name.range(of: #"^(?!.*--)[A-Za-z0-9](?:[A-Za-z0-9-]{0,37}[A-Za-z0-9])?\z"#,
                   options: .regularExpression) != nil
    }

    static func isPersonal(_ value: String) -> Bool {
        let parts = value.lowercased().components(separatedBy: "/")
        return parts.count == 2 && parts[0] == parts[1] && valid(parts[0])
    }

    private init(login: String, branch: String) {
        self.login = login
        self.branch = branch
    }

    static func current() async throws -> Self {
        let binaries = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh"]
        guard let tool = binaries.first(where: FileManager.default.isExecutableFile(atPath:)) else {
            throw GitHubCardPublishError.profileUnavailable
        }
        return try await resolve { route, query in
            let result = try await SystemGitCommandRunner.capture(
                arguments: ["api", "--hostname", "github.com", "--method", "GET", route, "--jq", query],
                directory: FileManager.default.temporaryDirectory, gh: URL(fileURLWithPath: tool))
            guard result.exitCode == 0 else { throw GitHubCardPublishError.profileUnavailable }
            return result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    static func resolve(read: @Sendable (String, String) async throws -> String) async throws -> Self {
        let login = try await read("user", ".login")
        guard valid(login) else { throw GitHubCardPublishError.profileUnavailable }
        try Task.checkCancellation()
        let slug = login + "/" + login
        let fields = try await read("repos/" + slug,
            #"select(.private == false and .archived == false and .disabled == false and .permissions.push == true and .owner.type == "User") | [.full_name, .default_branch] | @tsv"#)
            .components(separatedBy: "\t")
        guard fields.count == 2, fields[0].lowercased() == slug.lowercased(),
              !fields[1].isEmpty, fields[1].utf8.count < 256,
              !fields[1].hasPrefix("-"), !fields[1].contains(where: { $0.isWhitespace || $0 == "\\" }) else {
            throw GitHubCardPublishError.profileInvalid
        }
        return Self(login: login, branch: fields[1])
    }

    // A private working copy for the existing, fully reviewed Git publisher.
    // These local defaults are scoped to the new checkout, never global.
    var cloneArguments: [String] {
        ["clone", "--quiet", "--no-tags", "--single-branch", "--template=",
         "--config", "core.hooksPath=/dev/null", "--config", "user.name=Fill",
         "--config", "user.email=\(login)@users.noreply.github.com",
         "--config", "credential.https://github.com.helper=",
         "--config", "credential.https://github.com.helper=!gh auth git-credential",
         "--", "https://github.com/\(slug).git", "profile"]
    }
}
#endif
