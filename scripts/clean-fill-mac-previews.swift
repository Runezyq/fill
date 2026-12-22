import AppKit
import Foundation

let fm = FileManager.default
let home = fm.homeDirectoryForCurrentUser
let installed = URL(fileURLWithPath: "/Applications/盏 · Fill.app").resolvingSymlinksInPath()
let officialID = "app.fill.quota"
let previewPrefixes = [officialID + "."]
let localPreviewID = officialID + ".localrun"
let temporaryRoots = [
    URL(fileURLWithPath: "/private/tmp"),
    fm.temporaryDirectory,
    home.appendingPathComponent("Library/Caches/FillLocalPreview")
].map { $0.resolvingSymlinksInPath() }
let executables = ["FillMac", "FillDispatch"]
let ignored = Set([".git", ".Trash", "node_modules", ".venv", "ModuleCache.noindex", "Index.noindex",
                   "Intermediates.noindex", "SourcePackages", "workspaceStorage"])

struct AppInfo: Equatable {
    let id: String
    let version: String
    let build: String
    let executable: String

    init?(_ url: URL) {
        let info = url.appendingPathComponent("Contents/Info.plist")
        guard info.path == info.resolvingSymlinksInPath().path,
              let data = try? Data(contentsOf: info),
              let plist = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
              let id = plist["CFBundleIdentifier"] as? String,
              let executable = plist["CFBundleExecutable"] as? String, !executable.contains("/"),
              !["", ".", ".."].contains(executable) else { return nil }
        self.id = id
        self.version = plist["CFBundleShortVersionString"] as? String ?? ""
        self.build = plist["CFBundleVersion"] as? String ?? ""
        self.executable = executable
    }
}

func cleanupCandidate(_ url: URL, release: AppInfo) -> AppInfo? {
    guard url.pathExtension.lowercased() == "app", url.path != installed.path,
          (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false,
          let info = AppInfo(url) else { return nil }
    if previewPrefixes.contains(where: info.id.hasPrefix) { return info }
    guard info.id == officialID, executables.contains(info.executable), !info.version.isEmpty,
          info.version.compare(release.version, options: .numeric) != .orderedDescending,
          info.version != release.version || info.build.compare(release.build, options: .numeric) != .orderedDescending else { return nil }
    return info
}

func scan(_ roots: [URL], release: AppInfo) -> [URL: AppInfo] {
    var found: [URL: AppInfo] = [:]
    for root in roots {
        guard let entries = fm.enumerator(atPath: root.path) else { continue }
        for case let relative as String in entries {
            let url = root.appendingPathComponent(relative)
            if ignored.contains(url.lastPathComponent) { entries.skipDescendants(); continue }
            if root.path == "/Applications" && relative.contains("/") { entries.skipDescendants(); continue }
            guard url.pathExtension.lowercased() == "app" else { continue }
            entries.skipDescendants()
            let canonical = url.resolvingSymlinksInPath()
            if canonical.path == url.path, let info = cleanupCandidate(canonical, release: release) {
                found[canonical] = info
            }
        }
    }
    return found
}

func quit(_ app: NSRunningApplication) -> Bool {
    if app.isTerminated { return true }
    guard app.terminate() else { return false }
    let deadline = Date().addingTimeInterval(8)
    while !app.isTerminated && Date() < deadline {
        _ = RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.1))
    }
    return app.isTerminated
}

func quit(_ url: URL) -> Bool {
    let matches = NSWorkspace.shared.runningApplications.filter { $0.bundleURL?.resolvingSymlinksInPath().path == url.path }
    return matches.allSatisfy { quit($0) }
}

func retiredPreviewPath(_ app: NSRunningApplication) -> URL? {
    guard app.bundleIdentifier == localPreviewID, !app.isTerminated,
          let url = app.bundleURL?.resolvingSymlinksInPath(),
          url.lastPathComponent == "Fill 临时验收.app", !fm.fileExists(atPath: url.path) else { return nil }
    let directory = url.deletingLastPathComponent()
    guard directory.lastPathComponent.hasPrefix("fill-local-preview.") || directory.lastPathComponent.hasPrefix("run."),
          temporaryRoots.contains(where: { $0.path == directory.deletingLastPathComponent().path }) else { return nil }
    return url
}

// A local upgrade can retain its existing container identity. It can be a
// reference for a read-only scan, never authority to trash an installation.
func acceptsInstallation(_ app: AppInfo, for args: [String]) -> Bool {
    guard !app.version.isEmpty else { return false }
    if app.id == officialID { return true }
    guard args == ["--scan"], app.executable == "FillMac", !app.build.isEmpty,
          let store = Bundle(url: installed)?.object(forInfoDictionaryKey: "FillExistingStore") as? String,
          !store.isEmpty else { return false }
    return true
}

let args = Array(CommandLine.arguments.dropFirst())
guard args == ["--scan"] || args == ["--trash"],
      let release = AppInfo(installed), acceptsInstallation(release, for: args) else {
    fputs("需要先安装 盏 · Fill 正式版。用法：swift scripts/clean-fill-mac-previews.swift --scan 或 --trash\n", stderr)
    exit(2)
}

let roots = temporaryRoots + [URL(fileURLWithPath: "/Applications"), URL(fileURLWithPath: "/Users/Shared")] +
    ["Applications", "Desktop", "Documents/Codex", "Downloads", "Library/Developer/Xcode/DerivedData"].map { home.appendingPathComponent($0) }
let candidates = scan(Set(roots.map { $0.resolvingSymlinksInPath() }).sorted { $0.path < $1.path }, release: release)
var removed = 0
var failed = 0
for app in NSWorkspace.shared.runningApplications {
    guard let path = retiredPreviewPath(app) else { continue }
    if args == ["--scan"] {
        print("残留验收进程 PID \(app.processIdentifier)\t\(path.path)")
    } else if quit(app) {
        print("已退出残留验收进程 PID \(app.processIdentifier)")
    } else {
        fputs("无法退出残留验收进程 PID \(app.processIdentifier)\n", stderr)
        failed += 1
    }
}
for (url, info) in candidates.sorted(by: { $0.key.path < $1.key.path }) {
    if args == ["--scan"] {
        print("\(info.id)\t\(info.version)\t\(url.path)")
        continue
    }
    guard quit(url), cleanupCandidate(url, release: release) == info else {
        fputs("跳过正在退出或已变化的副本：\(url.path)\n", stderr)
        failed += 1
        continue
    }
    do {
        try fm.trashItem(at: url, resultingItemURL: nil)
        print("已移到废纸篓：\(url.path)")
        removed += 1
    } catch {
        fputs("无法移到废纸篓：\(url.path)（\(error.localizedDescription)）\n", stderr)
        failed += 1
    }
}
print("安装版 \(release.version)（\(release.build)）；找到 \(candidates.count) 个副本，移走 \(removed) 个，失败 \(failed) 个。")
if failed > 0 { exit(1) }
