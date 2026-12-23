import AppKit
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
#if !INSTALLER_STANDALONE
import InstallerCore
#endif

private enum InstallerCopy {
    static let isChinese: Bool = Locale.preferredLanguages.first?.lowercased().hasPrefix("zh") ?? true

    static var windowTitle: String {
        isChinese ? "安装 盏 · Fill" : "Install Fill"
    }
    static var mainTagline: String {
        isChinese ? "希望这是你最后一次，打开应用查额度" : "Hopefully the last time you open an app to check quotas"
    }
    static var subTagline: String {
        isChinese ? "拖入应用程序 · 此后在菜单栏一眼看清额度" : "Drag to Applications · Check quotas right from your menu bar"
    }
    static var dragPrompt: String {
        isChinese ? "向右拖拽以安装" : "Drag right to install"
    }
    static var releasePrompt: String {
        isChinese ? "松手即可安装" : "Release to install"
    }
    static var installingText: String {
        isChinese ? "正在安装到应用程序…" : "Installing to Applications…"
    }
    static var installedSubTagline: String {
        isChinese ? "已安装至应用程序 · 此后在菜单栏一眼看清额度" : "Installed in Applications · Check quotas right from your menu bar"
    }
    static var installDirectly: String {
        isChinese ? "直接安装到应用程序" : "Install to Applications"
    }
    static var openFill: String {
        isChinese ? "打开 盏 · Fill" : "Open Fill"
    }
    static var done: String {
        isChinese ? "完成" : "Done"
    }
    static var retry: String {
        isChinese ? "重试" : "Retry"
    }
    static var openApplications: String {
        isChinese ? "打开应用程序文件夹" : "Open Applications"
    }
    static var applicationsLabel: String {
        isChinese ? "应用程序" : "Applications"
    }
}

enum InstallerPhase: Equatable {
    case ready
    case installing
    case completed(InstallReceipt)
    case failed(String)
}

@MainActor
final class InstallerModel: ObservableObject {
    @Published var phase: InstallerPhase
    @Published var dragOffset: CGSize = .zero
    @Published var isHoveringSource = false
    @Published var isDragging = false

    let sourceAppURL: URL
    let sourceIcon: NSImage
    let applicationsIcon: NSImage
    let versionLabel: String
    let isSnapshotMode: Bool

    private let installer = AppBundleInstaller()
    private var crossedMagnet = false

    init(
        previewPhase: InstallerPhase = .ready,
        initialDragOffset: CGSize = .zero,
        isSnapshotMode: Bool = false
    ) {
        self.phase = previewPhase
        self.dragOffset = initialDragOffset
        self.isDragging = initialDragOffset.width > 0
        self.isSnapshotMode = isSnapshotMode

        let bundle = Bundle.main
        let info = bundle.infoDictionary ?? [:]
        let version = info["FillLatestVersion"] as? String ?? info["CFBundleShortVersionString"] as? String ?? ""
        self.versionLabel = version.isEmpty ? "" : "v\(version)"

        let sibling = AppBundleInstaller.sourceAppURL(relativeTo: bundle.bundleURL)
        self.sourceAppURL = sibling

        if FileManager.default.fileExists(atPath: sibling.path) {
            self.sourceIcon = NSWorkspace.shared.icon(forFile: sibling.path)
        } else if let bundledIcon = bundle.image(forResource: "QuotaLedgerIcon") {
            self.sourceIcon = bundledIcon
        } else if let appIcon = NSApp?.applicationIconImage {
            self.sourceIcon = appIcon
        } else {
            self.sourceIcon = NSWorkspace.shared.icon(forFile: bundle.bundlePath)
        }
        self.applicationsIcon = NSWorkspace.shared.icon(forFile: "/Applications")
    }

    static let startX: CGFloat = 148
    static let targetX: CGFloat = 412
    static let trackDistance: CGFloat = 264 // targetX - startX
    static let stageHeight: CGFloat = 154
    static let centerY: CGFloat = 70

