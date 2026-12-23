import CoreGraphics
import CoreText
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Renders monochrome calligraphic outline traces that dissolve into crisp solid ink
/// using real system CoreText glyph outlines (`PingFangSC-Medium` for CJK, SF Pro Display Medium for Latin).
struct GreetingGlyphStage: View {
    let resolvedEnglish: Bool
    let userPickedLanguage: Bool
    var fontSize: CGFloat = 54

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var displayedText: String
    @State private var generation: Int = 0
    @State private var hasRunIntroCycle = false
    @State private var cycleTask: Task<Void, Never>?

    init(resolvedEnglish: Bool, userPickedLanguage: Bool, fontSize: CGFloat = 54) {
        self.resolvedEnglish = resolvedEnglish
        self.userPickedLanguage = userPickedLanguage
        self.fontSize = fontSize
        _displayedText = State(initialValue: resolvedEnglish ? "Hello" : "你好")
    }

    private var stageHeight: CGFloat {
        #if os(macOS)
        fontSize >= 50 ? 96 : max(76, fontSize * 1.72)
        #else
        max(76, fontSize * 1.72)
        #endif
    }

    private var primaryGreeting: String {
        resolvedEnglish ? "Hello" : "你好"
    }

    private var secondaryGreeting: String {
        resolvedEnglish ? "你好" : "Hello"
    }

    var body: some View {
        ZStack {
            GreetingWordTrace(
                text: displayedText,
                fontSize: fontSize,
                reduceMotion: reduceMotion
            )
            .id("\(displayedText)-\(generation)")
            .transition(.opacity)
        }
        .frame(maxWidth: .infinity)
        .frame(height: stageHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(displayedText)
        .accessibilityAddTraits(.isHeader)
        .onAppear {
            startIntroCycleIfNeeded()
        }
        .onDisappear {
            cycleTask?.cancel()
            cycleTask = nil
        }
        .onChange(of: resolvedEnglish) { _, newIsEnglish in
            cycleTask?.cancel()
            cycleTask = nil
            hasRunIntroCycle = true
            let target = newIsEnglish ? "Hello" : "你好"
            showGreeting(target)
        }
        .onChange(of: userPickedLanguage) { _, picked in
            guard picked else { return }
            cycleTask?.cancel()
            cycleTask = nil
            hasRunIntroCycle = true
            if displayedText != primaryGreeting {
                showGreeting(primaryGreeting)
            }
        }
    }

    private func startIntroCycleIfNeeded() {
        guard !hasRunIntroCycle, !userPickedLanguage, cycleTask == nil else { return }
        let primary = primaryGreeting
        let secondary = secondaryGreeting
        displayedText = primary

        cycleTask = Task { @MainActor in
            let primaryTraceDuration: Duration = reduceMotion ? .milliseconds(350) : .milliseconds(1050)
            do {
                try await Task.sleep(for: primaryTraceDuration)
                try await Task.sleep(for: .milliseconds(1600))
            } catch {
                return
            }
            guard !Task.isCancelled, !userPickedLanguage, !hasRunIntroCycle else { return }
            hasRunIntroCycle = true

            showGreeting(secondary)
            let secondaryTraceDuration: Duration = reduceMotion ? .milliseconds(300) : .milliseconds(950)
            do {
                try await Task.sleep(for: secondaryTraceDuration)
                try await Task.sleep(for: .milliseconds(1400))
            } catch {
                return
            }
            guard !Task.isCancelled, !userPickedLanguage else { return }
            showGreeting(primaryGreeting)
            cycleTask = nil
        }
    }

    private func showGreeting(_ text: String) {
        if reduceMotion {
            withAnimation(FillMotion.gentleFade) {
                displayedText = text
                generation += 1
            }
        } else {
            withAnimation(.easeOut(duration: 0.16)) {
                displayedText = text
                generation += 1
            }
        }
    }

    // MARK: - CoreText Glyph Extraction & Cache

    private struct CachedGlyphSet: @unchecked Sendable {
        let glyphs: [CGPath]
        let size: CGSize
    }

    private final class GlyphCache: @unchecked Sendable {
        let lock = NSLock()
        var entries: [String: CachedGlyphSet] = [:]
    }

    private static let cache = GlyphCache()

    /// Extracts Y-flipped, origin-normalized CoreText glyph outlines for a greeting string.
    /// Cached statically by `(text, fontSize)` so switching back and forth does zero repeated shaping.
    static func extractGlyphPaths(text: String, fontSize: CGFloat) -> (glyphs: [CGPath], size: CGSize) {
        let key = "\(text)|\(Int((fontSize * 2).rounded()))"
        cache.lock.lock()
        if let hit = cache.entries[key] {
            cache.lock.unlock()
            return (hit.glyphs, hit.size)
        }
        cache.lock.unlock()

        let isCJK = text.unicodeScalars.contains { scalar in
            (0x2E80...0x9FFF).contains(scalar.value) || (0xF900...0xFAFF).contains(scalar.value)
        }
        let baseFont = resolveFont(fontSize: fontSize, isCJK: isCJK)
        let kern = isCJK ? fontSize * 0.04 : -fontSize * 0.012
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): baseFont,
            NSAttributedString.Key(kCTKernAttributeName as String): kern
        ]
        let attributed = NSAttributedString(string: text, attributes: attributes)
        let line = CTLineCreateWithAttributedString(attributed)
        let runs = CTLineGetGlyphRuns(line) as? [CTRun] ?? []

