import AppKit
import SwiftUI

/// Real AppKit hosting and synthetic content. No stores, account data,
/// network, accessibility permissions or foreground activation.
@MainActor
private final class Probe {
    var active: Set<Int> = []
    var jobs: [Int: Int] = [:]
    var starts: [Int: Int] = [:]
    var creations: [Int: Int] = [:]
    var clocks: [Int: Int] = [:]

    func page(_ id: Int, _ activity: PageActivity) -> AnyView {
        creations[id, default: 0] += 1
        return AnyView(
            PageTimeline(interval: 1) { now in
                Color.blue.overlay { Text(verbatim: String(id)) }
                    .onChange(of: now) { _, _ in self.clocks[id, default: 0] += 1 }
            }
            .onPageActivity(initial: true) { visible in
                if visible { self.active.insert(id) } else { self.active.remove(id) }
            }
            .pageTask {
                self.starts[id, default: 0] += 1
                self.jobs[id, default: 0] += 1
                defer { self.jobs[id, default: 0] -= 1 }
                do { try await Task.sleep(for: .seconds(60)) } catch {}
            }
            .environment(activity)
        )
    }
}

@main
@MainActor
struct PageTransitionChecks {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task {
            do {
                try await run()
                try await NavigationChecks.run()
                print("PASS · Mac 页面切换、后台暂停、单一点击目标与超时回收")
                exit(0)
            } catch {
                print("FAIL · \(error)")
                exit(1)
            }
        }
        app.run()
    }

    struct Failure: Error, CustomStringConvertible {
        let description: String
        init(_ message: String) { description = message }
    }

    static func run() async throws {
        let probe = Probe()
        let host = MacPageContainerViewController(cacheLifetime: .seconds(3), pageBuilder: probe.page)
        let frame = NSRect(x: (NSScreen.main?.frame.maxX ?? 800) - 2, y: 10, width: 532, height: 380)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = host
        window.setFrame(frame, display: true)
        window.orderBack(nil)
        defer { window.close() }

        func check(_ id: Int, _ title: String) async throws {
            for _ in 0..<100 {
                try await Task.sleep(for: .milliseconds(20))
                let slots = host.view.subviews
                let visible = slots.filter { !$0.isHidden }
                let point = NSPoint(x: host.view.bounds.midX, y: host.view.bounds.midY)
                let jobs = probe.jobs.filter { $0.value != 0 }
                if probe.active == [id], jobs == [id: 1], visible.count == 1,
                   let top = visible.first, top.frame == host.view.bounds,
                   top.layer?.animation(forKey: "tokenfield.page.fade") == nil,
                   slots.filter({ $0.hitTest(point) != nil }) == [top] {
                    print("✓ \(title) · 当前 \(id) · 保留 \(slots.count) · 活动任务 1")
                    return
                }
            }
            throw Failure("\(title) · 活跃页面 \(probe.active) · 任务 \(probe.jobs)")
        }

        host.show(page: 0, reduceMotion: false)
        try await check(0, "初次进入")
        for id in [10, 1, 4, 11, 3] {
            host.show(page: id, reduceMotion: true)
            try await check(id, "减少动态效果")
        }
        let starts = probe.starts
        host.show(page: 3, reduceMotion: false)
        try await check(3, "重复点击")
        guard starts == probe.starts else { throw Failure("重复点击重启了任务") }
        for id in [10, 0, 4, 3, 10, 3] {
            host.show(page: id, reduceMotion: false)
            try await Task.sleep(for: .milliseconds(35))
        }
        try await check(3, "连续折返")
        guard probe.creations[3] == 1 else { throw Failure("折返后重复创建页面") }
        window.setContentSize(NSSize(width: 676, height: 422))
        host.show(page: 10, reduceMotion: false)
        try await check(10, "窗口缩放")
        host.show(page: 0, reduceMotion: false)
        host.invalidatePages(notIn: [0, 3, 4])
        try await check(0, "移除正在退出的模块")
        guard host.view.subviews.count == 3 else { throw Failure("关闭模块后仍有残留页") }
        let ticks = probe.clocks[3]
        let count = probe.starts
        try await Task.sleep(for: .milliseconds(3350))
        try await check(0, "隐藏页按时释放")
        guard host.view.subviews.count == 2, ticks == probe.clocks[3], count == probe.starts,
              probe.clocks[0, default: 0] >= 2 else {
            throw Failure("回收数量、计时器或任务状态异常")
        }
    }
}

/// Exercise the real split-view boundary. Controller-only tests cannot detect
/// a detail shown on top of the entire host, or a missing jump in that detail.
@MainActor
private enum NavigationChecks {
    @Observable @MainActor
    final class Model {
        let selection = WorkspaceSelection()
        var page: Int { selection.page }
        var allowed: Set<Int> = [0, 3, 4, 11]
        var active: Set<Int> = []
        var detail: MacDetailRoute?
        var jump: ((Int) -> Void)?

