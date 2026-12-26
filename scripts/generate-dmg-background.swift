#!/usr/bin/env swift
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

let canvasWidthPt: CGFloat = 600
let canvasHeightPt: CGFloat = 400
let defaultIconCenterYFromTopPt: CGFloat = 228
let defaultLabelOffsetFromIconYPt: CGFloat = 74.5
let defaultLeftIconCenterXPt: CGFloat = 165
let defaultRightIconCenterXPt: CGFloat = 435
let sRGBSpace = CGColorSpace(name: CGColorSpace.sRGB)!

struct LayoutConfig {
    let outputPath: String
    let previewPNGPath: String?
    let leftIconCenterXPt: CGFloat
    let rightIconCenterXPt: CGFloat
    let iconCenterYFromTopPt: CGFloat
    let labelCenterYFromTopPt: CGFloat
}

enum GeneratorError: Error {
    case usage(String)
    case runtime(String)

    var exitCode: Int32 {
        switch self {
        case .usage: return 2
        case .runtime: return 1
        }
    }

    var message: String {
        switch self {
        case .usage(let msg), .runtime(let msg): return msg
        }
    }
}

func usageText() -> String {
    """
    Usage: generate-dmg-background.swift --output <path.{tiff,tif,png}> [options]

    Options:
      -o, --output <path>       Output image path (.tiff, .tif, or .png)
      --preview-png <path>      Optional 2x PNG preview output path
      --left-icon-x <pt>        Left icon center X in points (default: 165)
      --right-icon-x <pt>       Right icon center X in points (default: 435)
      --icon-y <pt>             Icon center Y from top in points (default: 228)
      --label-y <pt>            Label pill center Y from top in points (default: icon-y + 74.5)
      -h, --help                Show this help message
    """
}

func parseCoordinate(_ raw: String, flag: String, maxBound: CGFloat) throws -> CGFloat {
    guard let value = Double(raw), value.isFinite, value > 0, CGFloat(value) < maxBound else {
        throw GeneratorError.usage("\(flag) requires a finite number between 0 and \(Int(maxBound))")
    }
    return CGFloat(value)
}

func parseArguments() throws -> LayoutConfig? {
    var outputPath: String?
    var previewPNGPath: String?
    var leftIconX = defaultLeftIconCenterXPt
    var rightIconX = defaultRightIconCenterXPt
    var iconY = defaultIconCenterYFromTopPt
    var labelY: CGFloat?

    var index = 1
    let args = CommandLine.arguments
    while index < args.count {
        switch args[index] {
        case "--output", "-o":
            index += 1
            guard index < args.count, !args[index].isEmpty else {
                throw GeneratorError.usage("--output requires a non-empty value")
            }
            outputPath = args[index]
        case "--preview-png":
            index += 1
            guard index < args.count, !args[index].isEmpty else {
                throw GeneratorError.usage("--preview-png requires a non-empty value")
            }
            previewPNGPath = args[index]
        case "--left-icon-x":
            index += 1
            guard index < args.count else {
                throw GeneratorError.usage("--left-icon-x requires a value")
            }
            leftIconX = try parseCoordinate(args[index], flag: "--left-icon-x", maxBound: canvasWidthPt)
        case "--right-icon-x":
            index += 1
            guard index < args.count else {
                throw GeneratorError.usage("--right-icon-x requires a value")
            }
            rightIconX = try parseCoordinate(args[index], flag: "--right-icon-x", maxBound: canvasWidthPt)
        case "--icon-y":
            index += 1
            guard index < args.count else {
                throw GeneratorError.usage("--icon-y requires a value")
            }
            iconY = try parseCoordinate(args[index], flag: "--icon-y", maxBound: canvasHeightPt)
        case "--label-y":
            index += 1
            guard index < args.count else {
                throw GeneratorError.usage("--label-y requires a value")
            }
            labelY = try parseCoordinate(args[index], flag: "--label-y", maxBound: canvasHeightPt)
        case "-h", "--help":
            print(usageText())
            return nil
        default:
            throw GeneratorError.usage("unknown argument '\(args[index])'")
        }
        index += 1
    }

    guard let outputPath, !outputPath.isEmpty else {
        throw GeneratorError.usage("--output is required")
    }

    let ext = URL(fileURLWithPath: outputPath).pathExtension.lowercased()
    guard ext == "tiff" || ext == "tif" || ext == "png" else {
        throw GeneratorError.usage("--output must have extension .tiff, .tif, or .png (got '.\(ext)')")
    }

    let resolvedLabelY = labelY ?? (iconY + defaultLabelOffsetFromIconYPt)
    guard resolvedLabelY > 0 && resolvedLabelY < canvasHeightPt else {
        throw GeneratorError.usage("resolved label Y (\(resolvedLabelY)) falls outside canvas height \(Int(canvasHeightPt))")
    }

    return LayoutConfig(
        outputPath: outputPath,
        previewPNGPath: previewPNGPath,
        leftIconCenterXPt: leftIconX,
        rightIconCenterXPt: rightIconX,
        iconCenterYFromTopPt: iconY,
        labelCenterYFromTopPt: resolvedLabelY
    )
}

