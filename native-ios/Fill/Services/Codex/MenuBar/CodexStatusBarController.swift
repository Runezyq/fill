#if os(macOS)
import AppKit
import FillCore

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
    private var quotaExpiry: Timer?
    private var lastSummary: CodexStatusSummary?
    private var liveCapsuleIsActive = false
    private var lastShowsTaskIndicator: Bool?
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
        let logo = logoProvider?()
        // The fallback vessel is useful when monitoring is off or there is no Codex source.
        let usesLogo = logo != nil && monitorsActivity && (connected || apiSpend != nil)
        let summaryChanged = lastSummary != summary
        let action = (monitorsActivity && preferences.fields.contains(.task) ? codexAction : nil) ?? ""
        let title = [action, notices.isEmpty ? "" : "用量提醒"].filter { !$0.isEmpty }.joined(separator: " · ")
        let metadataChanged = summaryChanged || lastShowsTaskIndicator != monitorsActivity || button.title != title
        guard force || metadataChanged || logo !== lastLogo || usesLogo != lastUsesLogo else { return }
        lastLogo = logo
        lastUsesLogo = usesLogo
        if metadataChanged {
            lastSummary = summary
            lastShowsTaskIndicator = monitorsActivity
            if summaryChanged { scheduleQuotaExpiry(summary) }
            button.title = title
            button.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
            item?.length = title.isEmpty ? 22 : NSStatusItem.variableLength

            let label = Self.statusItemLabel(summary: summary, showsTaskIndicator: monitorsActivity)
            button.toolTip = label
            button.setAccessibilityLabel(label)
        }
        button.image = usesLogo ? logo : Self.image(summary: summary, usingAPI: apiSpend != nil)
    }

    func menuWillOpen(_ menu: NSMenu) {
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
            addAction("打开活动", selector: #selector(openDashboard), to: menu)
            addAction("查看额度趋势", selector: #selector(openTrends), to: menu)
            addAction("额度提醒…", selector: #selector(openAlerts), to: menu)
            addDisplayMenu(to: menu)
            menu.addItem(.separator())
            addAction("退出 盏 · Fill", selector: #selector(quit), to: menu)
        }
    }

    func menuDidClose(_ menu: NSMenu) { refresh() }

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
        let height = 39 + CGFloat(details.count * 16)
        let view = NSView(frame: NSRect(x: 0, y: 0, width: Self.panelWidth, height: height))
        view.setAccessibilityRole(.staticText)
        view.setAccessibilityLabel(description)
        view.setAccessibilityElement(true)

        let cup = NSImageView(image: FillDrawing.template(reading.isCurrent ? observation.remaining : nil))
        cup.frame = NSRect(x: Self.inset, y: height - 27, width: 17, height: 17)
        view.addSubview(cup)
        let titleLabel = NSTextField(labelWithString: label)
        titleLabel.font = .systemFont(ofSize: 12, weight: .medium)
        titleLabel.frame = NSRect(x: Self.inset + 23, y: height - 28, width: width / 2 - 15, height: 18)
        view.addSubview(titleLabel)

        let valueLabel = NSTextField(labelWithString: value)
        valueLabel.font = .monospacedDigitSystemFont(ofSize: reading.isCurrent ? 21 : 15, weight: .semibold)
        valueLabel.textColor = reading.isCurrent ? .labelColor : .secondaryLabelColor
        valueLabel.alignment = .right
        valueLabel.frame = NSRect(x: Self.inset + width / 2, y: height - 32, width: width / 2, height: 26)
        view.addSubview(valueLabel)

        var detailY = height - 32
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
    @objc private func openDashboard() { onEnsureMainWindow?(); navigation.openActivity() }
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

    static func image(summary: CodexStatusSummary, usingAPI: Bool) -> NSImage {
        FillDrawing.template(usingAPI ? nil : summary.remainingPercent)
    }

    private func stop() {
        startup?.cancel()
        startup = nil
        quotaExpiry?.invalidate(); quotaExpiry = nil
        if let item { NSStatusBar.system.removeStatusItem(item); self.item = nil }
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
        startup?.cancel(); quotaExpiry?.invalidate()
        if let terminationObserver { NotificationCenter.default.removeObserver(terminationObserver) }
        if let logoObserver { NotificationCenter.default.removeObserver(logoObserver) }
    }
}
#endif
