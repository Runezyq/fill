#if os(macOS)
import AppKit
import Carbon.HIToolbox
import SwiftUI
import TokenfieldCore

struct QuickSwitcherEntry: Identifiable, Equatable {
    let id: String
    let source: DevTaskSource
    let title: String
    let phaseLabel: String
    let isActive: Bool
    let lastActivityAt: Date?
}

/// A new search always starts on its first result. The panel owns only
/// the current interaction, and never saves queries or session titles.
@MainActor @Observable
final class QuickSwitcherResults {
    private let entries: [QuickSwitcherEntry]
    var query = "" { didSet { index = 0 } }
    private(set) var index = 0

    init(entries: [QuickSwitcherEntry]) { self.entries = entries }

    var matches: [QuickSwitcherEntry] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return Array(entries.lazy.filter {
            q.isEmpty || $0.title.localizedCaseInsensitiveContains(q)
                || $0.source.displayName.localizedCaseInsensitiveContains(q)
                || $0.phaseLabel.localizedCaseInsensitiveContains(q)
        }.prefix(10))
    }

    var current: QuickSwitcherEntry? {
        let items = matches
        return items.indices.contains(index) ? items[index] : items.first
    }

    @discardableResult
    func move(by delta: Int) -> Bool {
        let count = matches.count
        guard count > 0 else { return false }
        index = min(count - 1, max(0, index + delta))
        return true
    }
}

/// The field editor consumes Escape before SwiftUI's onExitCommand. Handle
/// cancellation inside this panel only. An input method may first cancel
/// its own uncommitted composition, as in native macOS search panels.
@MainActor
final class QuickSwitcherPanel: NSPanel {
    var dismissSearch: (() -> Void)?
    var results: QuickSwitcherResults?
    override var canBecomeKey: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        let modifiers: NSEvent.ModifierFlags = [.command, .control, .option, .shift]
        if event.type == .keyDown, event.modifierFlags.intersection(modifiers).isEmpty,
           (firstResponder as? NSTextView)?.hasMarkedText() != true {
            if event.keyCode == UInt16(kVK_Escape) { cancelOperation(nil); return }
            if event.keyCode == UInt16(kVK_DownArrow), results?.move(by: 1) == true { return }
            if event.keyCode == UInt16(kVK_UpArrow), results?.move(by: -1) == true { return }
        }
        super.sendEvent(event)
    }

    override func cancelOperation(_ sender: Any?) { dismissSearch?() }
}

/// Spotlight-style Global Quick Switcher Panel.
/// Uses App Sandbox–compatible Carbon `RegisterEventHotKey` (⌥Space) + in-app ⌘⇧K fallback.
@MainActor
final class QuickSwitcherPanelController {
    private static var activeInstance: QuickSwitcherPanelController?

    private var panel: QuickSwitcherPanel?
    private weak var previousWindow: NSWindow?
    private weak var previousResponder: NSResponder?
    private var hotKeyRef: EventHotKeyRef?
    private var eventHandlerRef: EventHandlerRef?
    private var entriesProvider: () -> [QuickSwitcherEntry] = { [] }
    private var isActivityEnabled: () -> Bool = { true }
    private var onOpenMainDashboard: () -> Void = {}

