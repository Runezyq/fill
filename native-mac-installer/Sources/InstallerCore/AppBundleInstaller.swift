import AppKit
import Darwin
import Foundation

public struct InstallBundleValidation: Equatable {
    public static let defaultBundleIdentifier = "app.fill.quota"
    public static let defaultExecutableName = "FillMac"
    public static let allowedDestinationBundleIdentifiers: Set<String> = [
        "app.fill.quota",
        "com.eliomoss.tokenfield"
    ]

    public let bundleURL: URL
    public let bundleIdentifier: String
    public let executableName: String
    public let version: String
    public let build: String

    public init(
        bundleURL: URL,
        bundleIdentifier: String,
        executableName: String,
        version: String,
        build: String
    ) {
        self.bundleURL = bundleURL
        self.bundleIdentifier = bundleIdentifier
        self.executableName = executableName
        self.version = version
        self.build = build
    }

    public static func validate(
        _ appURL: URL,
        allowedBundleIdentifiers: Set<String> = [defaultBundleIdentifier],
        expectedExecutable: String? = defaultExecutableName,
        verifyCodeSign: Bool = true
    ) throws -> InstallBundleValidation {
        let fm = FileManager.default
        let standardized = appURL.standardizedFileURL
        guard standardized.isFileURL else {
            throw InstallError.invalidSourceBundle(localized("路径不是有效的本地应用。", "The path is not a valid local application."))
        }
        var statBuf = stat()
        guard lstat(standardized.path, &statBuf) == 0 else {
            throw InstallError.sourceMissing(localized("找不到安装包中的 盏 · Fill.app。", "Could not find 盏 · Fill.app next to the installer."))
        }
        let isSymlink = (statBuf.st_mode & S_IFMT) == S_IFLNK
        let isDirectory = (statBuf.st_mode & S_IFMT) == S_IFDIR
        guard !isSymlink, isDirectory else {
            throw InstallError.invalidSourceBundle(localized("应用包格式无效或为符号链接。", "The application bundle is invalid or is a symbolic link."))
        }
        let canonical = standardized.resolvingSymlinksInPath().standardizedFileURL
        guard canonical.pathExtension.lowercased() == "app" else {
            throw InstallError.invalidSourceBundle(localized("目标不是 .app 应用包。", "The item is not an .app bundle."))
        }

        let infoURL = canonical.appendingPathComponent("Contents/Info.plist")
        guard infoURL == infoURL.resolvingSymlinksInPath().standardizedFileURL,
              (try? infoURL.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
              let infoData = try? Data(contentsOf: infoURL),
              let plist = (try? PropertyListSerialization.propertyList(from: infoData, options: [], format: nil)) as? [String: Any] else {
            throw InstallError.invalidSourceBundle(localized("应用缺少有效的 Info.plist。", "The application is missing a valid Info.plist."))
        }

        guard let bundleID = plist["CFBundleIdentifier"] as? String,
              allowedBundleIdentifiers.contains(bundleID) else {
            throw InstallError.invalidSourceBundle(localized("应用的 Bundle ID 与 盏 · Fill 不符。", "The application bundle identifier does not match Fill."))
        }

        guard plist["CFBundlePackageType"] as? String == "APPL",
              let execName = plist["CFBundleExecutable"] as? String,
              !execName.isEmpty, execName != ".", execName != "..", !execName.contains("/") else {
            throw InstallError.invalidSourceBundle(localized("应用的可执行文件配置无效。", "The application executable metadata is invalid."))
        }
        if let expectedExecutable, execName != expectedExecutable {
            throw InstallError.invalidSourceBundle(localized("应用可执行文件名称不符。", "The application executable name does not match FillMac."))
        }

        let executableURL = canonical.appendingPathComponent("Contents/MacOS").appendingPathComponent(execName)
        guard executableURL == executableURL.resolvingSymlinksInPath().standardizedFileURL,
              (try? executableURL.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
              fm.isExecutableFile(atPath: executableURL.path) else {
            throw InstallError.invalidSourceBundle(localized("应用主程序缺失或不可执行。", "The application executable is missing or not executable."))
        }

        guard let version = plist["CFBundleShortVersionString"] as? String,
              !version.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let build = plist["CFBundleVersion"] as? String,
              !build.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw InstallError.invalidSourceBundle(localized("应用缺少版本号或构建号。", "The application is missing a version or build number."))
        }

        if verifyCodeSign {
            try AppBundleInstaller.verifyCodeSignature(at: canonical)
        }

        return InstallBundleValidation(
            bundleURL: canonical,
            bundleIdentifier: bundleID,
            executableName: execName,
            version: version,
            build: build
        )
    }
}

public struct InstallReceipt: Equatable {
    public let installedURL: URL
    public let version: String
    public let build: String
    public let replacedPrevious: Bool
    public let trashedPreviousURL: URL?