func color(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ alpha: CGFloat = 1.0) -> CGColor {
    CGColor(
        colorSpace: sRGBSpace,
        components: [red / 255.0, green / 255.0, blue / 255.0, alpha]
    )!
}

func cgY(fromTop topY: CGFloat) -> CGFloat {
    canvasHeightPt - topY
}

func cgRect(x: CGFloat, topY: CGFloat, width: CGFloat, height: CGFloat) -> CGRect {
    CGRect(x: x, y: canvasHeightPt - topY - height, width: width, height: height)
}

func makeSystemFont(size: CGFloat, weight: CGFloat) -> CTFont {
    let base = CTFontCreateUIFontForLanguage(.system, size, nil)!
    let baseDesc = CTFontCopyFontDescriptor(base)
    let traits: [CFString: Any] = [kCTFontWeightTrait: weight]
    let attrs: [CFString: Any] = [kCTFontTraitsAttribute: traits]
    let desc = CTFontDescriptorCreateCopyWithAttributes(baseDesc, attrs as CFDictionary)
    return CTFontCreateWithFontDescriptor(desc, size, nil)
}

func makeTextLine(
    text: String,
    fontSize: CGFloat,
    weight: CGFloat,
    textColor: CGColor,
    kern: CGFloat
) -> (line: CTLine, width: CGFloat, capHeight: CGFloat, ascent: CGFloat, descent: CGFloat) {
    let font = makeSystemFont(size: fontSize, weight: weight)
    let attrs: [NSAttributedString.Key: Any] = [
        NSAttributedString.Key(kCTFontAttributeName as String): font,
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): textColor,
        NSAttributedString.Key(kCTKernAttributeName as String): kern,
    ]
    let attrString = NSAttributedString(string: text, attributes: attrs)
    let line = CTLineCreateWithAttributedString(attrString)
    var ascent: CGFloat = 0
    var descent: CGFloat = 0
    var leading: CGFloat = 0
    let width = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
    let capHeight = CTFontGetCapHeight(font)
    return (line, width, capHeight, ascent, descent)
}

func drawCenteredText(
    in ctx: CGContext,
    text: String,
    fontSize: CGFloat,
    weight: CGFloat,
    textColor: CGColor,
    kern: CGFloat,
    centerYFromTop: CGFloat
) {
    let measured = makeTextLine(
        text: text,
        fontSize: fontSize,
        weight: weight,
        textColor: textColor,
        kern: kern
    )

    ctx.saveGState()
    ctx.textMatrix = .identity
    ctx.textPosition = CGPoint(
        x: (canvasWidthPt - measured.width) / 2.0,
        y: cgY(fromTop: centerYFromTop) - measured.capHeight / 2.0
    )
    CTLineDraw(measured.line, ctx)
    ctx.restoreGState()
}

func drawRadialGlow(
    in ctx: CGContext,
    center: CGPoint,
    radius: CGFloat,
    innerColor: CGColor,
    outerColor: CGColor
) {
    guard let gradient = CGGradient(
        colorsSpace: sRGBSpace,
        colors: [innerColor, outerColor] as CFArray,
        locations: [0.0, 1.0]
    ) else { return }

    ctx.drawRadialGradient(
        gradient,
        startCenter: center,
        startRadius: 0,
        endCenter: center,
        endRadius: radius,
        options: [.drawsAfterEndLocation]
    )
}

