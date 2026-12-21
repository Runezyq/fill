#if os(macOS)
import SwiftUI
import FillCore

/// A gallery has no destination or publish action. The confirmation mode always
/// holds the exact immutable plan the publisher will verify and send.
struct GitHubCardReview: Identifiable {
    let id = UUID()
    let bundle: GitHubCardRenderBundle
    let options: GitHubCardRenderOptions
    let plan: GitHubCardPublicationPreview?
    let enablesSchedule: Bool
    let initialFile: String?
    let layout: GitHubCardReadmeSnippet.Layout
    let appearance: GitHubCardTheme
    let phone: Bool

    init(plan: GitHubCardPublicationPreview, enablesSchedule: Bool) {
        self.plan = plan
        self.bundle = plan.bundle
        self.options = plan.options
        self.enablesSchedule = enablesSchedule
        self.initialFile = nil
        self.layout = .pair
        self.appearance = .light
        self.phone = false
    }

    init(bundle: GitHubCardRenderBundle, options: GitHubCardRenderOptions, initialFile: String? = nil,
         layout: GitHubCardReadmeSnippet.Layout = .pair, appearance: GitHubCardTheme = .light, phone: Bool = false) {
        self.bundle = bundle
        self.options = options
        self.initialFile = initialFile
        self.layout = layout
        self.appearance = appearance
        self.phone = phone
        self.plan = nil
        self.enablesSchedule = false
    }
}

