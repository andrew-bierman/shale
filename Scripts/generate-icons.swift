#!/usr/bin/env swift
// Generates macOS (transparent outside squircle) and iOS (opaque RGB) app icons
// from assets/shale-mark.png with editable background gradients.
//
// Usage (from repo root):
//   CLANG_MODULE_CACHE_PATH=~/.cache/shale/module-cache swift scripts/generate-icons.swift

import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - Editable Icon Style

struct IconStyle {
    // Deep slate-navy diagonal linear gradient
    static let gradientTopLeft = NSColor(srgbRed: 0.114, green: 0.149, blue: 0.220, alpha: 1.0)      // #1D2638
    static let gradientMid = NSColor(srgbRed: 0.082, green: 0.106, blue: 0.161, alpha: 1.0)          // #151B29
    static let gradientBottomRight = NSColor(srgbRed: 0.051, green: 0.071, blue: 0.106, alpha: 1.0)  // #0D121B

    // Subtle cyan top glow matching the front slate plate accent bar
    static let glowColor = NSColor(srgbRed: 0.220, green: 0.741, blue: 0.973, alpha: 0.14)           // #38BDF8 @ 14%
    static let rimHighlight = NSColor(srgbRed: 1.0, green: 1.0, blue: 1.0, alpha: 0.12)

    // macOS HIG squircle geometry on a 1024x1024 canvas
    static let macInsetRatio: CGFloat = 100.0 / 1024.0
    static let macCornerRadiusRatio: CGFloat = 185.0 / 1024.0
    static let macMarkScale: CGFloat = 0.78
    static let iosMarkScale: CGFloat = 0.72
}

// MARK: - Paths

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let markURL = root.appendingPathComponent("assets/shale-mark.png")
let iconsetDir = root.appendingPathComponent("App/Assets.xcassets/AppIcon.appiconset")

guard let markSource = CGImageSourceCreateWithURL(markURL as CFURL, nil),
      let markImage = CGImageSourceCreateImageAtIndex(markSource, 0, nil) else {
    fputs("Error: Could not load \(markURL.path)\n", stderr)
    exit(1)
}

try FileManager.default.createDirectory(at: iconsetDir, withIntermediateDirectories: true)

// MARK: - Rendering

func drawBackgroundAndMark(
    in ctx: CGContext,
    size: CGFloat,
    roundedSquircle: Bool
) {
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let canvasRect = CGRect(x: 0, y: 0, width: size, height: size)

    if roundedSquircle {
        ctx.clear(canvasRect)
    }

    let inset = roundedSquircle ? size * IconStyle.macInsetRatio : 0
    let tileRect = canvasRect.insetBy(dx: inset, dy: inset)
    let cornerRadius = roundedSquircle ? size * IconStyle.macCornerRadiusRatio : 0
    let tilePath = CGPath(
        roundedRect: tileRect,
        cornerWidth: cornerRadius,
        cornerHeight: cornerRadius,
        transform: nil
    )

    // Drop shadow behind macOS squircle
    if roundedSquircle {
        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -size * 0.018),
            blur: size * 0.032,
            color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.42)
        )
        ctx.addPath(tilePath)
        ctx.setFillColor(IconStyle.gradientMid.cgColor)
        ctx.fillPath()
        ctx.restoreGState()
    }

    // Clip to squircle (macOS) or full canvas (iOS)
    ctx.saveGState()
    ctx.addPath(tilePath)
    ctx.clip()

    // 1. Diagonal linear gradient (top-left -> bottom-right in CG bottom-left origin)
    let linearColors = [
        IconStyle.gradientTopLeft.cgColor,
        IconStyle.gradientMid.cgColor,
        IconStyle.gradientBottomRight.cgColor,
    ] as CFArray
    let linearLocations: [CGFloat] = [0.0, 0.52, 1.0]
    let linearGradient = CGGradient(colorsSpace: cs, colors: linearColors, locations: linearLocations)!
    ctx.drawLinearGradient(
        linearGradient,
        start: CGPoint(x: tileRect.minX, y: tileRect.maxY),
        end: CGPoint(x: tileRect.maxX, y: tileRect.minY),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )

    // 2. Subtle cyan radial glow near upper-left/top-center
    let glowColors = [
        IconStyle.glowColor.cgColor,
        IconStyle.glowColor.withAlphaComponent(0).cgColor,
    ] as CFArray
    let glowGradient = CGGradient(colorsSpace: cs, colors: glowColors, locations: [0.0, 1.0])!
    let glowCenter = CGPoint(
        x: tileRect.minX + tileRect.width * 0.38,
        y: tileRect.minY + tileRect.height * 0.72
    )
    ctx.drawRadialGradient(
        glowGradient,
        startCenter: glowCenter,
        startRadius: 0,
        endCenter: glowCenter,
        endRadius: tileRect.width * 0.68,
        options: []
    )

    // 3. Subtle inner rim highlight on macOS squircle
    if roundedSquircle {
        ctx.saveGState()
        ctx.addPath(tilePath)
        ctx.setStrokeColor(IconStyle.rimHighlight.cgColor)
        ctx.setLineWidth(max(1.5, size * 0.0025))
        ctx.strokePath()
        ctx.restoreGState()
    }

    // 4. Foreground transparent mark with soft grounding shadow
    let markScale = roundedSquircle ? IconStyle.macMarkScale : IconStyle.iosMarkScale
    let markSide = tileRect.width * markScale
    let markRect = CGRect(
        x: tileRect.midX - markSide / 2.0,
        y: tileRect.midY - markSide / 2.0,
        width: markSide,
        height: markSide
    )
    ctx.saveGState()
    ctx.interpolationQuality = .high
    ctx.setShadow(
        offset: CGSize(width: 0, height: -size * 0.014),
        blur: size * 0.028,
        color: CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.45)
    )
    ctx.draw(markImage, in: markRect)
    ctx.restoreGState()

    ctx.restoreGState()
}