    var rawProgress: CGFloat {
        switch phase {
        case .installing, .completed:
            return 1.0
        case .ready, .failed:
            return min(1.0, max(0.0, dragOffset.width / Self.trackDistance))
        }
    }

    var inMagnetZone: Bool {
        phase == .ready && rawProgress >= 0.78
    }

    var readyToDrop: Bool {
        phase == .ready && rawProgress >= 0.72
    }

    var iconCenter: CGPoint {
        switch phase {
        case .installing, .completed:
            return CGPoint(x: Self.targetX, y: Self.centerY)
        case .ready, .failed:
            let dampedY = dragOffset.height * 0.18
            let clampedX = Self.startX + min(Self.trackDistance + 18, max(-10, dragOffset.width))
            if rawProgress >= 0.78 {
                let t = smoothstep(0.78, 1.0, rawProgress)
                return CGPoint(
                    x: clampedX + (Self.targetX - clampedX) * t,
                    y: (Self.centerY + dampedY) * (1 - t) + Self.centerY * t
                )
            }
            return CGPoint(x: clampedX, y: Self.centerY + dampedY)
        }
    }

    func updateDrag(_ translation: CGSize) {
        guard phase == .ready else { return }
        isDragging = true
        dragOffset = translation
        let p = rawProgress
        if p >= 0.78 && !crossedMagnet {
            crossedMagnet = true
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        } else if p < 0.74 && crossedMagnet {
            crossedMagnet = false
        }
    }

    func endDrag(_ value: DragGesture.Value, reduceMotion: Bool) {
        guard phase == .ready else { return }
        isDragging = false
        let shouldInstall = rawProgress >= 0.72 || value.predictedEndTranslation.width >= 220
        if shouldInstall {
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
            snapAndInstall(reduceMotion: reduceMotion)
        } else {
            crossedMagnet = false
            if reduceMotion {
                dragOffset = .zero
            } else {
                withAnimation(.spring(duration: 0.38, bounce: 0.16)) {
                    dragOffset = .zero
                }
            }
        }
    }

    func snapAndInstall(reduceMotion: Bool) {
        guard phase == .ready || isFailed else { return }
        crossedMagnet = false
        let startInstall = {
            self.phase = .installing
            self.dragOffset = CGSize(width: Self.trackDistance, height: 0)
        }
        if reduceMotion {
            startInstall()
        } else {
            withAnimation(.spring(duration: 0.34, bounce: 0.14)) {
                startInstall()
            }
        }

        let source = sourceAppURL
        let installer = self.installer
        Task.detached(priority: .userInitiated) {
            do {
                let receipt = try installer.install(from: source)
                await MainActor.run {
                    if reduceMotion {
                        self.phase = .completed(receipt)
                    } else {
                        withAnimation(.spring(duration: 0.32, bounce: 0.12)) {
                            self.phase = .completed(receipt)
                        }
                    }
                }
            } catch {
                await MainActor.run {
                    if reduceMotion {
                        self.phase = .failed(error.localizedDescription)
                        self.dragOffset = .zero
                    } else {
                        withAnimation(.spring(duration: 0.34, bounce: 0.1)) {
                            self.phase = .failed(error.localizedDescription)
                            self.dragOffset = .zero
                        }
                    }
                }
            }
        }
    }

    var isFailed: Bool {
        if case .failed = phase { return true }
        return false
    }

    func openInstalledApp(_ url: URL) {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config) { _, _ in
            DispatchQueue.main.async {
                NSApp.terminate(nil)
            }
        }
    }

    func openApplicationsFolder() {
        NSWorkspace.shared.open(AppBundleInstaller.defaultDestinationDirectory)
    }

    func quit() {
        NSApp.terminate(nil)
    }

    private func smoothstep(_ edge0: CGFloat, _ edge1: CGFloat, _ x: CGFloat) -> CGFloat {
        let t = min(1, max(0, (x - edge0) / (edge1 - edge0)))
        return t * t * (3 - 2 * t)
    }
}

