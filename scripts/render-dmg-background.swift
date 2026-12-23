import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

// Pure headless CoreGraphics/CoreText renderer — intentionally NO AppKit/NSApplication import
// so DMG packaging works with zero display wake.

private let canvasWidth: CGFloat = 660
private let canvasHeight: CGFloat = 440

private func finderY(_ y: CGFloat) -> CGFloat {
    canvasHeight - y
}

private func makeRoundedRect(centerX: CGFloat, centerY: CGFloat, size: CGFloat, radius: CGFloat) -> CGPath {
    let rect = CGRect(
        x: centerX - size / 2,
        y: finderY(centerY) - size / 2,
        width: size,
        height: size
    )
    return CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

private func drawCenteredText(
    _ text: String,
    in ctx: CGContext,
    fontName: String,
    fontSize: CGFloat,
    color: CGColor,
    centerY: CGFloat
) {
    let font = CTFontCreateWithName(fontName as CFString, fontSize, nil)
    let attributes: [NSAttributedString.Key: Any] = [
        NSAttributedString.Key(kCTFontAttributeName as String): font,
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
    ]
    let attributed = NSAttributedString(string: text, attributes: attributes)
    let line = CTLineCreateWithAttributedString(attributed)
    var ascent: CGFloat = 0
    var descent: CGFloat = 0
    var leading: CGFloat = 0
    let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
    let baselineY = finderY(centerY) - (ascent - descent) / 2
    ctx.saveGState()
    ctx.textMatrix = .identity
    ctx.textPosition = CGPoint(x: (canvasWidth - width) / 2, y: baselineY)
    CTLineDraw(line, ctx)
    ctx.restoreGState()
}

private func renderPNG(scale: CGFloat, outputURL: URL) throws {
    let pixelWidth = Int(canvasWidth * scale)
    let pixelHeight = Int(canvasHeight * scale)
    guard let srgb = CGColorSpace(name: CGColorSpace.sRGB),
          let ctx = CGContext(
              data: nil,
              width: pixelWidth,
              height: pixelHeight,
              bitsPerComponent: 8,
              bytesPerRow: 0,
              space: srgb,
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
          ) else {
        throw NSError(domain: "RenderDMGBackground", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to create CGContext"])
    }

    ctx.scaleBy(x: scale, y: scale)
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.setAllowsFontSmoothing(true)
    ctx.setShouldSmoothFonts(true)

    // Soft paper light gray monochrome background: sRGB(0.976, 0.976, 0.978)
    let bgColor = CGColor(colorSpace: srgb, components: [0.976, 0.976, 0.978, 1.0])!
    ctx.setFillColor(bgColor)
    ctx.fill(CGRect(x: 0, y: 0, width: canvasWidth, height: canvasHeight))

    let guideFill = CGColor(colorSpace: srgb, components: [0, 0, 0, 0.015])!
    let guideStroke = CGColor(colorSpace: srgb, components: [0, 0, 0, 0.085])!
    let lineColor = CGColor(colorSpace: srgb, components: [0, 0, 0, 0.24])!
    let chevronColor = CGColor(colorSpace: srgb, components: [0, 0, 0, 0.36])!
    let dividerColor = CGColor(colorSpace: srgb, components: [0, 0, 0, 0.07])!
    let primaryTextColor = CGColor(colorSpace: srgb, components: [0, 0, 0, 0.86])!
    let secondaryTextColor = CGColor(colorSpace: srgb, components: [0, 0, 0, 0.46])!

    // Main drag stage drop guides at Finder (175, 176) and (485, 176)
    for centerX in [CGFloat(175), CGFloat(485)] {
        let guide = makeRoundedRect(centerX: centerX, centerY: 176, size: 108, radius: 24)
        ctx.saveGState()
        ctx.addPath(guide)
        ctx.setFillColor(guideFill)
        ctx.fillPath()
        ctx.addPath(guide)
        ctx.setStrokeColor(guideStroke)
        ctx.setLineWidth(1.0)
        ctx.strokePath()
        ctx.restoreGState()
    }

    // Horizontal hairline (x = 252 ... 408, y = 176) with minimalist 6pt chevron arrow head
    let lineY = finderY(176)
    ctx.saveGState()
    ctx.setStrokeColor(lineColor)
    ctx.setLineWidth(1.0)
    ctx.setLineCap(.round)
    ctx.move(to: CGPoint(x: 252, y: lineY))
    ctx.addLine(to: CGPoint(x: 408, y: lineY))
    ctx.strokePath()

    ctx.setStrokeColor(chevronColor)
    ctx.setLineWidth(1.1)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.move(to: CGPoint(x: 402, y: lineY + 5.5))
    ctx.addLine(to: CGPoint(x: 408, y: lineY))
    ctx.addLine(to: CGPoint(x: 402, y: lineY - 5.5))
    ctx.strokePath()
    ctx.restoreGState()

    // Centered primary and secondary taglines
    drawCenteredText(
        "希望这是你最后一次，打开应用查额度",
        in: ctx,
        fontName: "PingFangSC-Medium",
        fontSize: 15,
        color: primaryTextColor,
        centerY: 264
    )
    drawCenteredText(
        "拖入右侧 Applications · 此后在菜单栏一眼看清额度",
        in: ctx,
        fontName: "PingFangSC-Regular",
        fontSize: 11.5,
        color: secondaryTextColor,
        centerY: 288
    )

    // Hairline divider separating main drag stage from bottom utility row (y = 314)
    let divY = finderY(314)
    ctx.saveGState()
    ctx.setStrokeColor(dividerColor)
    ctx.setLineWidth(0.75)
    ctx.move(to: CGPoint(x: 56, y: divY))
    ctx.addLine(to: CGPoint(x: 604, y: divY))
    ctx.strokePath()
    ctx.restoreGState()

    guard let image = ctx.makeImage() else {
        throw NSError(domain: "RenderDMGBackground", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to make CGImage"])
    }
    guard let dest = CGImageDestinationCreateWithURL(outputURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        throw NSError(domain: "RenderDMGBackground", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to create PNG destination"])
    }
    let dpi = 72.0 * Double(scale)
    let props: [CFString: Any] = [
        kCGImagePropertyDPIWidth: dpi,
        kCGImagePropertyDPIHeight: dpi
    ]
    CGImageDestinationAddImage(dest, image, props as CFDictionary)
    guard CGImageDestinationFinalize(dest) else {
        throw NSError(domain: "RenderDMGBackground", code: 4, userInfo: [NSLocalizedDescriptionKey: "Failed to finalize PNG"])
    }
}

let args = Array(CommandLine.arguments.dropFirst())
guard let outputTIFFPath = args.first else {
    fputs("用法：swift scripts/render-dmg-background.swift <output-tiff-path> [--png-2x <path>]\n", stderr)
    exit(2)
}

var png2xInspectionPath: String?
if let flagIdx = args.firstIndex(of: "--png-2x"), flagIdx + 1 < args.count {
    png2xInspectionPath = args[flagIdx + 1]
}

let fm = FileManager.default
let outputTIFFURL = URL(fileURLWithPath: outputTIFFPath)
let tempDir = fm.temporaryDirectory.appendingPathComponent("fill-dmg-bg-\(UUID().uuidString)", isDirectory: true)
try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
defer {
    try? fm.removeItem(at: tempDir)
}

let png1x = tempDir.appendingPathComponent("bg-1x.png")
let png2x = tempDir.appendingPathComponent("bg-2x.png")

try renderPNG(scale: 1.0, outputURL: png1x)
try renderPNG(scale: 2.0, outputURL: png2x)

if let inspectionPath = png2xInspectionPath {
    let destURL = URL(fileURLWithPath: inspectionPath)
    try fm.createDirectory(at: destURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    if fm.fileExists(atPath: destURL.path) {
        try fm.removeItem(at: destURL)
    }
    try fm.copyItem(at: png2x, to: destURL)
}

try fm.createDirectory(at: outputTIFFURL.deletingLastPathComponent(), withIntermediateDirectories: true)

let tiffutil = Process()
tiffutil.executableURL = URL(fileURLWithPath: "/usr/bin/tiffutil")
tiffutil.arguments = ["-cathidpicheck", png1x.path, png2x.path, "-out", outputTIFFURL.path]
let errPipe = Pipe()
tiffutil.standardOutput = Pipe()
tiffutil.standardError = errPipe
try tiffutil.run()
let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
tiffutil.waitUntilExit()
guard tiffutil.terminationStatus == 0 else {
    let message = String(data: errData, encoding: .utf8) ?? "tiffutil failed"
    fputs("tiffutil 错误：\(message)\n", stderr)
    exit(1)
}
