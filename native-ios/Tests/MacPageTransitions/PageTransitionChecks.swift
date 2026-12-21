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
                try checkSourceMenu()
                try await checkNativeControls()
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

    static func checkNativeControls() async throws {
        @MainActor final class Values {
            var input = ""
            var submits = 0
            var choice = 0
            var writes: [Int] = []
        }
        let state = Values()
        let original = NSImage(size: .init(width: 512, height: 512))
        let view = NSHostingView(rootView: VStack {
            AgentSearchField(placeholder: "Search", query: Binding(get: { state.input }, set: { state.input = $0 })) {
                state.submits += 1
            }
            AgentSegments(items: [.init(value: 0, label: "Codex", image: original),
                                  .init(value: 1, label: "GPT", image: nil)],
                          selection: Binding(get: { state.choice }, set: { state.choice = $0; state.writes.append($0) }))
                .frame(width: 300, height: 38)
        }.frame(width: 360, height: 130))
        let rect = NSRect(x: (NSScreen.main?.frame.maxX ?? 800) - 2, y: 10, width: 360, height: 130)
        let window = NSWindow(contentRect: rect, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderBack(nil)
        defer { window.close() }
        view.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(90))
        func find<T: NSView>(_ type: T.Type, in current: NSView) -> T? {
            if let result = current as? T { return result }
            for child in current.subviews {
                if let result = find(type, in: child) { return result }
            }
            return nil
        }
        guard let field = find(NSSearchField.self, in: view),
              let delegate = field.delegate as? AgentSearchField.Coordinator,
              field.recentsAutosaveName == nil, field.maximumRecents == 0 else {
            throw Failure("Expected a native search field without history")
        }
        field.stringValue = "代码"
        delegate.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        guard state.input == "代码", state.submits == 0 else { throw Failure("Typing should only filter") }
        let editor = NSTextView()
        guard delegate.control(field, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))),
              state.submits == 1 else { throw Failure("Return did not open exactly one result") }
        field.stringValue = ""
        _ = field.sendAction(field.action, to: field.target)
        guard state.input.isEmpty, state.submits == 1 else { throw Failure("Clear submitted a search") }
        guard find(NSSegmentedControl.self, in: view) == nil, original.size.width == 512 else {
            throw Failure("Selection must use the glass rail and preserve the original image")
        }
        // Post only to our test window. Real events exercise SwiftUI hit testing,
        // including releases over a different segment and reselecting the same one.
        func pointer(_ kind: NSEvent.EventType, _ x: CGFloat) throws {
            guard let event = NSEvent.mouseEvent(with: kind, location: CGPoint(x: x, y: 49),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                pressure: kind == .leftMouseUp ? 0 : 1) else { throw Failure("Could not build event") }
            NSApp.postEvent(event, atStart: false)
        }
        for _ in 0..<2 {
            try pointer(.leftMouseDown, 250)
            try await Task.sleep(for: .milliseconds(60))
            try pointer(.leftMouseUp, 250)
            try await Task.sleep(for: .milliseconds(110))
        }
        guard state.writes == [1] else { throw Failure("Reselection wrote \(state.writes)") }
        try pointer(.leftMouseDown, 250)
        try await Task.sleep(for: .milliseconds(70))
        try pointer(.leftMouseDragged, 103)
        try await Task.sleep(for: .milliseconds(70))
        guard state.writes == [1] else { throw Failure("Dragging committed a preview") }
        try pointer(.leftMouseUp, 103)
        try await Task.sleep(for: .milliseconds(120))
        guard state.writes == [1, 0], original.size.width == 512 else {
            throw Failure("Drag should commit once without changing the source logo: \(state.writes)")
        }
        for count in 2...5 {
            let width = CGFloat(count * 60)
            for index in 0..<count {
                let x = 30 + CGFloat(index * 60)
                for rtl in [false, true] {
                    let value = GlassTrack.position(x: rtl ? width - x : x, width: width, count: count, rtl: rtl)
                    guard Int(value.rounded()) == index else { throw Failure("Incorrect segment in mirrored rail") }
                }
            }
            guard GlassTrack.position(x: -30, width: width, count: count, rtl: false) == 0,
                  GlassTrack.position(x: width + 50, width: width, count: count, rtl: false) == CGFloat(count-1),
                  GlassTrack.position(x: 3, width: 0, count: count, rtl: true) == 0 else {
                throw Failure("Drag must stay within the first and last segments")
            }
        }
        print("PASS · 原生搜索、回车与清空。玻璃滑块点击和拖动各提交一次，保留图标尺寸，双向布局与边界通过")
    }

    static func checkSourceMenu() throws {
        // Use real AppKit images, including a full-size bitmap. A symbol alone
        // cannot reproduce the native menu's image-size regression.
        func height<M: View>(_ title: String, _ mark: M) -> CGFloat {
            let menu = OverviewSourceMenu(title: title) {
                mark
            } items: {
                Button("All") {}
            }
            let host = NSHostingView(rootView: menu.frame(width: 160))
            return host.fittingSize.height
        }
        let normal = height("All", Image(systemName: "square.stack.3d.up"))
        guard normal >= 16, normal <= 34 else { throw Failure("Unexpected menu height: \(normal)") }
        for (title, side) in [("Codex", 256), ("DeepSeek Harness", 512)] {
            let image = NSImage(size: NSSize(width: side, height: side))
            let selected = height(title, Image(nsImage: image).resizable().scaledToFit().frame(width: 19, height: 19))
            guard abs(normal - selected) < 0.5 else {
                throw Failure("Source filter moved for \(title): \(normal) → \(selected)")
            }
        }
        print("PASS · 来源菜单切换图标与长名称时高度保持 \(normal) pt")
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
                   top.layer?.animation(forKey: "fill.page.fade") == nil,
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
        @Environment(\.fillJumpToTab) private var jump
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
