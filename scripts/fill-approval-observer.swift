import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

private let codexBundle = "com.openai.codex"
private let allows: Set<String> = [
    "allow once", "allow this conversation", "allow for this chat", "always allow",
    "允许一次", "仅此一次", "本次允许", "允许本次对话", "允许此对话", "始终允许",
    "允許一次", "僅此一次", "允許此對話", "允許這個對話", "一律允許",
]
private let denies: Set<String> = ["deny", "don't allow", "decline", "拒绝", "不允许", "拒絕", "不允許"]
private let approvalChips: Set<String> = [
    "awaiting approval", "needs approval", "waiting for approval",
    "等待批准", "待批准", "需要批准", "等待审批", "待审批", "需要审批",
    "等待核准", "待核准", "需要核准", "等候批准",
]

struct Snapshot: Encodable {
    var source: String
    var display: String
    var pending: Bool
    var observedAt = Int64(Date().timeIntervalSince1970 * 1_000)
}

private func displayState() -> String {
    guard CGSessionCopyCurrentDictionary() != nil else { return "unknown" }
    var count: UInt32 = 0
    var displays = [CGDirectDisplayID](repeating: 0, count: 64)
    guard CGGetOnlineDisplayList(UInt32(displays.count), &displays, &count) == .success else { return "unknown" }
    return displays.prefix(Int(count)).contains { CGDisplayIsAsleep($0) == 0 } ? "awake" : "asleep"
}

private func value(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
    var result: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success ? result : nil
}

private func label(_ element: AXUIElement, role: String) -> Set<String> {
    let fields = role == kAXStaticTextRole ? [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute]
        : [kAXTitleAttribute, kAXDescriptionAttribute]
    return Set(fields.compactMap { field in
        guard let text = value(element, field) as? String, text.utf8.count <= 120 else { return nil }
        return text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    })
}

private struct Surface {
    // These flags describe enabled controls, never text written inside a chat.
    var allowDepth: Int?
    var denyDepth: Int?
    var pending = false

    mutating func include(_ other: Self) {
        if let depth = other.allowDepth { allowDepth = min(allowDepth ?? depth, depth) }
        if let depth = other.denyDepth { denyDepth = min(denyDepth ?? depth, depth) }
        pending = pending || other.pending
    }
}

private struct Reader {
    var remaining = 3_000
    let deadline = ProcessInfo.processInfo.systemUptime + 1.8
    var incomplete = false

    mutating func scan(_ element: AXUIElement, depth: Int = 0, inNavigation: Bool = false) -> Surface {
        guard remaining > 0, depth <= 38, ProcessInfo.processInfo.systemUptime < deadline else {
            incomplete = true
            return .init()
        }
        remaining -= 1
        let role = value(element, kAXRoleAttribute) as? String ?? ""
        if [kAXTextAreaRole, kAXTextFieldRole, kAXMenuBarRole, kAXMenuRole].contains(role) { return .init() }
        let navigation = inNavigation || role == "AXLandmarkNavigation" || role == kAXOutlineRole
        var result = Surface()
        if role == kAXButtonRole, (value(element, kAXEnabledAttribute) as? Bool) != false {
            let labels = label(element, role: role)
            if !labels.isDisjoint(with: allows) { result.allowDepth = depth }
            if !labels.isDisjoint(with: denies) { result.denyDepth = depth }
        }
        if navigation, [kAXStaticTextRole, kAXImageRole].contains(role),
           !label(element, role: role).isDisjoint(with: approvalChips) {
            result.pending = true
        }

        let children = value(element, kAXChildrenAttribute) as? [AXUIElement] ?? []
        for child in children {
            result.include(scan(child, depth: depth + 1, inNavigation: navigation))
            if result.pending { return result }
        }
        if [kAXGroupRole, "AXDialog", "AXAlert"].contains(role),
           let allow = result.allowDepth, let deny = result.denyDepth,
           max(allow, deny) <= depth + 3 {
            result.pending = true
        }
        if [kAXWindowRole, "AXWebArea", "AXLandmarkNavigation"].contains(role) {
            result.allowDepth = nil
            result.denyDepth = nil
        }
        return result
    }
}

private func snapshot() -> Snapshot {
    let display = displayState()
    guard AXIsProcessTrusted() else { return .init(source: "permissionRequired", display: display, pending: false) }
    let running = NSRunningApplication.runningApplications(withBundleIdentifier: codexBundle)
    guard !running.isEmpty else { return .init(source: "codexClosed", display: display, pending: false) }
    var reader = Reader()
    var foundWindow = false
    for process in running {
        let app = AXUIElementCreateApplication(process.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.35)
        guard let windows = value(app, kAXWindowsAttribute) as? [AXUIElement], !windows.isEmpty else { continue }
        foundWindow = true
        if windows.contains(where: { reader.scan($0).pending }) {
            return .init(source: "ready", display: display, pending: true)
        }
    }
    return .init(source: foundWindow && !reader.incomplete ? "ready" : "unavailable", display: display, pending: false)
}

let arguments = Array(CommandLine.arguments.dropFirst())
if arguments == ["--request-access"] {
    let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
    _ = AXIsProcessTrustedWithOptions(options)
} else if arguments.count == 2, arguments[0] == "--watch" {
    umask(0o077)
    let destination = URL(fileURLWithPath: arguments[1])
    func publish() throws {
        try JSONEncoder().encode(snapshot()).write(to: destination, options: .atomic)
    }
    try publish()
    Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { _ in
        do { try publish() } catch { exit(EXIT_FAILURE) }
    }
    RunLoop.current.run()
} else {
    let result = try JSONEncoder().encode(snapshot())
    print(String(decoding: result, as: UTF8.self))
}