/// The sheet only reads the frozen SVG strings to be committed. A changed account,
/// branch or disclosure scope cannot cause a silent second rendering on confirm.
struct GitHubCardPublicationSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var enlarged: String?
    @State private var phoneAppearance: GitHubCardTheme
    let preview: GitHubCardReview
    let localOnly: Bool
    let confirm: (GitHubCardPublicationPreview) -> Void
    private let pictures: [NSImage?]

    init(preview: GitHubCardReview, localOnly: Bool, confirm: @escaping (GitHubCardPublicationPreview) -> Void) {
        self.preview = preview
        self.localOnly = localOnly
        self.confirm = confirm
        _enlarged = State(initialValue: preview.initialFile)
        _phoneAppearance = State(initialValue: preview.appearance)
        pictures = preview.bundle.profileFiles.prefix(4).map { NSImage(data: Data($0.contents.utf8)) }
    }

    private var cadence: String {
        guard let minutes = preview.plan?.config.clampedAutoPublishIntervalMinutes else { return "" }
        return minutes == 1440 ? "每 24 小时" : GitHubCardConfig.formatAutoPublishInterval(minutes)
    }

    private var scope: String {
        let summary = preview.bundle.summary
        let start = preview.options.includesAllHistory ? summary.scopeStartDate : summary.dailySeries.first?.date
        let amount = preview.options.showAPIValue ? "含 API 估值" : "不含金额"
        let detail = preview.bundle.publicJSONL != nil ? "含每日明细" : "仅图片"
        return "\(start ?? summary.referenceDate) 至 \(summary.referenceDate) · \(detail) · \(amount)"
    }

    private var publicTools: String {
        let summary = preview.bundle.summary
        let tools = preview.options.effectiveVisibleSources.map(\.displayName)
            + summary.selectedThirdPartyIDs.enumerated().map {
                GitHubCardSVGRenderer.publicToolName(for: $0.element, index: $0.offset, language: preview.options.language)
            }
        return tools.joined(separator: "、")
    }

    private var footnote: String {
        if preview.phone { return "模拟 320 点宽的主页正文。发布时仍会生成四张图片。" }
        if localOnly { return "仅本机预览。正常启动应用后可确认发布。" }
        if preview.plan == nil { return "点击图片可放大查看，预览不会修改仓库。" }
        if preview.enablesSchedule { return "立即发布，成功后在应用运行时\(cadence)检查一次。" }
        return "仅更新列出的文件，README 由你编辑。"
    }

    var body: some View {
        let files = Array(preview.bundle.profileFiles.prefix(4))
        let valid = pictures.count == 4 && pictures.allSatisfy { $0 != nil }
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .firstTextBaseline) {
                    Text(preview.phone ? "手机预览" : (preview.plan == nil ? "卡片预览" : "发布预览")).font(.title2.weight(.semibold))
                    Spacer()
                    if let plan = preview.plan {
                        Label {
                            Text(verbatim: "\(plan.config.sanitizedRepository ?? "") · \(plan.branch)")
                                .font(.body.monospaced()).lineLimit(1).truncationMode(.middle)
                                .textSelection(.enabled)
                        } icon: { Image(systemName: "arrow.triangle.branch") }
                        .help(plan.repositoryPath)
                    } else if preview.phone {
                        CohesiveSegmentedBar(items: [.init(GitHubCardTheme.light, "浅色", symbol: "sun.max"),
                                                     .init(.dark, "深色", symbol: "moon")],
                                            selection: $phoneAppearance, expandsHorizontally: true,
                                            label: "手机预览外观", compact: true)
                            .frame(width: 150)
                    } else {
                        Label("仅在本机查看", systemImage: "lock").foregroundStyle(.secondary)
                    }
                }
                Text(verbatim: scope).font(.callout).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 15)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if valid {
                        if preview.phone {
                            mobileReadme
                        } else if let enlarged, let index = files.firstIndex(where: { $0.path == enlarged }), let image = pictures[index] {
                            fileButton(image, path: enlarged)
                                .frame(maxWidth: .infinity)
                            Button("返回全部预览") { self.enlarged = nil }
                                .frame(maxWidth: .infinity).buttonStyle(.link)
                        } else {
                            Grid(horizontalSpacing: 14, verticalSpacing: 12) {
                                ForEach([0, 1], id: \.self) { row in
                                    GridRow(alignment: .top) {
                                        ForEach([row, row + 2], id: \.self) { index in
                                            if let image = pictures[index] {
                                                fileButton(image, path: files[index].path)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    } else {
                        Label("四张卡片未能全部显示，请返回并重新生成。", systemImage: "exclamationmark.circle")
                            .foregroundStyle(BrandPalette.critical)
                    }
                    if !preview.phone {
                        Text("所选工具 · \(publicTools)").font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if preview.bundle.publicJSONL != nil {
                            Text(verbatim: "fill/usage.jsonl").font(.callout.monospaced()).textSelection(.enabled)
                        }
                        if let jsonl = preview.bundle.publicJSONL {
                            let lines = jsonl.split(whereSeparator: \.isNewline)
                            Text("每日明细 · \(lines.count) 行")
                                .font(.subheadline.weight(.semibold))
                            if lines.isEmpty {
                                Text("所选范围内暂无用量记录。")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                ScrollView([.vertical, .horizontal]) {
                                    LazyVStack(alignment: .leading, spacing: 4) {
                                        ForEach(lines.indices, id: \.self) { index in
                                            Text(verbatim: String(lines[index]))
                                                .font(.caption.monospaced())
                                                .textSelection(.enabled)
                                        }
                                    }
                                    .padding(10)
                                }
                                .frame(height: 110)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 8))
                            }
                        }

                        if preview.plan?.containsExistingDetails == true {
                            Label("仓库当前已有明细。已发布的文件和旧提交可能仍可访问。", systemImage: "info.circle")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if preview.enablesSchedule {
                            Text("增加公开工具、扩大日期范围、开启金额或明细时，会暂停并请你重新确认。")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .animation(FillMotion.page(reduceMotion: reduceMotion), value: enlarged)
                .padding(.vertical, 14).padding(.horizontal, 24)
            }
            Divider()
            HStack(spacing: 12) {
                Text(verbatim: footnote).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button(preview.plan == nil || localOnly ? "完成" : "取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .buttonStyle(ContinuumGlassButtonStyle())
                    .accessibilityIdentifier("share.review.cancel")
                if let plan = preview.plan, !localOnly {
                    Button(preview.enablesSchedule ? "开启并发布" : "确认发布") { confirm(plan) }
                        .keyboardShortcut(.defaultAction)
                        .buttonStyle(ContinuumGlassButtonStyle(prominent: true))
                        .disabled(!valid).accessibilityIdentifier("share.review.confirm")
                }
            }
            .padding(.horizontal, 24).padding(.vertical, 14)
        }
        .frame(width: preview.phone ? 454 : 706, height: min(702, (NSScreen.main?.visibleFrame.height ?? 850) - 110))
    }

    private var mobileReadme: some View {
        let first = phoneAppearance == .dark ? 1 : 0
        return VStack(spacing: 8) {
            if preview.layout != .daily, let image = pictures[first] {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                    .accessibilityLabel("Token 总量卡")
            }
            if preview.layout != .totals, let image = pictures[first + 2] {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                    .accessibilityLabel("每日用量卡")
            }
        }
        .frame(width: 320)
        .padding(16)
        .background(phoneAppearance == .dark ? Color(red: 0.051, green: 0.067, blue: 0.09) : Color.white, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.quaternary))
        .frame(maxWidth: .infinity)
        .id(phoneAppearance).transition(.opacity)
        .animation(FillMotion.selection(reduceMotion: reduceMotion), value: phoneAppearance)
    }

    private func fileButton(_ image: NSImage, path: String) -> some View {
        Button { enlarged = enlarged == nil ? path : nil } label: {
            VStack(alignment: .leading, spacing: 5) {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                    .accessibilityHidden(true)
                Text(verbatim: path).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.85)
            }.contentShape(Rectangle())
        }.buttonStyle(WorkspacePressStyle())
            .help(enlarged == nil ? "放大这张卡片" : "返回全部预览")
            .accessibilityIdentifier("share.review.\(path)")
    }
}
#endif