private struct MonochromeGlassSurface<S: InsettableShape>: ViewModifier {
    let shape: S
    let interactive: Bool
    let isSnapshotMode: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @ViewBuilder
    func body(content: Content) -> some View {
        if isSnapshotMode || reduceTransparency {
            content
                .background(
                    scheme == .dark ? Color.white.opacity(0.11) : Color.white.opacity(0.86),
                    in: shape
                )
                .overlay(
                    shape.strokeBorder(
                        Color.primary.opacity(scheme == .dark ? 0.22 : 0.14),
                        lineWidth: 0.9
                    )
                )
        } else if #available(macOS 26.0, *) {
            content.glassEffect(
                interactive ? .regular.interactive() : .regular,
                in: shape
            )
        } else {
            content
                .background(.regularMaterial, in: shape)
                .overlay(
                    shape.strokeBorder(
                        Color.primary.opacity(scheme == .dark ? 0.18 : 0.12),
                        lineWidth: 0.8
                    )
                )
        }
    }
}

struct InstallerView: View {
    @ObservedObject var model: InstallerModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var hasPushedHandCursor = false

    private var stageBackground: some View {
        Group {
            if model.isSnapshotMode {
                LinearGradient(
                    colors: scheme == .dark
                        ? [Color(white: 0.125), Color(white: 0.095)]
                        : [Color(white: 0.978), Color(white: 0.958)],
                    startPoint: .top,
                    endPoint: .bottom
                )
            } else {
                ZStack {
                    Color(nsColor: .windowBackgroundColor)
                    if !reduceTransparency {
                        LinearGradient(
                            colors: scheme == .dark
                                ? [Color.white.opacity(0.03), Color.black.opacity(0.08)]
                                : [Color.white.opacity(0.55), Color.black.opacity(0.025)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    }
                }
            }
        }
    }

    private var taglineOpacity: Double {
        switch model.phase {
        case .ready:
            return 0.56 + 0.44 * Double(model.rawProgress)
        case .installing, .completed:
            return 1.0
        case .failed:
            return 0.72
        }
    }

    private var taglineOffsetY: CGFloat {
        switch model.phase {
        case .ready:
            return 4 * (1 - model.rawProgress)
        default:
            return 0
        }
    }

    private var statusText: String {
        switch model.phase {
        case .ready:
            if model.readyToDrop {
                return InstallerCopy.releasePrompt
            }
            if model.isDragging {
                return InstallerCopy.dragPrompt
            }
            return InstallerCopy.subTagline
        case .installing:
            return InstallerCopy.installingText
        case .completed:
            return InstallerCopy.installedSubTagline
        case .failed(let message):
            return message
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 26)

            dragStage
                .frame(width: 560, height: InstallerModel.stageHeight)

            VStack(spacing: 7) {
                Text(InstallerCopy.mainTagline)
                    .font(.system(size: 16.5, weight: .semibold))
                    .tracking(InstallerCopy.isChinese ? 0 : -0.2)
                    .foregroundStyle(Color.primary.opacity(taglineOpacity))
                    .offset(y: reduceMotion ? 0 : taglineOffsetY)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: model.rawProgress)

                Text(statusText)
                    .font(.system(size: 12.5, weight: model.readyToDrop ? .medium : .regular))
                    .foregroundStyle(
                        model.isFailed
                            ? Color.primary.opacity(0.86)
                            : Color.primary.opacity(model.readyToDrop ? 0.84 : 0.50)
                    )
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: statusText)
            }
            .padding(.top, 14)

            Spacer(minLength: 18)

            Divider().opacity(0.55)

            footerBar
                .padding(.horizontal, 24)
                .frame(height: 60)
        }
        .frame(width: 560, height: 360)
        .background(stageBackground)
        .tint(Color.primary)
        .onKeyPress(.escape) {
            if case .installing = model.phase { return .ignored }
            model.quit()
            return .handled
        }
    }

    private var dragStage: some View {
        let progress = model.rawProgress
        let center = model.iconCenter
        let inMagnet = model.inMagnetZone

        return ZStack {
            // Subtle rail connecting left station and right station
            Path { path in
                path.move(to: CGPoint(x: InstallerModel.startX + 54, y: InstallerModel.centerY))
                path.addLine(to: CGPoint(x: InstallerModel.targetX - 58, y: InstallerModel.centerY))
            }
            .stroke(Color.primary.opacity(0.09), lineWidth: 1)

            // Minimalist directional chevron at center of track
            Path { path in
                let cx: CGFloat = 280
                let cy = InstallerModel.centerY
                path.move(to: CGPoint(x: cx - 3, y: cy - 5))
                path.addLine(to: CGPoint(x: cx + 3, y: cy))
                path.addLine(to: CGPoint(x: cx - 3, y: cy + 5))
            }
            .stroke(
                Color.primary.opacity(max(0, 0.24 * (1 - Double(progress) * 1.35))),
                style: StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round)
            )

            // Tension tether linking origin to dragged icon
            if progress > 0.01 && model.phase == .ready {
                Path { path in
                    path.move(to: CGPoint(x: InstallerModel.startX, y: InstallerModel.centerY))
                    path.addLine(to: center)
                }
                .stroke(
                    Color.primary.opacity(0.22 * (1 - Double(progress) * 0.4)),
                    style: StrokeStyle(lineWidth: 1, lineCap: .round)
                )
            }

            // Left station anchor frame
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Color.primary.opacity(progress > 0.02 ? 0.015 : 0.032))
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
                )
                .frame(width: 96, height: 96)
                .position(x: InstallerModel.startX, y: InstallerModel.centerY)

            Text("盏 · Fill")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.primary.opacity(0.46))
                .position(x: InstallerModel.startX, y: 138)

            // Right station: Applications dock ring + progress arc
            ZStack {
                Circle()
                    .fill(Color.primary.opacity(inMagnet ? 0.06 : 0.025))
                    .overlay(
                        Circle()
                            .stroke(
                                Color.primary.opacity(inMagnet ? 0.55 : 0.14),
                                lineWidth: inMagnet ? 1.5 : 1.0
                            )
                    )
                    .frame(width: 104, height: 104)

                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(
                        Color.primary.opacity(isCompleted ? 0.85 : 0.92),
                        style: StrokeStyle(lineWidth: 1.75, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .frame(width: 104, height: 104)

                if case .installing = model.phase {
                    InstallingRing(isSnapshotMode: model.isSnapshotMode)
                        .frame(width: 114, height: 114)
                }

                Image(nsImage: model.applicationsIcon)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: 72, height: 72)
                    .opacity(lockedIn ? 0.24 : 0.92)
                    .scaleEffect(lockedIn ? 0.92 : 1.0)
            }
            .scaleEffect(reduceMotion ? 1.0 : (inMagnet ? 1.05 : 1.0))
            .animation(reduceMotion ? nil : .spring(duration: 0.22, bounce: 0.14), value: inMagnet)
            .position(x: InstallerModel.targetX, y: InstallerModel.centerY)

            Text(InstallerCopy.applicationsLabel)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color.primary.opacity(0.46 + (inMagnet || lockedIn ? 0.34 : 0)))
                .position(x: InstallerModel.targetX, y: 138)

            // Draggable Fill app icon
            ZStack(alignment: .topTrailing) {
                Image(nsImage: model.sourceIcon)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: 76, height: 76)
                    .shadow(
                        color: .black.opacity(scheme == .dark ? 0.42 : (model.isDragging ? 0.22 : 0.10)),
                        radius: model.isDragging ? 14 : (model.isHoveringSource ? 8 : 4),
                        y: model.isDragging ? 8 : (model.isHoveringSource ? 4 : 2)
                    )

                if case .completed = model.phase {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(scheme == .dark ? Color.black : Color.white)
                        .frame(width: 24, height: 24)
                        .background(Color.primary, in: Circle())
                        .overlay(
                            Circle()
                                .strokeBorder(scheme == .dark ? Color(white: 0.11) : Color.white, lineWidth: 2)
                        )
                        .offset(x: 6, y: -4)
                }
            }
            .scaleEffect(
                reduceMotion ? 1.0 :
                    (model.isDragging ? 1.06 : (model.isHoveringSource && model.phase == .ready ? 1.035 : 1.0))
            )
            .position(x: center.x, y: center.y)
            .contentShape(Rectangle())
            .onHover { hovering in
                guard model.phase == .ready else { return }
                if reduceMotion {
                    model.isHoveringSource = hovering
                } else {
                    withAnimation(.spring(duration: 0.22, bounce: 0.18)) {
                        model.isHoveringSource = hovering
                    }
                }
                if hovering && !model.isDragging {
                    if !hasPushedHandCursor {
                        NSCursor.openHand.push()
                        hasPushedHandCursor = true
                    }
                } else if hasPushedHandCursor {
                    NSCursor.pop()
                    hasPushedHandCursor = false
                }
            }
            .onDisappear {
                if hasPushedHandCursor {
                    NSCursor.pop()
                    hasPushedHandCursor = false
                }
            }
            .onChange(of: model.phase) { _, newPhase in
                if newPhase != .ready && hasPushedHandCursor {
                    NSCursor.pop()
                    hasPushedHandCursor = false
                }
            }
            .gesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { value in
                        model.updateDrag(value.translation)
                    }
                    .onEnded { value in
                        model.endDrag(value, reduceMotion: reduceMotion)
                    }
            )
            .accessibilityLabel(Text(InstallerCopy.dragPrompt))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                model.snapAndInstall(reduceMotion: reduceMotion)
            }
        }
    }

    private var lockedIn: Bool {
        switch model.phase {
        case .installing, .completed:
            return true
        case .ready, .failed:
            return false
        }
    }

    private var isCompleted: Bool {
        if case .completed = model.phase { return true }
        return false
    }

    private var primaryButtonForeground: Color {
        scheme == .dark ? Color.black : Color.white
    }

    @ViewBuilder
    private func primaryActionButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(primaryButtonForeground)
                .padding(.horizontal, 15)
                .padding(.vertical, 6)
                .background(Color.primary, in: Capsule())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.defaultAction)
    }

    @ViewBuilder
    private func secondaryActionButton(_ title: String, isCancel: Bool = false, action: @escaping () -> Void) -> some View {
        let button = Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(Color.primary.opacity(0.84))
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(Color.primary.opacity(scheme == .dark ? 0.12 : 0.07), in: Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(Color.primary.opacity(scheme == .dark ? 0.18 : 0.10), lineWidth: 0.75)
                )
        }
        .buttonStyle(.plain)
        if isCancel {
            button.keyboardShortcut(.cancelAction)
        } else {
            button
        }
    }

    @ViewBuilder
    private var footerBar: some View {
        HStack(spacing: 10) {
            if !model.versionLabel.isEmpty {
                Text(model.versionLabel)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(Color.primary.opacity(0.38))
            }

            Spacer()

            switch model.phase {
            case .ready:
                if reduceMotion {
                    primaryActionButton(InstallerCopy.installDirectly) {
                        model.snapAndInstall(reduceMotion: true)
                    }
                } else {
                    Button {
                        model.snapAndInstall(reduceMotion: false)
                    } label: {
                        HStack(spacing: 6) {
                            Text(InstallerCopy.installDirectly)
                            Text("↩")
                                .font(.system(size: 10.5))
                                .opacity(0.55)
                        }
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Color.primary.opacity(0.86))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(.plain)
                    .modifier(MonochromeGlassSurface(shape: Capsule(), interactive: true, isSnapshotMode: model.isSnapshotMode))
                    .keyboardShortcut(.defaultAction)
                }

            case .installing:
                ProgressView()
                    .controlSize(.small)
                Text(InstallerCopy.installingText)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)

            case .completed(let receipt):
                secondaryActionButton(InstallerCopy.done, isCancel: true) {
                    model.quit()
                }
                primaryActionButton(InstallerCopy.openFill) {
                    model.openInstalledApp(receipt.installedURL)
                }

            case .failed:
                secondaryActionButton(InstallerCopy.openApplications) {
                    model.openApplicationsFolder()
                }
                primaryActionButton(InstallerCopy.retry) {
                    model.phase = .ready
                    model.snapAndInstall(reduceMotion: reduceMotion)
                }
            }
        }
    }
}