    public init(
        installedURL: URL,
        version: String,
        build: String,
        replacedPrevious: Bool,
        trashedPreviousURL: URL?
    ) {
        self.installedURL = installedURL
        self.version = version
        self.build = build
        self.replacedPrevious = replacedPrevious
        self.trashedPreviousURL = trashedPreviousURL
    }
}

public enum InstallError: LocalizedError, Equatable {
    case sourceMissing(String)
    case invalidSourceBundle(String)
    case signatureVerificationFailed(String)
    case destinationNotWritable(String)
    case destinationOccupiedByDifferentApp(String)
    case runningAppFailedToQuit(String)
    case copyOrSwapFailed(String)

    public var errorDescription: String? {
        switch self {
        case .sourceMissing(let detail),
             .invalidSourceBundle(let detail),
             .signatureVerificationFailed(let detail),
             .destinationNotWritable(let detail),
             .destinationOccupiedByDifferentApp(let detail),
             .runningAppFailedToQuit(let detail),
             .copyOrSwapFailed(let detail):
            return detail
        }
    }
}

private func isChineseLocale() -> Bool {
    Locale.preferredLanguages.first?.lowercased().hasPrefix("zh") ?? true
}

private func localized(_ zh: String, _ en: String) -> String {
    isChineseLocale() ? zh : en
}

public final class AppBundleInstaller {
    public static let appBundleName = "盏 · Fill.app"
    public static let defaultDestinationDirectory = URL(fileURLWithPath: "/Applications", isDirectory: true)

    public init() {}

    public static func sourceAppURL(relativeTo installerBundleURL: URL) -> URL {
        installerBundleURL
            .deletingLastPathComponent()
            .appendingPathComponent(appBundleName, isDirectory: true)
    }

    public func install(
        from sourceApp: URL,
        to destinationDirectory: URL = defaultDestinationDirectory,
        verifyCodeSign: Bool = true,
        quitRunningApp: ((URL) throws -> Void)? = nil
    ) throws -> InstallReceipt {
        let fm = FileManager.default
        let sourcePath = sourceApp.standardizedFileURL.path
        var sourceStat = stat()
        guard lstat(sourcePath, &sourceStat) == 0 else {
            throw InstallError.sourceMissing(
                localized(
                    "找不到同目录下的「盏 · Fill.app」。请直接在磁盘映像中打开安装器。",
                    "Could not find 盏 · Fill.app next to this installer. Open the installer directly from the disk image."
                )
            )
        }

        let source = try InstallBundleValidation.validate(
            sourceApp,
            allowedBundleIdentifiers: [InstallBundleValidation.defaultBundleIdentifier],
            expectedExecutable: InstallBundleValidation.defaultExecutableName,
            verifyCodeSign: verifyCodeSign
        )

        let destDir = destinationDirectory.standardizedFileURL.resolvingSymlinksInPath()
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: destDir.path, isDirectory: &isDir),
              isDir.boolValue,
              fm.isWritableFile(atPath: destDir.path) else {
            throw InstallError.destinationNotWritable(
                localized(
                    "无法写入「应用程序」文件夹。请检查权限，或改用手动拖拽安装。",
                    "Cannot write to the Applications folder. Check permissions or drag 盏 · Fill.app manually."
                )
            )
        }

        let destURL = destDir.appendingPathComponent(Self.appBundleName, isDirectory: true)
        var destStat = stat()
        let hadExisting = (lstat(destURL.path, &destStat) == 0)

        if hadExisting {
            let allowedExistingIDs = InstallBundleValidation.allowedDestinationBundleIdentifiers.union([source.bundleIdentifier])
            let existing: InstallBundleValidation
            do {
                existing = try InstallBundleValidation.validate(
                    destURL,
                    allowedBundleIdentifiers: allowedExistingIDs,
                    expectedExecutable: nil,
                    verifyCodeSign: false
                )
            } catch {
                throw InstallError.destinationOccupiedByDifferentApp(
                    localized(
                        "应用程序中已存在同名的其他软件或无效文件，未作覆盖。请先手动检查并移走该文件。",
                        "A different application or invalid item named 盏 · Fill.app already exists in Applications. Nothing was overwritten."
                    )
                )
            }

            if let quitRunningApp {
                try quitRunningApp(destURL)
            } else {
                try Self.defaultQuitRunningApp(at: destURL, bundleIdentifier: existing.bundleIdentifier)
            }
        }

        let stagingURL = destDir.appendingPathComponent(".\(Self.appBundleName).staging.\(UUID().uuidString)", isDirectory: true)
        var shouldCleanupStaging = false
        defer {
            if shouldCleanupStaging {
                try? fm.removeItem(at: stagingURL)
            }
        }