        func select(_ id: Int) {
            selection.select(id)
        }
    }

    private struct TestWindow: View {
        @Bindable var model: Model

        var body: some View {
            NavigationSplitView { Text("切换页面") } detail: {
                MacPageStack(selection: model.selection, allowedPages: model.allowed, reduceMotion: false,
                             onJumpToTab: model.select, pageBuilder: { id in
                    AnyView(NavigationLink("使用指南", value: MacDetailRoute.gettingStartedGuide)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .onPageActivity(initial: true) { visible in
                            if visible { model.active.insert(id) } else { model.active.remove(id) }
                        })
                }, detailBuilder: { AnyView(Detail(model: model, route: $0)) })
            }
            .navigationSplitViewStyle(.balanced)
        }
    }

    private struct Detail: View {
        let model: Model
        let route: MacDetailRoute
        @Environment(\.tokenfieldJumpToTab) private var jump
        @Environment(\.dismiss) private var dismiss

        var body: some View {
            Text("详情")
                .onAppear {
                    model.detail = route
                    if let jump { model.jump = { [dismiss] id in dismiss(); jump(id) } }
                }
                .onDisappear {
                    if model.detail == route {
                        model.detail = nil
                        model.jump = nil
                    }
                }
        }
    }

    static func run() async throws {
        let model = Model()
        let frame = NSRect(x: (NSScreen.main?.frame.maxX ?? 800) - 2, y: 10, width: 830, height: 560)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: TestWindow(model: model))
        window.setFrame(frame, display: true)
        window.orderBack(nil)
        defer { window.close() }

        @MainActor func verify(_ name: String, _ page: Int, _ detail: MacDetailRoute? = nil) async throws {
            for _ in 0..<100 {
                try await Task.sleep(for: .milliseconds(25))
                let expected: Set<Int> = detail == nil ? [page] : []
                if model.page == page && model.active == expected && model.detail == detail
                    && model.selection.path.routes.last == detail && (detail == nil || model.jump != nil) && !window.isKeyWindow {
                    // Let the native push complete before the next simulated click.
                    try await Task.sleep(for: .milliseconds(430))
                    guard model.active == expected, model.detail == detail else { continue }
                    print("✓ \(name) · 当前 \(page) · 详情 \(detail != nil)")
                    return
                }
            }
            throw PageTransitionChecks.Failure("\(name) · 已选 \(model.page) · 显示 \(model.active) · 详情 \(String(describing: model.detail))")
        }
        try await verify("分栏初次进入", 0)
        model.select(3)
        try await verify("设置主页", 3)

        @MainActor func host(_ view: NSView?) -> MacPageContainerViewController? {
            guard let view else { return nil }
            if let controller = view.nextResponder as? MacPageContainerViewController { return controller }
            for child in view.subviews {
                if let found = host(child) { return found }
            }
            return nil
        }
        guard let column = host(window.contentView)?.view else { throw PageTransitionChecks.Failure("分栏内容未加载") }
        let point = column.convert(NSPoint(x: column.bounds.midX, y: column.bounds.midY), to: nil)
        for type: NSEvent.EventType in [.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 2, clickCount: 1, pressure: 1) else {
                throw PageTransitionChecks.Failure("无法构造本窗口的点击")
            }
            NSApp.postEvent(event, atStart: false)
        }
        try await verify("点击使用指南", 3, .gettingStartedGuide)
        model.jump?(4)
        try await verify("从指南跳转到活动", 4)
        model.select(3)
        try await verify("返回设置主页", 3)
        model.selection.path.routes = [.about]
        try await verify("菜单打开关于", 3, .about)
        model.select(4)
        try await verify("从关于切到活动", 4)
        model.select(3)
        try await verify("返回上次的关于页", 3, .about)
        model.select(3)
        try await verify("再次点击设置回到根页面", 3)
        model.select(11)
        model.selection.path.routes = [.privacy]
        try await verify("即将停用模块的详情", 11, .privacy)
        model.allowed.remove(11)
        try await verify("停用模块后返回概览", 0)
        model.allowed.insert(11)
        model.select(11)
        try await verify("重新打开模块从首页开始", 11)
        // Late native back writes must be scoped to the previous path.
        let selection = WorkspaceSelection()
        selection.select(3)
        selection.path.routes = [.about]
        let oldPath = selection.path
        selection.select(1)
        selection.path.routes = [.disclaimer, .pricingSources]
        oldPath.routes = []
        guard selection.path.routes == [.disclaimer, .pricingSources] else {
            throw PageTransitionChecks.Failure("旧页面的返回事件覆盖了当前页")
        }
        print("✓ 延迟返回不清除新页面的路径")
    }
}