func drawEllipticalGlow(
    in ctx: CGContext,
    center: CGPoint,
    radiusX: CGFloat,
    radiusY: CGFloat,
    angleDegrees: CGFloat,
    innerColor: CGColor,
    outerColor: CGColor
) {
    ctx.saveGState()
    ctx.translateBy(x: center.x, y: center.y)
    ctx.rotate(by: angleDegrees * .pi / 180.0)
    ctx.scaleBy(x: radiusX, y: radiusY)
    drawRadialGlow(
        in: ctx,
        center: .zero,
        radius: 1.0,
        innerColor: innerColor,
        outerColor: outerColor
    )
    ctx.restoreGState()
}

func drawTahoeBackdrop(in ctx: CGContext) {
    if let baseGradient = CGGradient(
        colorsSpace: sRGBSpace,
        colors: [
            color(8, 14, 30, 1.0),
            color(16, 39, 86, 1.0),
            color(24, 52, 114, 1.0),
            color(18, 28, 72, 1.0),
        ] as CFArray,
        locations: [0.0, 0.36, 0.70, 1.0]
    ) {
        ctx.drawLinearGradient(
            baseGradient,
            start: CGPoint(x: 0, y: 0),
            end: CGPoint(x: canvasWidthPt, y: canvasHeightPt),
            options: []
        )
    }

    // Layered Tahoe-inspired sapphire, azure, and indigo light washes.
    drawEllipticalGlow(
        in: ctx,
        center: CGPoint(x: 135, y: cgY(fromTop: 105)),
        radiusX: 310,
        radiusY: 190,
        angleDegrees: -18,
        innerColor: color(24, 122, 245, 0.42),
        outerColor: color(24, 122, 245, 0.0)
    )
    drawEllipticalGlow(
        in: ctx,
        center: CGPoint(x: 490, y: cgY(fromTop: 120)),
        radiusX: 280,
        radiusY: 210,
        angleDegrees: 22,
        innerColor: color(76, 86, 224, 0.38),
        outerColor: color(76, 86, 224, 0.0)
    )
    drawEllipticalGlow(
        in: ctx,
        center: CGPoint(x: 310, y: cgY(fromTop: 225)),
        radiusX: 340,
        radiusY: 145,
        angleDegrees: -12,
        innerColor: color(56, 189, 248, 0.24),
        outerColor: color(56, 189, 248, 0.0)
    )
    drawEllipticalGlow(
        in: ctx,
        center: CGPoint(x: 120, y: cgY(fromTop: 345)),
        radiusX: 270,
        radiusY: 150,
        angleDegrees: 14,
        innerColor: color(14, 62, 152, 0.36),
        outerColor: color(14, 62, 152, 0.0)
    )
    drawEllipticalGlow(
        in: ctx,
        center: CGPoint(x: 495, y: cgY(fromTop: 350)),
        radiusX: 250,
        radiusY: 150,
        angleDegrees: -15,
        innerColor: color(6, 12, 28, 0.55),
        outerColor: color(6, 12, 28, 0.0)
    )

    // Soft diagonal sheen echoing macOS Tahoe wallpapers without hard edges.
    drawEllipticalGlow(
        in: ctx,
        center: CGPoint(x: 300, y: cgY(fromTop: 235)),
        radiusX: 420,
        radiusY: 95,
        angleDegrees: 16,
        innerColor: color(90, 200, 250, 0.14),
        outerColor: color(90, 200, 250, 0.0)
    )
    drawEllipticalGlow(
        in: ctx,
        center: CGPoint(x: 420, y: cgY(fromTop: 185)),
        radiusX: 340,
        radiusY: 85,
        angleDegrees: 16,
        innerColor: color(99, 102, 241, 0.12),
        outerColor: color(99, 102, 241, 0.0)
    )

    // Gentle bottom vignette for crisp framing.
    if let vignette = CGGradient(
        colorsSpace: sRGBSpace,
        colors: [
            color(4, 8, 20, 0.0),
            color(4, 8, 20, 0.42),
        ] as CFArray,
        locations: [0.0, 1.0]
    ) {
        ctx.drawLinearGradient(
            vignette,
            start: CGPoint(x: 0, y: cgY(fromTop: 280)),
            end: CGPoint(x: 0, y: 0),
            options: []
        )
    }
}

