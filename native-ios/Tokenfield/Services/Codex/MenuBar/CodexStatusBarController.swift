#if os(macOS)
import AppKit
import TokenfieldCore

/// A native status item, created after the main window rather than on the launch path.
@MainActor
final class CodexStatusBarController: NSObject, NSMenuDelegate {
    private static let panelWidth: CGFloat = 276
    private static let inset: CGFloat = 14
    private let navigation: CodexNotificationNavigation
    let preferences: CodexMenuBarPreferences
    var onRequestRefresh: ((Bool) -> Void)?
    var onEnsureMainWindow: (() -> Void)?
    private var item: NSStatusItem?
    private var monitorsActivity = true
    private var snapshot: CodexMonitorSnapshot?
    private var apiSpend: CodexAPISpend?
    private var notices: [SharedUsageNotice] = []
    private var codexAction: String? {
        guard let spend = apiSpend, connected else { return nil }
        let now = Date()
        let sessions = (snapshot?.sessions ?? []).filter { $0.modelProvider == spend.route.provider }
        if sessions.contains(where: { $0.phase(at: now) == .waitingForApproval }) { return "待审批" }
        if sessions.contains(where: { $0.phase(at: now) == .waitingForInput }) { return "待回复" }
        let latest = sessions.filter { $0.phase(at: now) == .running }.max {
            ($0.lastActivityAt ?? .distantPast) < ($1.lastActivityAt ?? .distantPast)
        }
        guard let latest else { return nil }
        return latest.activities.last?.kind.capsuleLabel ?? "执行中"
    }
    private var connected = false
    private var antigravitySnapshot: AntigravityMonitorSnapshot?
    private var antigravityConnected = false
    private var antigravityReport: AntigravityQuotaReport?
    var logoProvider: (() -> NSImage?)?
    private var logoObserver: NSObjectProtocol?
    private var lastLogo: NSImage?
    private var lastUsesLogo = false
    private var claudeCodeSnapshot: ClaudeCodeMonitorSnapshot?
    private var claudeCodeConnected = false
    private var accountUsage = SharedUsageSummary()
    private var startup: Task<Void, Never>?
    private var animation: Timer?
    private var quotaExpiry: Timer?
    private var menuIsOpen = false
    private var lastSummary: CodexStatusSummary?
    private var systemActivityIsActive = false
    private var liveCapsuleIsActive = false
    private var lastShowsTaskIndicator: Bool?
    private var accessibilityObserver: NSObjectProtocol?
    private var terminationObserver: NSObjectProtocol?

    init(navigation: CodexNotificationNavigation) {
        self.navigation = navigation
        preferences = CodexMenuBarPreferences()
        super.init()
        preferences.onChange = { [weak self] in self?.refresh(force: true) }
    }

    init(navigation: CodexNotificationNavigation, preferences: CodexMenuBarPreferences) {
        self.navigation = navigation
        self.preferences = preferences
        super.init()
        preferences.onChange = { [weak self] in self?.refresh(force: true) }
    }