    var globalHotKeyEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "pro.quick-switcher.hotkey.v1") as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: "pro.quick-switcher.hotkey.v1")
            if newValue { registerGlobalHotKey() } else { unregisterGlobalHotKey() }
        }
    }

    func configure(
        entriesProvider: @escaping () -> [QuickSwitcherEntry],
        isActivityEnabled: @escaping () -> Bool,
        onOpenMainDashboard: @escaping () -> Void
    ) {
        self.entriesProvider = entriesProvider
        self.isActivityEnabled = isActivityEnabled
        self.onOpenMainDashboard = onOpenMainDashboard
        Self.activeInstance = self
        if globalHotKeyEnabled {
            registerGlobalHotKey()
        }
    }

    func toggle() {
        guard isActivityEnabled() else { return }
        if let panel, panel.isVisible {
            hide()
        } else {
            show()
        }
    }

    func show() {
        guard isActivityEnabled() else { return }
        let results = QuickSwitcherResults(entries: entriesProvider())
        let content = QuickSwitcherPanelView(
            results: results,
            onActivateSource: { [weak self] source in
                self?.hide()
                _ = HostAppActivator.activate(source: source)
            },
            onOpenDashboard: { [weak self] in
                self?.hide()
                self?.onOpenMainDashboard()
            },
            onClose: { [weak self] in
                self?.hide()
            }
        )

        let panel = ensurePanel()
        panel.results = results
        if !panel.isVisible {
            let host = NSApp.keyWindow ?? NSApp.mainWindow
            previousWindow = host === panel ? nil : host
            previousResponder = previousWindow?.firstResponder
        }
        panel.contentView = NSHostingView(rootView: content)
        if let screen = NSScreen.main ?? NSScreen.screens.first {
            let frame = screen.visibleFrame
            let w: CGFloat = 560
            let h: CGFloat = 390
            let x = frame.midX - w / 2
            let y = frame.midY - h / 2 + 80
            panel.setFrame(NSRect(x: x, y: y, width: w, height: h), display: true)
        }
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
    }

    func hide() {
        guard let panel, panel.isVisible else { return }
        let restore = previousWindow
        let responder = previousResponder
        previousWindow = nil
        previousResponder = nil
        panel.orderOut(nil)
        panel.results = nil
        panel.contentView = nil
        if let restore, restore.isVisible, !restore.isMiniaturized, restore.attachedSheet == nil {
            restore.makeKey()
            if let responder, (responder as? NSView)?.window === restore {
                restore.makeFirstResponder(responder)
            }
        }
    }

    func teardown() {
        unregisterGlobalHotKey()
        panel?.orderOut(nil)
        panel = nil
    }

    private func ensurePanel() -> QuickSwitcherPanel {
        if let panel { return panel }
        let p = QuickSwitcherPanel(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 390),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.dismissSearch = { [weak self] in self?.hide() }
        p.animationBehavior = .utilityWindow
        p.isFloatingPanel = true
        p.level = .floating
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        p.isMovableByWindowBackground = true
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = true
        self.panel = p
        return p
    }

    private func registerGlobalHotKey() {
        guard hotKeyRef == nil else { return }
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(
            GetApplicationEventTarget(),
            { _, _, _ in
                Task { @MainActor in
                    QuickSwitcherPanelController.activeInstance?.toggle()
                }
                return noErr
            },
            1,
            &eventType,
            nil,
            &eventHandlerRef
        )
        let hotKeyID = EventHotKeyID(signature: OSType(0x54465153), id: 1) // 'TFQS'
        RegisterEventHotKey(UInt32(kVK_Space), UInt32(optionKey), hotKeyID, GetApplicationEventTarget(), 0, &hotKeyRef)
    }

    private func unregisterGlobalHotKey() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
    }
}

private struct QuickSwitcherPanelView: View {
    @Bindable var results: QuickSwitcherResults
    let onActivateSource: (DevTaskSource) -> Void
    let onOpenDashboard: () -> Void
    let onClose: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var searchFocused: Bool