func drawMagnifyingGlass(in ctx: CGContext, centerX: CGFloat, centerY: CGFloat, strokeColor: CGColor) {
    let radius: CGFloat = 6.8
    let lensCenter = CGPoint(x: centerX - 1.4, y: centerY + 1.4)
    let handleStartOffset = radius * 0.7071
    let handleLength: CGFloat = 5.2

    ctx.saveGState()
    ctx.setStrokeColor(strokeColor)
    ctx.setLineWidth(2.05)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)

    ctx.strokeEllipse(in: CGRect(
        x: lensCenter.x - radius,
        y: lensCenter.y - radius,
        width: radius * 2.0,
        height: radius * 2.0
    ))

    ctx.move(to: CGPoint(x: lensCenter.x + handleStartOffset, y: lensCenter.y - handleStartOffset))
    ctx.addLine(to: CGPoint(
        x: lensCenter.x + handleStartOffset + handleLength * 0.7071,
        y: lensCenter.y - handleStartOffset - handleLength * 0.7071
    ))
    ctx.strokePath()
    ctx.restoreGState()
}

func drawShortcutPill(in ctx: CGContext, rightEdgeX: CGFloat, centerY: CGFloat, text: String) {
    let measured = makeTextLine(
        text: text,
        fontSize: 11.5,
        weight: 0.23,
        textColor: color(220, 234, 255, 0.80),
        kern: 0.1
    )

    let paddingX: CGFloat = 10.5
    let pillHeight: CGFloat = 24.0
    let pillWidth = measured.width + paddingX * 2.0
    let rect = CGRect(
        x: rightEdgeX - pillWidth,
        y: centerY - pillHeight / 2.0,
        width: pillWidth,
        height: pillHeight
    )
    let path = CGPath(roundedRect: rect, cornerWidth: pillHeight / 2.0, cornerHeight: pillHeight / 2.0, transform: nil)

    ctx.saveGState()
    ctx.addPath(path)
    ctx.setFillColor(color(255, 255, 255, 0.08))
    ctx.fillPath()

    let insetRect = rect.insetBy(dx: 0.5, dy: 0.5)
    let borderPath = CGPath(
        roundedRect: insetRect,
        cornerWidth: insetRect.height / 2.0,
        cornerHeight: insetRect.height / 2.0,
        transform: nil
    )
    ctx.addPath(borderPath)
    ctx.setStrokeColor(color(255, 255, 255, 0.18))
    ctx.setLineWidth(0.75)
    ctx.strokePath()

    ctx.textMatrix = .identity
    ctx.textPosition = CGPoint(
        x: rect.minX + paddingX,
        y: centerY - measured.capHeight / 2.0
    )
    CTLineDraw(measured.line, ctx)
    ctx.restoreGState()
}

func drawLiquidGlassPanel(in ctx: CGContext, panelRect: CGRect, cornerRadius: CGFloat) {
    let panelPath = CGPath(
        roundedRect: panelRect,
        cornerWidth: cornerRadius,
        cornerHeight: cornerRadius,
        transform: nil
    )

    // Floating elevation shadow rendered via transparency layer so translucent fill composites cleanly.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 32, color: color(2, 6, 18, 0.56))
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)

    ctx.saveGState()
    ctx.addPath(panelPath)
    ctx.clip()

    if let glassFill = CGGradient(
        colorsSpace: sRGBSpace,
        colors: [
            color(42, 66, 108, 0.54),
            color(25, 42, 76, 0.52),
            color(18, 31, 58, 0.60),
        ] as CFArray,
        locations: [0.0, 0.52, 1.0]
    ) {
        ctx.drawLinearGradient(
            glassFill,
            start: CGPoint(x: panelRect.midX, y: panelRect.maxY),
            end: CGPoint(x: panelRect.midX, y: panelRect.minY),
            options: []
        )
    }

    // Soft specular sheen across top of glass surface.
    if let topSheen = CGGradient(
        colorsSpace: sRGBSpace,
        colors: [
            color(220, 238, 255, 0.14),
            color(180, 215, 255, 0.04),
            color(180, 215, 255, 0.0),
        ] as CFArray,
        locations: [0.0, 0.35, 1.0]
    ) {
        ctx.drawLinearGradient(
            topSheen,
            start: CGPoint(x: panelRect.midX, y: panelRect.maxY),
            end: CGPoint(x: panelRect.midX, y: panelRect.maxY - 64),
            options: []
        )
    }

    // Subtle radial luminosity inside the panel so both icons have crisp contrast.
    drawEllipticalGlow(
        in: ctx,
        center: CGPoint(x: panelRect.midX, y: panelRect.minY + panelRect.height * 0.42),
        radiusX: panelRect.width * 0.46,
        radiusY: panelRect.height * 0.38,
        angleDegrees: 0,
        innerColor: color(90, 175, 255, 0.12),
        outerColor: color(90, 175, 255, 0.0)
    )

    ctx.restoreGState()
    ctx.endTransparencyLayer()
    ctx.restoreGState()

    // Crisp Liquid Glass outer hairline rim with top-lit specular gradient.
    let insetRect = panelRect.insetBy(dx: 0.5, dy: 0.5)
    let rimPath = CGPath(
        roundedRect: insetRect,
        cornerWidth: cornerRadius - 0.5,
        cornerHeight: cornerRadius - 0.5,
        transform: nil
    )
    let strokedRim = rimPath.copy(
        strokingWithWidth: 1.0,
        lineCap: .butt,
        lineJoin: .miter,
        miterLimit: 4
    )

    ctx.saveGState()
    ctx.addPath(strokedRim)
    ctx.clip()
    if let rimGradient = CGGradient(
        colorsSpace: sRGBSpace,
        colors: [
            color(255, 255, 255, 0.36),
            color(196, 224, 255, 0.16),
            color(255, 255, 255, 0.12),
        ] as CFArray,
        locations: [0.0, 0.45, 1.0]
    ) {
        ctx.drawLinearGradient(
            rimGradient,
            start: CGPoint(x: panelRect.midX, y: panelRect.maxY),
            end: CGPoint(x: panelRect.midX, y: panelRect.minY),
            options: []
        )
    }
    ctx.restoreGState()
}