        var rawPaths: [CGPath] = []
        for run in runs {
            let count = CTRunGetGlyphCount(run)
            guard count > 0 else { continue }
            var glyphs = Array(repeating: CGGlyph(0), count: count)
            var positions = Array(repeating: CGPoint.zero, count: count)
            let range = CFRange(location: 0, length: count)
            CTRunGetGlyphs(run, range, &glyphs)
            CTRunGetPositions(run, range, &positions)

            let cfFont = CFDictionaryGetValue(CTRunGetAttributes(run), Unmanaged.passUnretained(kCTFontAttributeName).toOpaque())
            let runFont = cfFont.map { Unmanaged<CTFont>.fromOpaque($0).takeUnretainedValue() } ?? baseFont

            for index in 0..<count {
                var transform = CGAffineTransform(translationX: positions[index].x, y: positions[index].y)
                if let path = CTFontCreatePathForGlyph(runFont, glyphs[index], &transform),
                   !path.isEmpty {
                    rawPaths.append(path)
                }
            }
        }

        guard let firstBounds = rawPaths.first?.boundingBoxOfPath else {
            return ([], .zero)
        }
        let unionBounds = rawPaths.dropFirst().reduce(firstBounds) { partial, path in
            partial.union(path.boundingBoxOfPath)
        }
        guard !unionBounds.isNull, !unionBounds.isEmpty, unionBounds.width > 0, unionBounds.height > 0 else {
            return ([], .zero)
        }

        // Flip CoreGraphics Y-up coordinates into SwiftUI Y-down space anchored at top-left (0, 0).
        var flip = CGAffineTransform(
            a: 1, b: 0,
            c: 0, d: -1,
            tx: -unionBounds.minX,
            ty: unionBounds.maxY
        )
        let normalized = rawPaths.compactMap { $0.copy(using: &flip) }
        let size = CGSize(width: unionBounds.width, height: unionBounds.height)

        let entry = CachedGlyphSet(glyphs: normalized, size: size)
        cache.lock.lock()
        cache.entries[key] = entry
        cache.lock.unlock()