private struct InstallingRing: View {
    let isSnapshotMode: Bool
    @State private var spinning = false

    var body: some View {
        Circle()
            .trim(from: 0.0, to: 0.28)
            .stroke(Color.primary.opacity(0.62), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            .rotationEffect(.degrees(spinning || isSnapshotMode ? 300 : -60))
            .onAppear {
                guard !isSnapshotMode else { return }
                withAnimation(.linear(duration: 0.95).repeatForever(autoreverses: false)) {
                    spinning = true
                }
            }
    }
}

final class InstallerDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationDidFinishLaunching(_ notification: Notification) {
        if let window = NSApp.windows.first {
            window.isMovableByWindowBackground = false
            window.center()
        }
    }
}

struct FillInstallerApp: App {
    @NSApplicationDelegateAdaptor(InstallerDelegate.self) private var delegate
    @StateObject private var model = InstallerModel()

    var body: some Scene {
        Window(InstallerCopy.windowTitle, id: "installer") {
            InstallerView(model: model)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultSize(width: 560, height: 360)
    }
}

@main
enum InstallerEntry {
    @MainActor
    static func main() {
        let args = CommandLine.arguments
        if let snapIdx = args.firstIndex(of: "--snapshot"), snapIdx + 1 < args.count {
            let outputPath = args[snapIdx + 1]
            let stateName = value(after: "--preview-state", in: args) ?? "ready"
            let appearanceName = value(after: "--appearance", in: args) ?? "light"
            let colorScheme: ColorScheme = (appearanceName == "dark") ? .dark : .light
            let (phase, drag) = previewConfig(for: stateName)
            let model = InstallerModel(previewPhase: phase, initialDragOffset: drag, isSnapshotMode: true)
            let view = InstallerView(model: model)
                .environment(\.colorScheme, colorScheme)
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2.0
            renderer.proposedSize = ProposedViewSize(width: 560, height: 360)
            guard let cgImage = renderer.cgImage else {
                fputs("Failed to render installer snapshot\n", stderr)
                exit(1)
            }
            let outURL = URL(fileURLWithPath: outputPath)
            try? FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard let dest = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
                fputs("Failed to create PNG destination\n", stderr)
                exit(1)
            }
            CGImageDestinationAddImage(dest, cgImage, nil)
            guard CGImageDestinationFinalize(dest) else {
                fputs("Failed to finalize PNG snapshot\n", stderr)
                exit(1)
            }
            exit(0)
        }
        FillInstallerApp.main()
    }

    private static func value(after flag: String, in args: [String]) -> String? {
        guard let idx = args.firstIndex(of: flag), idx + 1 < args.count else { return nil }
        return args[idx + 1]
    }

    @MainActor
    private static func previewConfig(for state: String) -> (InstallerPhase, CGSize) {
        switch state {
        case "dragging":
            return (.ready, CGSize(width: 215, height: 0))
        case "locked":
            return (.installing, CGSize(width: InstallerModel.trackDistance, height: 0))
        case "completed":
            let receipt = InstallReceipt(
                installedURL: AppBundleInstaller.defaultDestinationDirectory.appendingPathComponent(AppBundleInstaller.appBundleName),
                version: "1.1.4",
                build: "7",
                replacedPrevious: false,
                trashedPreviousURL: nil
            )
            return (.completed(receipt), CGSize(width: InstallerModel.trackDistance, height: 0))
        default:
            return (.ready, .zero)
        }
    }
}