func drawLabelPill(
    in ctx: CGContext,
    centerX: CGFloat,
    centerY: CGFloat,
    width: CGFloat = 128,
    height: CGFloat = 22
) {
    let rect = CGRect(
        x: centerX - width / 2.0,
        y: centerY - height / 2.0,
        width: width,
        height: height
    )
    let radius = height / 2.0
    let pillPath = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    // Render shadow via a transparency layer so the frosted pill fill is only composited once.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -2), blur: 10, color: color(2, 8, 22, 0.36))
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)

    ctx.saveGState()
    ctx.addPath(pillPath)
    ctx.clip()
    if let pillGradient = CGGradient(
        colorsSpace: sRGBSpace,
        colors: [
            color(234, 242, 254, 0.86),
            color(208, 222, 244, 0.78),
        ] as CFArray,
        locations: [0.0, 1.0]
    ) {
        ctx.drawLinearGradient(
            pillGradient,
            start: CGPoint(x: centerX, y: rect.maxY),
            end: CGPoint(x: centerX, y: rect.minY),
            options: []
        )
    }
    ctx.restoreGState()

    let insetRect = rect.insetBy(dx: 0.5, dy: 0.5)
    let borderPath = CGPath(
        roundedRect: insetRect,
        cornerWidth: insetRect.height / 2.0,
        cornerHeight: insetRect.height / 2.0,
        transform: nil
    )
    ctx.setStrokeColor(color(255, 255, 255, 0.50))
    ctx.setLineWidth(0.9)
    ctx.addPath(borderPath)
    ctx.strokePath()

    ctx.endTransparencyLayer()
    ctx.restoreGState()
}

func drawInstallArrow(in ctx: CGContext, centerX: CGFloat, centerY: CGFloat) {
    let shaftStartX = centerX - 31
    let shaftEndX = centerX + 29
    let headSize: CGFloat = 10.5

    drawRadialGlow(
        in: ctx,
        center: CGPoint(x: centerX + 2, y: centerY),
        radius: 58,
        innerColor: color(56, 189, 248, 0.11),
        outerColor: color(56, 189, 248, 0.0)
    )

    ctx.saveGState()
    let shaftPath = CGMutablePath()
    shaftPath.move(to: CGPoint(x: shaftStartX, y: centerY))
    shaftPath.addLine(to: CGPoint(x: shaftEndX - 1.8, y: centerY))
    let strokedShaft = shaftPath.copy(
        strokingWithWidth: 2.6,
        lineCap: .round,
        lineJoin: .round,
        miterLimit: 4
    )
    ctx.addPath(strokedShaft)
    ctx.clip()
    if let arrowGradient = CGGradient(
        colorsSpace: sRGBSpace,
        colors: [
            color(90, 200, 250, 0.18),
            color(178, 226, 255, 0.72),
            color(245, 250, 255, 0.94),
        ] as CFArray,
        locations: [0.0, 0.6, 1.0]
    ) {
        ctx.drawLinearGradient(
            arrowGradient,
            start: CGPoint(x: shaftStartX, y: centerY),
            end: CGPoint(x: shaftEndX, y: centerY),
            options: []
        )
    }
    ctx.restoreGState()

    ctx.saveGState()
    ctx.setStrokeColor(color(242, 248, 255, 0.92))
    ctx.setLineWidth(2.6)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.move(to: CGPoint(x: shaftEndX - headSize, y: centerY + headSize * 0.80))
    ctx.addLine(to: CGPoint(x: shaftEndX, y: centerY))
    ctx.addLine(to: CGPoint(x: shaftEndX - headSize, y: centerY - headSize * 0.80))
    ctx.strokePath()
    ctx.restoreGState()
}