    var body: some View {
        let filtered = results.matches
        let selection = results.current?.id
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                TextField("搜索 Agent 或会话", text: $results.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15, weight: .medium))
                    .focused($searchFocused)
                    .onSubmit {
                        if let selected = results.current {
                            onActivateSource(selected.source)
                        }
                    }
                Button {
                    results.query = ""
                    searchFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.body).frame(width: 22, height: 24).foregroundStyle(.secondary)
                }
                .buttonStyle(WorkspacePressStyle())
                .disabled(results.query.isEmpty)
                .opacity(results.query.isEmpty ? 0 : 1)
                .accessibilityHidden(results.query.isEmpty)
                .animation(TokenfieldMotion.interactive(reduceMotion: reduceMotion), value: results.query.isEmpty)
                .accessibilityLabel("清空搜索").help("清空搜索")
                Button("esc", action: onClose)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .buttonStyle(WorkspacePressStyle())
                    .padding(.horizontal, 7).padding(.vertical, 4)
                    .background(Color.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 6))
                    .accessibilityLabel("关闭搜索")
                    .accessibilityIdentifier("search.dismiss")
                    .help("按 Esc 关闭搜索")
            }
            .padding(.horizontal, 14)
            .frame(height: 46)
            .background(Color.primary.opacity(0.048), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.primary.opacity(searchFocused ? 0.13 : 0.06))
                    .allowsHitTesting(false)
            }
            .animation(TokenfieldMotion.interactive(reduceMotion: reduceMotion), value: searchFocused)
            .padding([.top, .horizontal], 10)
            ScrollViewReader { list in
                ScrollView {
                    VStack(spacing: 6) {
                        if filtered.isEmpty {
                            VStack(spacing: 8) {
                                Text("没有匹配的活跃会话")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.secondary)
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 146), spacing: 10)], spacing: 10) {
                                    ForEach(DevTaskSource.allCases, id: \.self) { src in
                                        Button {
                                            onActivateSource(src)
                                        } label: {
                                            Label { Text(verbatim: src.displayName) } icon: { ToolMark(id: src.rawValue, size: 18) }
                                                .font(.caption.weight(.semibold))
                                        }
                                        .buttonStyle(ContinuumGlassButtonStyle())
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 27)
                            .transition(TokenfieldMotion.contentSwap(reduceMotion: reduceMotion))
                        } else {
                            ForEach(filtered) { item in
                                let selected = selection == item.id
                                Button {
                                    onActivateSource(item.source)
                                } label: {
                                    HStack(spacing: 11) {
                                        ZStack {
                                            Circle()
                                                .fill((item.isActive ? BrandPalette.accent : Color.secondary).opacity(0.12))
                                                .frame(width: 30, height: 30)
                                            ToolMark(id: item.source.rawValue, size: 18)
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(item.isActive ? BrandPalette.accent : .secondary)
                                        }
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(item.title)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                            HStack(spacing: 6) {
                                                Text(item.source.displayName)
                                                    .font(.caption2.weight(.semibold))
                                                    .foregroundStyle(BrandPalette.accent)
                                                Text("· \(item.phaseLabel)")
                                                    .font(.caption2)
                                                    .foregroundStyle(.secondary)
                                            }
                                        }
                                        Spacer()
                                        if let date = item.lastActivityAt {
                                            Text(date, style: .relative)
                                                .font(.caption2.monospacedDigit())
                                                .foregroundStyle(.tertiary)
                                        }
                                        Image(systemName: selected ? "return" : "arrow.up.right")
                                            .font(.callout.weight(.semibold)).frame(width: 26, height: 22)
                                            .foregroundStyle(selected ? BrandPalette.accent : .secondary)
                                            .contentTransition(.opacity)
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .contentShape(Rectangle())
                                    .background(selected ? BrandPalette.accent.opacity(0.12) : Color.clear,
                                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }
                                .id(item.id)
                                .buttonStyle(WorkspacePressStyle())
                                .accessibilityAddTraits(selected ? .isSelected : [])
                                .transition(TokenfieldMotion.contentSwap(reduceMotion: reduceMotion))
                                .animation(TokenfieldMotion.selection(reduceMotion: reduceMotion), value: selected)
                            }
                        }
                    }
                    .padding(12)
                    .animation(TokenfieldMotion.page(reduceMotion: reduceMotion), value: filtered.map(\.id))
                }
                .onChange(of: selection) { _, next in
                    guard let next else { return }
                    withAnimation(TokenfieldMotion.interactive(reduceMotion: reduceMotion)) { list.scrollTo(next) }
                }
            }
            Divider()
            HStack(spacing: 10) {
                Text(filtered.isEmpty ? "选择 Agent 打开窗口" : "↑ ↓ 选择会话　↩ 打开窗口")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("查看活动") { onOpenDashboard() }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(WorkspacePressStyle())
                    .foregroundStyle(BrandPalette.accent)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .continuumGlass(in: RoundedRectangle(cornerRadius: 23, style: .continuous))
        .background(Color.nativePageBackground.opacity(0.75), in: RoundedRectangle(cornerRadius: 23, style: .continuous))
        .onAppear { searchFocused = true }
        .onExitCommand(perform: onClose)
    }
}
#endif
