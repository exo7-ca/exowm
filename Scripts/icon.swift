// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily
//
// Draws exowm's icon into an icon set: `xcrun swift Scripts/icon.swift <dir>.iconset`, then `iconutil`
// makes Resources/AppIcon.icns from it (`make icon` does both). Three columns on a light squircle: the
// focused one in the focus border's blue, a stack of two, and one more.

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

func hex(_ value: UInt32) -> CGColor {
    CGColor(srgbRed: CGFloat(value >> 16 & 0xFF) / 255, green: CGFloat(value >> 8 & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255, alpha: 1)
}

/// On Apple's 1024-point icon grid: an 824-point squircle with a margin of 100 all round.
func draw(_ context: CGContext) {
    let shape = CGRect(x: 100, y: 100, width: 824, height: 824)
    context.addPath(CGPath(roundedRect: shape, cornerWidth: 184, cornerHeight: 184, transform: nil))
    context.clip()
    let paper = CGGradient(colorsSpace: sRGB, colors: [hex(0xFBFAF7), hex(0xDEDCD6)] as CFArray, locations: nil)!
    context.drawLinearGradient(paper, start: CGPoint(x: 100, y: 924), end: CGPoint(x: 924, y: 100), options: [])

    let top: CGFloat = 790, bottom: CGFloat = 234, width: CGFloat = 210, gap: CGFloat = 30
    let half = (top - bottom - gap) / 2
    let blocks: [(CGRect, CGColor)] = [
        (CGRect(x: 167, y: bottom, width: width, height: top - bottom), hex(0x0091FF)),
        (CGRect(x: 407, y: top - half, width: width, height: half), hex(0x2E2F33)),
        (CGRect(x: 407, y: bottom, width: width, height: half), hex(0x6E6F75)),
        (CGRect(x: 647, y: bottom, width: width, height: top - bottom), hex(0x2E2F33)),
    ]
    for (rect, colour) in blocks {
        context.addPath(CGPath(roundedRect: rect, cornerWidth: 40, cornerHeight: 40, transform: nil))
        context.setFillColor(colour)
        context.fillPath()
    }
}

func writePNG(pixels: Int, to url: URL) {
    let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    draw(context)
    let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    guard CGImageDestinationFinalize(destination) else { fatalError("couldn't write \(url.path)") }
}

guard CommandLine.arguments.count == 2, CommandLine.arguments[1].hasSuffix(".iconset") else {
    FileHandle.standardError.write("usage: icon.swift <dir>.iconset\n".data(using: .utf8)!)
    exit(2)
}
let iconset = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for points in [16, 32, 128, 256, 512] {
    writePNG(pixels: points, to: iconset.appendingPathComponent("icon_\(points)x\(points).png"))
    writePNG(pixels: points * 2, to: iconset.appendingPathComponent("icon_\(points)x\(points)@2x.png"))
}