func renderBackground(scale: CGFloat, layout: LayoutConfig) throws -> CGImage {
    let pixelWidth = Int((canvasWidthPt * scale).rounded())
    let pixelHeight = Int((canvasHeightPt * scale).rounded())

    guard let ctx = CGContext(
        data: nil,
        width: pixelWidth,
        height: pixelHeight,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: sRGBSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        throw GeneratorError.runtime("failed to create CGContext")
    }

    ctx.scaleBy(x: scale, y: scale)
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.setAllowsFontSmoothing(true)
    ctx.setShouldSmoothFonts(true)

    drawTahoeBackdrop(in: ctx)

    // Floating Liquid Glass panel mirroring Mac Launcher's own NSPanel chrome.
    let panelRect = cgRect(x: 36, topY: 28, width: 528, height: 344)
    let panelCornerRadius: CGFloat = 24
    drawLiquidGlassPanel(in: ctx, panelRect: panelRect, cornerRadius: panelCornerRadius)

    // Search bar header inside the Liquid Glass panel.
    let searchBarHeight: CGFloat = 62
    let searchBarCenterY = cgY(fromTop: 28 + searchBarHeight / 2.0)

    drawMagnifyingGlass(
        in: ctx,
        centerX: panelRect.minX + 28,
        centerY: searchBarCenterY + 0.5,
        strokeColor: color(220, 234, 255, 0.78)
    )

    let titleMeasured = makeTextLine(
        text: "Mac Launcher",
        fontSize: 22,
        weight: 0.22,
        textColor: color(246, 249, 255, 0.98),
        kern: -0.35
    )
    let titleX = panelRect.minX + 50
    let titleBaselineY = searchBarCenterY - titleMeasured.capHeight / 2.0 - 0.5
    ctx.saveGState()
    ctx.textMatrix = .identity
    ctx.textPosition = CGPoint(x: titleX, y: titleBaselineY)
    CTLineDraw(titleMeasured.line, ctx)
    ctx.restoreGState()

    // Signature Apple Blue search caret beside the app title.
    let caretX = titleX + titleMeasured.width + 2.5
    let caretHeight: CGFloat = 22.0
    let caretCenterY = titleBaselineY + titleMeasured.capHeight / 2.0
    let caretRect = CGRect(
        x: caretX,
        y: caretCenterY - caretHeight / 2.0,
        width: 2.0,
        height: caretHeight
    )
    let caretPath = CGPath(roundedRect: caretRect, cornerWidth: 1.0, cornerHeight: 1.0, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 6, color: color(10, 132, 255, 0.65))
    ctx.setFillColor(color(56, 174, 255, 0.96))
    ctx.addPath(caretPath)
    ctx.fillPath()
    ctx.restoreGState()

    drawShortcutPill(
        in: ctx,
        rightEdgeX: panelRect.maxX - 18,
        centerY: searchBarCenterY,
        text: "⌥ Space"
    )

    // Hairline search bar divider clipped to panel width.
    let dividerY = cgY(fromTop: 28 + searchBarHeight)
    ctx.saveGState()
    ctx.setFillColor(color(255, 255, 255, 0.14))
    ctx.fill(CGRect(x: panelRect.minX + 1.0, y: dividerY, width: panelRect.width - 2.0, height: 1.0))
    ctx.restoreGState()

    // Pure CoreText rendering keeps the script headless-safe without AppKit.
    drawCenteredText(
        in: ctx,
        text: "Drag Mac Launcher to Applications to install",
        fontSize: 13.5,
        weight: 0.23,
        textColor: color(218, 232, 252, 0.88),
        kern: -0.1,
        centerYFromTop: 122
    )

    let iconCenterY = cgY(fromTop: layout.iconCenterYFromTopPt)

    // Balanced luminous lift behind icons so the dark MacLauncher icon and blue Applications folder both stand out.
    drawRadialGlow(
        in: ctx,
        center: CGPoint(x: layout.leftIconCenterXPt, y: iconCenterY),
        radius: 96,
        innerColor: color(118, 192, 255, 0.20),
        outerColor: color(118, 192, 255, 0.0)
    )
    drawRadialGlow(
        in: ctx,
        center: CGPoint(x: layout.rightIconCenterXPt, y: iconCenterY),
        radius: 96,
        innerColor: color(82, 168, 255, 0.15),
        outerColor: color(82, 168, 255, 0.0)
    )

    let arrowCenterX = (layout.leftIconCenterXPt + layout.rightIconCenterXPt) / 2.0
    drawInstallArrow(in: ctx, centerX: arrowCenterX, centerY: iconCenterY)

    // Subtle frosted light pills behind Finder's forced-black icon labels.
    let labelCenterY = cgY(fromTop: layout.labelCenterYFromTopPt)
    drawLabelPill(in: ctx, centerX: layout.leftIconCenterXPt, centerY: labelCenterY)
    drawLabelPill(in: ctx, centerX: layout.rightIconCenterXPt, centerY: labelCenterY)

    guard let image = ctx.makeImage() else {
        throw GeneratorError.runtime("failed to create output CGImage")
    }
    return image
}