        shouldCleanupStaging = true
        let dittoResult = Self.runProcess(
            executable: "/usr/bin/ditto",
            arguments: ["--noextattr", "--norsrc", source.bundleURL.path, stagingURL.path]
        )
        guard dittoResult.status == 0 else {
            throw InstallError.copyOrSwapFailed(
                localized(
                    "复制应用到应用程序文件夹失败。\(dittoResult.stderr)",
                    "Failed to copy the application into Applications. \(dittoResult.stderr)"
                )
            )
        }

        _ = Self.runProcess(
            executable: "/usr/bin/xattr",
            arguments: ["-dr", "com.apple.FinderInfo", stagingURL.path]
        )

        if verifyCodeSign {
            try Self.verifyCodeSignature(at: stagingURL)
        }

        var trashedURL: URL?
        if hadExisting {
            let swapStatus = Darwin.renamex_np(stagingURL.path, destURL.path, UInt32(RENAME_SWAP))
            guard swapStatus == 0 else {
                let message = String(cString: strerror(errno))
                throw InstallError.copyOrSwapFailed(
                    localized(
                        "替换旧版本应用失败（\(message)）。原应用未受影响。",
                        "Failed to replace the existing application (\(message)). Your previous version was left intact."
                    )
                )
            }

            var resultingTrashURL: NSURL?
            do {
                try fm.trashItem(at: stagingURL, resultingItemURL: &resultingTrashURL)
                trashedURL = resultingTrashURL as URL?
                shouldCleanupStaging = false
            } catch {
                // On isolated test volumes without a Trash directory, remove the swapped-out copy cleanly.
                try? fm.removeItem(at: stagingURL)
                shouldCleanupStaging = false
            }
        } else {
            do {
                try fm.moveItem(at: stagingURL, to: destURL)
                shouldCleanupStaging = false
            } catch {
                throw InstallError.copyOrSwapFailed(
                    localized(
                        "移动应用到应用程序文件夹失败：\(error.localizedDescription)",
                        "Failed to move the application into Applications: \(error.localizedDescription)"
                    )
                )
            }
        }

        return InstallReceipt(
            installedURL: destURL,
            version: source.version,
            build: source.build,
            replacedPrevious: hadExisting,
            trashedPreviousURL: trashedURL
        )
    }

    static func verifyCodeSignature(at bundleURL: URL) throws {
        let result = runProcess(
            executable: "/usr/bin/codesign",
            arguments: ["--verify", "--deep", "--strict", bundleURL.path]
        )
        guard result.status == 0 else {
            throw InstallError.signatureVerificationFailed(
                localized(
                    "应用签名校验未通过，已停止安装。",
                    "The application code signature verification failed. Installation was stopped."
                )
            )
        }
    }

    private static func defaultQuitRunningApp(at bundleURL: URL, bundleIdentifier: String) throws {
        let targetCanonical = bundleURL.resolvingSymlinksInPath().standardizedFileURL
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).filter { app in
            app.bundleURL?.resolvingSymlinksInPath().standardizedFileURL == targetCanonical && !app.isTerminated
        }
        guard !running.isEmpty else { return }

        for app in running {
            guard app.terminate() else {
                throw InstallError.runningAppFailedToQuit(
                    localized(
                        "无法退出正在运行的 盏 · Fill，请先手动退出后再重试。",
                        "Could not quit the running copy of 盏 · Fill. Please quit it manually and try again."
                    )
                )
            }
        }

        let deadline = Date().addingTimeInterval(10.0)
        while Date() < deadline {
            if running.allSatisfy(\.isTerminated) { return }
            if Thread.isMainThread {
                RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.1))
            } else {
                Thread.sleep(forTimeInterval: 0.1)
            }
        }

        if !running.allSatisfy(\.isTerminated) {
            throw InstallError.runningAppFailedToQuit(
                localized(
                    "正在运行的 盏 · Fill 尚未退出。请先完成未保存操作并退出后重试，安装器不会强制关闭应用。",
                    "The running copy of 盏 · Fill did not quit in time. Please quit it and try again; the installer will not force-quit it."
                )
            )
        }
    }

    private struct ProcessOutput {
        let status: Int32
        let stderr: String
    }

    private static func runProcess(executable: String, arguments: [String]) -> ProcessOutput {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let errorPipe = Pipe()
        process.standardOutput = Pipe()
        process.standardError = errorPipe
        do {
            try process.run()
            let errData = errorPipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let errText = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return ProcessOutput(status: process.terminationStatus, stderr: errText)
        } catch {
            return ProcessOutput(status: -1, stderr: error.localizedDescription)
        }
    }
}