    func startAfterWindow() {
        guard Bundle.main.bundleIdentifier != "app.fill.quota.localrun",
              !liveCapsuleIsActive, item == nil, startup == nil else { return }
        startup = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.startup = nil
            self.install()
        }
    }

    func update(monitorsActivity: Bool = true, snapshot: CodexMonitorSnapshot?, connected: Bool, apiSpend: CodexAPISpend? = nil, notices: [SharedUsageNotice] = [], accountUsage: SharedUsageSummary = .init(),
                antigravitySnapshot: AntigravityMonitorSnapshot? = nil, antigravityConnected: Bool = false,
                antigravityReport: AntigravityQuotaReport? = nil,
                claudeCodeSnapshot: ClaudeCodeMonitorSnapshot? = nil, claudeCodeConnected: Bool = false) {
        self.monitorsActivity = monitorsActivity
        self.apiSpend = apiSpend
        self.notices = notices
        self.snapshot = snapshot
        self.connected = connected
        self.accountUsage = accountUsage
        self.antigravitySnapshot = antigravitySnapshot
        self.antigravityConnected = antigravityConnected
        self.antigravityReport = antigravityReport ?? (antigravityConnected ? antigravitySnapshot?.quotaReport : nil)
        self.claudeCodeSnapshot = claudeCodeSnapshot
        self.claudeCodeConnected = claudeCodeConnected
        refresh()
    }

    /// Called only after the system reports an active activity, not when a request is submitted.
    func setSystemActivityActive(_ active: Bool) {
        guard systemActivityIsActive != active else { return }
        systemActivityIsActive = active
        refresh()
    }

    func setLiveCapsuleActive(_ active: Bool) {
        guard liveCapsuleIsActive != active else { return }
        liveCapsuleIsActive = active
        if active {
            stop()
        } else {
            startAfterWindow()
        }
    }

    private func install() {
        guard !liveCapsuleIsActive, item == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        item.button?.setAccessibilityIdentifier("codex.statusitem")
        self.item = item
        accessibilityObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in Task { @MainActor in self?.refresh(force: true) } }
        logoObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.logoProvider?() !== self.lastLogo else { return }
                self.refresh(force: true)
            }
        }
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in Task { @MainActor in self?.stop() } }
        refresh(force: true)
    }

    private func refresh(force: Bool = false) {
        guard let button = item?.button else { return }
        let summary = makeSummary(now: Date())
        let showsTaskIndicator = monitorsActivity && !systemActivityIsActive
        let logo = logoProvider?()
        // The fallback ring is useful when monitoring is off or there is no Codex source.
        let usesLogo = logo != nil && monitorsActivity && (connected || apiSpend != nil)
        let animate = !usesLogo && showsTaskIndicator && summary.phase == .running &&
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && !menuIsOpen
        if animate && animation == nil {
            let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.refresh(force: true) }
            }
            timer.tolerance = 0.03
            RunLoop.main.add(timer, forMode: .common)
            animation = timer
        } else if !animate {
            animation?.invalidate()
            animation = nil
        }
        let summaryChanged = lastSummary != summary
        let action = (monitorsActivity && preferences.fields.contains(.task) ? codexAction : nil) ?? ""
        let title = action + (notices.isEmpty ? "" : " · 用量提醒")
        let metadataChanged = summaryChanged || lastShowsTaskIndicator != showsTaskIndicator || button.title != title
        guard force || metadataChanged || logo !== lastLogo || usesLogo != lastUsesLogo else { return }
        lastLogo = logo
        lastUsesLogo = usesLogo
        if metadataChanged {
            lastSummary = summary
            lastShowsTaskIndicator = showsTaskIndicator
            if summaryChanged { scheduleQuotaExpiry(summary) }
            button.title = title
            button.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
            item?.length = title.isEmpty ? 22 : NSStatusItem.variableLength

            let label = Self.statusItemLabel(summary: summary, showsTaskIndicator: showsTaskIndicator)
            button.toolTip = label
            button.setAccessibilityLabel(label)
        }
        if usesLogo {
            button.image = logo
        } else if summary.activeTaskState == nil && !summary.hasFiveHourWindow && summary.weekly == nil {
            button.image = FillDrawing.template(nil)
        } else {
            button.image = Self.image(summary: summary, animate: animate,
                highContrast: NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast,
                showsTaskIndicator: showsTaskIndicator)
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        menuIsOpen = true
        refresh(force: true)
        onRequestRefresh?(false)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let now = Date()
        let summary = makeSummary(now: now)
        let fields = preferences.fields
        for notice in notices { addInfo(notice.text, to: menu) }
        guard monitorsActivity else {
            if let apiSpend {
                addInfo("Codex · " + apiSpend.route.name, to: menu)
                addInfo("今日 \(apiSpend.tokenLabel) Token · \(apiSpend.amountLabel)", to: menu)
                menu.addItem(.separator())
            }
            addAction("打开 Fill", selector: #selector(openWorkspace), to: menu)
            addAction("设置…", selector: #selector(openSettings), to: menu)
            menu.addItem(.separator())
            addAction("退出 盏 · Fill", selector: #selector(quit), to: menu)
            return
        }
        if let apiSpend {
            addInfo("Codex · \(apiSpend.route.name)", font: .preferredFont(forTextStyle: .headline), to: menu)
            addInfo("今日 \(apiSpend.tokenLabel) Token · \(apiSpend.amountLabel) · \(apiSpend.source.rawValue)", to: menu)
            if fields.contains(.task), let codexAction { addInfo(codexAction, to: menu) }
        } else {
            addInfo("Codex 额度", font: .preferredFont(forTextStyle: .headline), to: menu)
            let hasQuota = summary.fiveHour != nil || summary.weekly != nil
            let showsFiveHour = summary.hasFiveHourWindow && fields.contains(.fiveHour)
            let showsWeekly = hasQuota && fields.contains(.weekly)
            if fields.contains(.fiveHour) || fields.contains(.weekly) {
                if !hasQuota {
                    addInfo(connected ? "暂无额度数据" : "本机 Codex 尚未连接", to: menu)
                }
                if showsFiveHour {
                    addWindow(summary.fiveHour, title: "5 小时", fields: fields, now: now, to: menu)
                }
                if showsWeekly {
                    addWindow(summary.weekly, title: "周限额", fields: fields, now: now, to: menu)
                }
            }
            if fields.contains(.reportedAt), !showsFiveHour, !(showsWeekly && summary.weekly != nil),
               let latest = [summary.fiveHour, summary.weekly].compactMap({ $0 }).max(by: {
                   $0.observation.observedAt < $1.observation.observedAt
               }) {
                addInfo(Self.observationText(latest, now: now), to: menu)
            }
        }
        if let report = antigravityReport?.at(now) {
            menu.addItem(.separator())
            addInfo("Antigravity 剩余额度", font: .systemFont(ofSize: 13, weight: .semibold), to: menu)
            for issue in report.problems { addInfo(issue.message, to: menu) }
            for pool in report.pools where pool.fiveHour.sample != nil || pool.weekly.sample != nil {
                addInfo(pool.title, font: .systemFont(ofSize: 12, weight: .medium), to: menu)
                for kind in AntigravityQuotaReport.Window.allCases {
                    let cell = pool[kind]
                    let label = kind == .fiveHour ? "5 小时" : "7 天"
                    guard let sample = cell.sample else {
                        addInfo(label + " · 未上报", to: menu)
                        continue
                    }
                    let value = (cell.lastKnown ? "上次 " : "") + AntigravityQuotaReport.percent(sample.remaining)
                    let note = cell.lastKnown ? Self.shortDate(sample.observedAt, relativeTo: now) + " 读取"
                        : sample.resetsAt.map { Self.shortDate($0, relativeTo: now) + " 重置" } ?? "暂无重置时间"
                    addInfo("\(label) \(value) · \(note)", to: menu)
                }
            }
            if let agyQuota = antigravitySnapshot?.quotaBridge, let time = agyQuota.updatedAt,
               Calendar.current.isDate(time, inSameDayAs: now), let today = agyQuota.todayUsage, today.effectiveTotalTokens > 0 {
                let sessionText = agyQuota.currentSession.map { "本轮 \(AntigravityQuotaBridgeSnapshot.formatTokens($0.effectiveTotalTokens)) · " } ?? ""
                addInfo("\(sessionText)今日 \(AntigravityQuotaBridgeSnapshot.formatTokens(today.effectiveTotalTokens)) tok（\(today.requests) 次）", to: menu)
            }
        }
        if fields.contains(.task), apiSpend == nil {
            if fields.contains(.fiveHour) || fields.contains(.weekly) { menu.addItem(.separator()) }
            addInfo(summary.taskDescription, to: menu)
        }
        if fields.contains(.actions) {
            menu.addItem(.separator())
            if onRequestRefresh != nil { addAction("刷新额度", selector: #selector(refreshQuota), to: menu) }
            addAction("打开 Codex 看板", selector: #selector(openDashboard), to: menu)
            addAction("查看额度趋势", selector: #selector(openTrends), to: menu)
            addAction("额度提醒…", selector: #selector(openAlerts), to: menu)
            addDisplayMenu(to: menu)
            menu.addItem(.separator())
            addAction("退出 盏 · Fill", selector: #selector(quit), to: menu)
        }
    }

    func menuDidClose(_ menu: NSMenu) { menuIsOpen = false; refresh(force: true) }

    private func makeSummary(now: Date) -> CodexStatusSummary {
        .make(snapshot: snapshot, connected: connected, accountUsage: accountUsage,
              antigravitySnapshot: antigravitySnapshot, antigravityConnected: antigravityConnected,
              claudeCodeSnapshot: claudeCodeSnapshot, claudeCodeConnected: claudeCodeConnected, now: now)
    }

    private func scheduleQuotaExpiry(_ summary: CodexStatusSummary) {
        quotaExpiry?.invalidate()
        quotaExpiry = nil
        let deadlines = [summary.fiveHour, summary.weekly].compactMap { $0 }.filter(\.isCurrent).map(\.validUntil)
        guard let deadline = deadlines.min() else { return }
        let timer = Timer(fire: deadline, interval: 0, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        quotaExpiry = timer
    }

    private func addInfo(_ text: String, font: NSFont = .systemFont(ofSize: 12), to menu: NSMenu) {
        let row = NSMenuItem(title: text, action: nil, keyEquivalent: "")
        row.isEnabled = false
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = font
        label.textColor = .labelColor
        let width = Self.panelWidth - 2 * Self.inset
        let height = max(18, label.sizeThatFits(NSSize(width: width, height: .greatestFiniteMagnitude)).height)
        let view = NSView(frame: NSRect(x: 0, y: 0, width: Self.panelWidth, height: height + 8))
        label.frame = NSRect(x: Self.inset, y: 4, width: width, height: height)
        view.addSubview(label)
        row.view = view
        menu.addItem(row)
    }

    private func addWindow(_ reading: CodexStatusSummary.QuotaReading?, title: String,
                           fields: Set<CodexMenuBarPreferences.Field>, now: Date, to menu: NSMenu) {
        guard let reading else {
            addInfo("\(title) · 暂无数据", to: menu)
            return
        }
        let observation = reading.observation
        let value = (reading.isCurrent ? "" : "上次 ") + Self.percent(observation.remaining)
        let label = reading.isCurrent ? title + "剩余" : title
        var details: [String] = []
        if reading.isCurrent, fields.contains(.nextReset) {
            details.append(observation.resetsAt.map { "\(Self.shortDate($0, relativeTo: now)) 重置" } ?? "重置时间待定")
        }
        if !reading.isCurrent || fields.contains(.reportedAt) {
            details.append(Self.observationText(reading, now: now))
        }
        let spokenValue = reading.isCurrent ? "剩余 " + value : value
        let description = ([title, spokenValue] + details).joined(separator: " · ")
        let row = NSMenuItem(title: description, action: nil, keyEquivalent: "")
        row.isEnabled = false

        let width = Self.panelWidth - 2 * Self.inset
        let height = 39 + (reading.isCurrent ? 9 : 0) + CGFloat(details.count * 16)
        let view = NSView(frame: NSRect(x: 0, y: 0, width: Self.panelWidth, height: height))
        view.setAccessibilityRole(.staticText)
        view.setAccessibilityLabel(description)
        view.setAccessibilityElement(true)

        let titleLabel = NSTextField(labelWithString: label)
        titleLabel.font = .systemFont(ofSize: 12, weight: .medium)
        titleLabel.frame = NSRect(x: Self.inset, y: height - 28, width: width / 2, height: 18)
        view.addSubview(titleLabel)

        let valueLabel = NSTextField(labelWithString: value)
        valueLabel.font = .monospacedDigitSystemFont(ofSize: reading.isCurrent ? 21 : 15, weight: .semibold)
        valueLabel.textColor = reading.isCurrent ? .labelColor : .secondaryLabelColor
        valueLabel.alignment = .right
        valueLabel.frame = NSRect(x: Self.inset + width / 2, y: height - 32, width: width / 2, height: 26)
        view.addSubview(valueLabel)

        var detailY = height - 32
        if reading.isCurrent {
            let progress = QuotaProgress(frame: NSRect(x: Self.inset, y: detailY - 4, width: width, height: 3),
                                         remaining: observation.remaining)
            view.addSubview(progress)
            detailY -= 9
        }
        for text in details {
            detailY -= 16
            let detail = NSTextField(labelWithString: text)
            detail.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            detail.textColor = .secondaryLabelColor
            detail.frame = NSRect(x: Self.inset, y: detailY, width: width, height: 15)
            view.addSubview(detail)
        }
        for subview in view.subviews { subview.setAccessibilityElement(false) }
        row.view = view
        menu.addItem(row)
    }

    private final class QuotaProgress: NSView {
        let remaining: Double

        init(frame: NSRect, remaining: Double) {
            self.remaining = remaining
            super.init(frame: frame)
        }

        required init?(coder: NSCoder) { nil }

        override func draw(_ dirtyRect: NSRect) {
            NSColor.separatorColor.setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 1.5, yRadius: 1.5).fill()
            let fill = NSRect(x: 0, y: 0, width: bounds.width * remaining / 100, height: bounds.height)
            if fill.width > 0 {
                (remaining <= 20 ? NSColor.systemOrange : .controlAccentColor).setFill()
                NSBezierPath(roundedRect: fill, xRadius: 1.5, yRadius: 1.5).fill()
            }
        }
    }
    private func addAction(_ title: String, selector: Selector, to menu: NSMenu) {
        let row = NSMenuItem(title: title, action: selector, keyEquivalent: "")
        row.target = self
        menu.addItem(row)
    }
    private func addDisplayMenu(to menu: NSMenu) {
        let submenu = NSMenu(title: "下拉面板显示")
        submenu.autoenablesItems = false
        for mode in CodexMenuBarPreferences.Mode.allCases {
            let row = NSMenuItem(title: mode.title, action: #selector(changeMode(_:)), keyEquivalent: "")
            row.target = self
            row.representedObject = mode.rawValue
            row.state = preferences.mode == mode ? .on : .off
            submenu.addItem(row)
        }
        submenu.addItem(.separator())
        addAction("设置显示内容…", selector: #selector(openSettings), to: submenu)

        let row = NSMenuItem(title: submenu.title, action: nil, keyEquivalent: "")
        menu.addItem(row)
        row.submenu = submenu
    }
    @objc private func changeMode(_ row: NSMenuItem) {
        guard let rawValue = row.representedObject as? String,
              let mode = CodexMenuBarPreferences.Mode(rawValue: rawValue) else { return }
        preferences.mode = mode
    }
    @objc private func openWorkspace() { onEnsureMainWindow?() }
    @objc private func openDashboard() { onEnsureMainWindow?(); navigation.openQuota() }
    @objc private func openDispatch() { onEnsureMainWindow?(); navigation.openDispatch() }
    @objc private func openAlerts() { onEnsureMainWindow?(); navigation.openAlerts() }
    @objc private func openTrends() { onEnsureMainWindow?(); navigation.openTrends() }
    @objc private func openSettings() { onEnsureMainWindow?(); navigation.openSettings() }
    @objc private func refreshQuota() { onRequestRefresh?(true) }
    @objc private func quit() { NSApp.terminate(nil) }

    private static func percent(_ value: Double) -> String { (value / 100).formatted(.percent.precision(.fractionLength(0...1))) }
    private static func observationText(_ reading: CodexStatusSummary.QuotaReading, now: Date) -> String {
        let source = reading.source == .account ? "查询" : "上报"
        return "\(shortDate(reading.observation.observedAt, relativeTo: now)) \(source)"
    }
    private static func shortDate(_ date: Date, relativeTo now: Date) -> String {
        if Calendar.current.isDate(date, inSameDayAs: now) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        return date.formatted(.dateTime.month(.defaultDigits).day().hour().minute())
    }
    static func statusItemLabel(summary: CodexStatusSummary, showsTaskIndicator: Bool) -> String {
        var parts: [String] = []
        for (title, reading) in [("5 小时", summary.fiveHour), ("周限额", summary.weekly)] {
            if let reading {
                parts.append("\(title)\(reading.isCurrent ? "剩余" : "上次") \(percent(reading.observation.remaining))")
            }
        }
        if parts.isEmpty { parts.append("暂无额度数据") }
        if showsTaskIndicator { parts.append(summary.taskDescription) }
        return (["Fill"] + parts).joined(separator: "，")
    }

    static func image(summary: CodexStatusSummary, animate: Bool, highContrast: Bool, showsTaskIndicator: Bool = true) -> NSImage {
        let context = CGContext(data: nil, width: 44, height: 44, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.scaleBy(x: 2, y: 2)
        context.translateBy(x: 11, y: 11)
        if summary.hasFiveHourWindow {
            drawRing(context, radius: 7.2, window: summary.fiveHour, highContrast: highContrast)
            drawRing(context, radius: 4.8, window: summary.weekly, highContrast: highContrast)
        } else {
            drawRing(context, radius: 7.2, window: summary.weekly, highContrast: highContrast)
        }
        if showsTaskIndicator { drawTask(context, phase: summary.phase, animate: animate) }
        let image = NSImage(cgImage: context.makeImage()!, size: NSSize(width: 22, height: 22))
        image.isTemplate = true
        return image
    }

    private static func drawRing(_ context: CGContext, radius: CGFloat, window: CodexStatusSummary.QuotaReading?, highContrast: Bool) {
        context.saveGState()
        context.setLineCap(.round)
        context.setLineWidth(1.2)
        context.setStrokeColor(CGColor(gray: 0, alpha: highContrast ? 0.65 : 0.3))
        if window?.isCurrent != true { context.setLineDash(phase: 0, lengths: [1.2, 1.8]) }
        context.strokeEllipse(in: CGRect(x: -radius, y: -radius, width: radius * 2, height: radius * 2))
        context.setLineDash(phase: 0, lengths: [])
        context.setStrokeColor(CGColor(gray: 0, alpha: 1))
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        if let window, window.isCurrent, window.observation.remaining > 0 {
            let remaining = window.observation.remaining
            context.addArc(center: .zero, radius: radius, startAngle: .pi / 2,
                           endAngle: .pi / 2 - 2 * .pi * remaining / 100, clockwise: true)
            context.strokePath()
        }
        context.restoreGState()
    }

    private static func drawTask(_ context: CGContext, phase: CodexTaskPhase, animate: Bool) {
        context.saveGState()
        context.setLineCap(.round)
        context.setStrokeColor(CGColor(gray: 0, alpha: 1))
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.setLineWidth(1.25)
        switch phase {
        case .running:
            if animate {
                let angle = -ProcessInfo.processInfo.systemUptime * 4.5
                context.addArc(center: .zero, radius: 2.4, startAngle: angle, endAngle: angle + .pi * 1.25, clockwise: false)
                context.strokePath()
            } else {
                context.fillEllipse(in: CGRect(x: -1.5, y: -1.5, width: 3, height: 3))
            }
        case .waitingForApproval:
            context.move(to: CGPoint(x: 0, y: 2.7)); context.addLine(to: CGPoint(x: 0, y: -0.5)); context.strokePath()
            context.fillEllipse(in: CGRect(x: -0.7, y: -3, width: 1.4, height: 1.4))
        case .waitingForInput:
            context.addPath(CGPath(roundedRect: CGRect(x: -2.8, y: -1.7, width: 5.6, height: 4.2), cornerWidth: 0.9, cornerHeight: 0.9, transform: nil))
            context.move(to: CGPoint(x: -1.3, y: -1.7)); context.addLine(to: CGPoint(x: -2, y: -3)); context.strokePath()
        case .completed:
            context.move(to: CGPoint(x: -2.6, y: 0)); context.addLine(to: CGPoint(x: -0.7, y: -2))
            context.addLine(to: CGPoint(x: 2.8, y: 2)); context.strokePath()
        case .stopped:
            context.fill(CGRect(x: -1.8, y: -1.8, width: 3.6, height: 3.6))
        case .quiet:
            context.strokeEllipse(in: CGRect(x: -1.3, y: -1.3, width: 2.6, height: 2.6))
        case .unknown:
            context.addArc(center: CGPoint(x: 0, y: 1.3), radius: 1.6, startAngle: .pi, endAngle: -.pi / 2, clockwise: true)
            context.addLine(to: CGPoint(x: 0, y: -0.8)); context.strokePath()
            context.fillEllipse(in: CGRect(x: -0.6, y: -3, width: 1.2, height: 1.2))
        }
        context.restoreGState()
    }

    private func stop() {
        startup?.cancel()
        startup = nil
        animation?.invalidate(); animation = nil
        quotaExpiry?.invalidate(); quotaExpiry = nil
        if let item { NSStatusBar.system.removeStatusItem(item); self.item = nil }
        if let accessibilityObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(accessibilityObserver)
            self.accessibilityObserver = nil
        }
        if let logoObserver {
            NotificationCenter.default.removeObserver(logoObserver)
            self.logoObserver = nil
        }
        if let terminationObserver {
            NotificationCenter.default.removeObserver(terminationObserver)
            self.terminationObserver = nil
        }
    }
    deinit {
        startup?.cancel(); animation?.invalidate(); quotaExpiry?.invalidate()
        if let accessibilityObserver { NSWorkspace.shared.notificationCenter.removeObserver(accessibilityObserver) }
        if let terminationObserver { NotificationCenter.default.removeObserver(terminationObserver) }
        if let logoObserver { NotificationCenter.default.removeObserver(logoObserver) }
    }
}
#endif