func writePNG(_ image: CGImage, to url: URL, dpi: Double) throws {
    guard let destination = CGImageDestinationCreateWithURL(
        url as CFURL,
        UTType.png.identifier as CFString,
        1,
        nil
    ) else {
        throw GeneratorError.runtime("failed to create PNG destination at \(url.path)")
    }

    let properties: [CFString: Any] = [
        kCGImagePropertyDPIWidth: dpi,
        kCGImagePropertyDPIHeight: dpi,
    ]
    CGImageDestinationAddImage(destination, image, properties as CFDictionary)
    guard CGImageDestinationFinalize(destination) else {
        throw GeneratorError.runtime("failed to write PNG to \(url.path)")
    }
}

func run() -> Int32 {
    do {
        guard let layout = try parseArguments() else {
            return 0
        }

        let outputURL = URL(fileURLWithPath: layout.outputPath)
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("maclauncher-dmg-bg-\(UUID().uuidString)", isDirectory: true)

        do {
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(
                at: outputURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
        } catch {
            throw GeneratorError.runtime("failed to create directories: \(error.localizedDescription)")
        }
        defer {
            try? FileManager.default.removeItem(at: tempDir)
        }

        let image1x = try renderBackground(scale: 1.0, layout: layout)
        let image2x = try renderBackground(scale: 2.0, layout: layout)

        let png1xURL = tempDir.appendingPathComponent("background@1x.png")
        let png2xURL = tempDir.appendingPathComponent("background@2x.png")
        try writePNG(image1x, to: png1xURL, dpi: 72.0)
        try writePNG(image2x, to: png2xURL, dpi: 144.0)

        if let previewPNGPath = layout.previewPNGPath {
            let previewURL = URL(fileURLWithPath: previewPNGPath)
            do {
                try FileManager.default.createDirectory(
                    at: previewURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
            } catch {
                throw GeneratorError.runtime("failed to create preview directory: \(error.localizedDescription)")
            }
            try writePNG(image2x, to: previewURL, dpi: 144.0)
        }

        if outputURL.pathExtension.lowercased() == "png" {
            try writePNG(image2x, to: outputURL, dpi: 144.0)
        } else {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/tiffutil")
            process.arguments = ["-cathidpicheck", png1xURL.path, png2xURL.path, "-out", outputURL.path]
            do {
                try process.run()
                process.waitUntilExit()
                if process.terminationStatus != 0 {
                    throw GeneratorError.runtime("tiffutil exited with status \(process.terminationStatus)")
                }
            } catch let err as GeneratorError {
                throw err
            } catch {
                throw GeneratorError.runtime("failed to run tiffutil: \(error.localizedDescription)")
            }
        }

        return 0
    } catch let err as GeneratorError {
        fputs("Error: \(err.message)\n", stderr)
        return err.exitCode
    } catch {
        fputs("Error: \(error.localizedDescription)\n", stderr)
        return 1
    }
}

exit(run())