func renderIcon(to filename: String, pixels: Int, roundedSquircle: Bool, opaque: Bool) throws {
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let bitmapInfo: UInt32 = opaque
        ? CGImageAlphaInfo.noneSkipLast.rawValue
        : CGImageAlphaInfo.premultipliedLast.rawValue

    guard let ctx = CGContext(
        data: nil,
        width: pixels,
        height: pixels,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: cs,
        bitmapInfo: bitmapInfo
    ) else {
        fatalError("Failed to create CGContext for \(filename)")
    }

    drawBackgroundAndMark(in: ctx, size: CGFloat(pixels), roundedSquircle: roundedSquircle)

    guard let outputImage = ctx.makeImage() else {
        fatalError("Failed to render CGImage for \(filename)")
    }

    let outURL = iconsetDir.appendingPathComponent(filename)
    guard let dest = CGImageDestinationCreateWithURL(outURL as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        fatalError("Failed to create destination for \(filename)")
    }
    CGImageDestinationAddImage(dest, outputImage, nil)
    precondition(CGImageDestinationFinalize(dest), "Failed to finalize PNG for \(filename)")
}

// MARK: - Generate Assets & Contents.json

try renderIcon(to: "AppIcon-mac-1024.png", pixels: 1024, roundedSquircle: true, opaque: false)
try renderIcon(to: "AppIcon-mac-512.png", pixels: 512, roundedSquircle: true, opaque: false)
try renderIcon(to: "AppIcon-ios-1024.png", pixels: 1024, roundedSquircle: false, opaque: true)

for stale in ["AppIcon-1024.png", "AppIcon-512.png"] {
    let staleURL = iconsetDir.appendingPathComponent(stale)
    if FileManager.default.fileExists(atPath: staleURL.path) {
        try FileManager.default.removeItem(at: staleURL)
    }
}

let contents: [String: Any] = [
    "images": [
        [
            "filename": "AppIcon-ios-1024.png",
            "idiom": "universal",
            "platform": "ios",
            "size": "1024x1024",
        ],
        [
            "filename": "AppIcon-mac-512.png",
            "idiom": "mac",
            "scale": "1x",
            "size": "512x512",
        ],
        [
            "filename": "AppIcon-mac-1024.png",
            "idiom": "mac",
            "scale": "2x",
            "size": "512x512",
        ],
    ],
    "info": [
        "author": "xcode",
        "version": 1,
    ],
]

let contentsData = try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
try contentsData.write(to: iconsetDir.appendingPathComponent("Contents.json"))
print("Generated Shale app icons in \(iconsetDir.path)")