        return (normalized, size)
    }

    private static func resolveFont(fontSize: CGFloat, isCJK: Bool) -> CTFont {
        if isCJK {
            let descriptor = CTFontDescriptorCreateWithAttributes([
                kCTFontNameAttribute: "PingFangSC-Medium"
            ] as CFDictionary)
            if let matched = CTFontDescriptorCreateMatchingFontDescriptor(descriptor, nil) {
                return CTFontCreateWithFontDescriptor(matched, fontSize, nil)
            }
            return CTFontCreateUIFontForLanguage(.system, fontSize, "zh-Hans" as CFString)
                ?? systemMediumFont(size: fontSize)
        }

        let displayDescriptor = CTFontDescriptorCreateWithAttributes([
            kCTFontNameAttribute: "SFProDisplay-Medium"
        ] as CFDictionary)
        if let matched = CTFontDescriptorCreateMatchingFontDescriptor(displayDescriptor, nil) {
            return CTFontCreateWithFontDescriptor(matched, fontSize, nil)
        }
        return systemMediumFont(size: fontSize)
    }

    private static func systemMediumFont(size: CGFloat) -> CTFont {
        #if os(macOS)
        return NSFont.systemFont(ofSize: size, weight: .medium) as CTFont
        #else
        return UIFont.systemFont(ofSize: size, weight: .medium) as CTFont
        #endif
    }
}

private struct GreetingWordTrace: View {
    let text: String
    let fontSize: CGFloat
    let reduceMotion: Bool

    private let glyphSet: (paths: [Path], size: CGSize, isCJK: Bool)
    @State private var traceProgress: [CGFloat]
    @State private var fillProgress: [CGFloat]

    init(text: String, fontSize: CGFloat, reduceMotion: Bool) {
        self.text = text
        self.fontSize = fontSize
        self.reduceMotion = reduceMotion
        let extracted = GreetingGlyphStage.extractGlyphPaths(text: text, fontSize: fontSize)
        let paths = extracted.glyphs.map { Path($0) }
        let isCJK = text.unicodeScalars.contains { scalar in
            (0x2E80...0x9FFF).contains(scalar.value) || (0xF900...0xFAFF).contains(scalar.value)
        }
        self.glyphSet = (paths, extracted.size, isCJK)
        _traceProgress = State(initialValue: Array(repeating: reduceMotion ? 1 : 0, count: paths.count))
        _fillProgress = State(initialValue: Array(repeating: 0, count: paths.count))
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(glyphSet.paths.enumerated()), id: \.offset) { index, path in
                let trace = index < traceProgress.count ? traceProgress[index] : (reduceMotion ? 1 : 0)
                let fill = index < fillProgress.count ? fillProgress[index] : 0

                ZStack(alignment: .topLeading) {
                    path
                        .fill(Color.primary)
                        .opacity(fill)

                    if !reduceMotion {
                        path
                            .trim(from: 0, to: trace)
                            .stroke(
                                Color.primary,
                                style: StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round)
                            )
                            .opacity(0.82 * (1 - fill))
                    }
                }
                .offset(y: reduceMotion ? 0 : (1 - trace) * 5)
            }
        }
        .frame(width: glyphSet.size.width, height: glyphSet.size.height, alignment: .topLeading)
        .padding(4)
        .task {
            await play()
        }
    }

    @MainActor
    private func play() async {
        let count = glyphSet.paths.count
        guard count > 0 else { return }

        if reduceMotion {
            withAnimation(FillMotion.gentleFade) {
                for index in 0..<count {
                    traceProgress[index] = 1
                    fillProgress[index] = 1
                }
            }
            return
        }

        let stagger: TimeInterval = glyphSet.isCJK ? 0.14 : 0.065
        await withTaskGroup(of: Void.self) { group in
            for index in 0..<count {
                let startDelay = Double(index) * stagger
                group.addTask { @MainActor in
                    if startDelay > 0 {
                        do { try await Task.sleep(for: .seconds(startDelay)) } catch { return }
                    }
                    guard !Task.isCancelled else { return }
                    withAnimation(FillMotion.greetingTrace) {
                        traceProgress[index] = 1
                    }
                    do { try await Task.sleep(for: .seconds(0.28)) } catch { return }
                    guard !Task.isCancelled else { return }
                    withAnimation(FillMotion.greetingFill) {
                        fillProgress[index] = 1
                    }
                }
            }
        }
    }
}
