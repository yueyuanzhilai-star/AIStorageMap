#!/usr/bin/env swift
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// An original storage-layer mark. All artwork is drawn here at every icon scale.
let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: UInt32, opacity: CGFloat = 1) -> CGColor {
    CGColor(
        colorSpace: colorSpace,
        components: [
            CGFloat((hex >> 16) & 255) / 255,
            CGFloat((hex >> 8) & 255) / 255,
            CGFloat(hex & 255) / 255,
            opacity,
        ]
    )!
}

func gradient(_ colors: [CGColor]) -> CGGradient {
    CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: nil)!
}

func linearFill(_ path: CGPath, in context: CGContext, colors: [CGColor], from: CGPoint, to: CGPoint) {
    context.saveGState()
    context.addPath(path)
    context.clip()
    context.drawLinearGradient(
        gradient(colors), start: from, end: to,
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
    context.restoreGState()
}

func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

func approach(_ start: CGPoint, _ end: CGPoint) -> CGPoint {
    point(start.x + (end.x - start.x) * 0.10, start.y + (end.y - start.y) * 0.10)
}

func deckPath(centerY: CGFloat) -> CGPath {
    let corners = [point(512, centerY - 111), point(786, centerY), point(512, centerY + 111), point(238, centerY)]
    let path = CGMutablePath()
    path.move(to: approach(corners[0], corners[3]))
    for (index, corner) in corners.enumerated() {
        path.addLine(to: approach(corner, corners[(index + 3) % 4]))
        path.addQuadCurve(to: approach(corner, corners[(index + 1) % 4]), control: corner)
    }
    path.closeSubpath()
    return path
}

func drawDeck(
    in context: CGContext, y: CGFloat,
    lid: [UInt32], bevel: [UInt32], rim: UInt32, uppermost: Bool
) {
    let thickness: CGFloat = 54
    let surface = deckPath(centerY: y)
    let scale = context.ctm.a

    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -14 * scale), blur: 22 * scale,
                      color: color(0x01120E, opacity: 0.43))
    context.setFillColor(color(bevel[1]))
    context.addPath(deckPath(centerY: y + thickness))
    context.fillPath()
    context.restoreGState()

    // Two lit faces give the mark depth without noisy texture at small sizes.
    let faces = CGMutablePath()
    faces.move(to: point(249, y - 6))
    faces.addLine(to: point(775, y - 6))
    faces.addLine(to: point(775, y + 62))
    faces.addLine(to: point(512, y + 165))
    faces.addLine(to: point(249, y + 62))
    faces.closeSubpath()
    linearFill(faces, in: context, colors: bevel.map { color($0) },
               from: point(255, y + 36), to: point(779, y + 86))

    context.setStrokeColor(color(rim, opacity: 0.17))
    context.setLineCap(.round)
    context.setLineJoin(.round)
    context.setLineWidth(3)
    context.move(to: point(252, y + 62))
    context.addLine(to: point(512, y + 165))
    context.addLine(to: point(772, y + 62))
    context.strokePath()

    linearFill(surface, in: context, colors: lid.map { color($0) },
               from: point(359, y - 86), to: point(646, y + 107))
    context.setStrokeColor(color(rim, opacity: 0.62))
    context.setLineWidth(3.5)
    context.addPath(surface)
    context.strokePath()

    if uppermost {
        // A small indicator is included only on larger representations.
        context.setLineCap(.round)
        context.setLineWidth(13)
        context.setStrokeColor(color(0x155846, opacity: 0.46))
        context.move(to: point(435, y + 17))
        context.addLine(to: point(528, y + 55))
        context.strokePath()
        context.setFillColor(color(0xF3FFF2, opacity: 0.88))
        context.fillEllipse(in: CGRect(x: 553, y: y + 46, width: 13, height: 13))
    }
}

func drawSmallMark(in context: CGContext) {
    // Tiny Dock and Finder icons trade the glass edges for clear separation.
    context.setLineWidth(53)
    context.setLineCap(.round)
    context.setLineJoin(.round)
    for (y, tint): (CGFloat, UInt32) in [(626, 0x65BA9A), (511, 0x9CE0BE)] {
        context.setStrokeColor(color(tint))
        context.move(to: point(265, y))
        context.addLine(to: point(512, y + 100))
        context.addLine(to: point(759, y))
        context.strokePath()
    }
    linearFill(deckPath(centerY: 395), in: context, colors: [color(0xE7F9E7), color(0x7CD0AD)],
               from: point(337, 305), to: point(669, 541))
}

func iconImage(size: Int) -> CGImage {
    let context = CGContext(
        data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
        space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    let scale = CGFloat(size) / 1024
    // Work in top-down 1024pt coordinates.
    context.translateBy(x: 0, y: CGFloat(size))
    context.scaleBy(x: scale, y: -scale)

    let frame = CGRect(x: 95, y: 88, width: 834, height: 834)
    let tile = CGPath(roundedRect: frame, cornerWidth: 190, cornerHeight: 190, transform: nil)
    context.saveGState()
    context.clip(to: CGRect(x: 64, y: 64, width: 896, height: 896))
    if size > 32 {
        context.setShadow(offset: CGSize(width: 0, height: -13 * scale), blur: 20 * scale,
                          color: color(0x000D0A, opacity: 0.45))
    }
    context.setFillColor(color(0x102D25))
    context.addPath(tile)
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(tile)
    context.clip()
    context.drawLinearGradient(
        gradient([color(0x2D594B), color(0x143A30), color(0x0A201C)]),
        start: point(235, 120), end: point(856, 947),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
    context.drawRadialGradient(
        gradient([color(0x8DEFCA, opacity: 0.24), color(0x8DEFCA, opacity: 0)]),
        startCenter: point(745, 244), startRadius: 20,
        endCenter: point(745, 244), endRadius: 484, options: .drawsBeforeStartLocation
    )
    // The hairline follows the top edge and fades into the darker backing.
    let inset = CGPath(roundedRect: frame.insetBy(dx: 3, dy: 3), cornerWidth: 187, cornerHeight: 187, transform: nil)
    let bevel = inset.copy(strokingWithWidth: 5, lineCap: .round, lineJoin: .round, miterLimit: 1)
    linearFill(bevel, in: context, colors: [color(0xECFFF6, opacity: 0.34), color(0x7BE6C1, opacity: 0.07)],
               from: point(145, 100), to: point(880, 896))
    if size <= 32 {
        drawSmallMark(in: context)
    } else {
        drawDeck(in: context, y: 625, lid: [0x3C8C6E, 0x28614F], bevel: [0x235344, 0x34755D, 0x214F41], rim: 0x74C7A7, uppermost: false)
        drawDeck(in: context, y: 511, lid: [0x78C9A5, 0x3B9675], bevel: [0x397A61, 0x58AA88, 0x34735A], rim: 0xA5E5C6, uppermost: false)
        drawDeck(in: context, y: 397, lid: [0xE7F9E7, 0xA0E8C5, 0x75CAAA], bevel: [0x60AE90, 0x90D7B8, 0x4A9F7F], rim: 0xF5FFF5, uppermost: true)
    }
    context.restoreGState()
    return context.makeImage()!
}

func encodePNG(_ image: CGImage) throws -> Data {
    let output = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else {
        throw CocoaError(.fileWriteUnknown)
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else {
        throw CocoaError(.fileWriteUnknown)
    }
    return output as Data
}

func appendLength(_ length: Int, to bytes: inout Data) {
    let value = UInt32(length).bigEndian
    withUnsafeBytes(of: value) { bytes.append(contentsOf: $0) }
}

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("Usage: swift scripts/generate-icon.swift Resources/AppIcon.icns\n".utf8))
    exit(64)
}
let output = URL(fileURLWithPath: CommandLine.arguments[1])
// ICNS is a length-prefixed container of image records. Retina records use their
// own type even when another representation has the same pixel dimensions.
let representations = [
    ("icp4", 16), ("icp5", 32), ("icp6", 64), ("ic07", 128), ("ic08", 256), ("ic09", 512),
    ("ic11", 32), ("ic12", 64), ("ic13", 256), ("ic14", 512), ("ic10", 1024),
]
var records = Data()
for (type, size) in representations {
    let image = try encodePNG(iconImage(size: size))
    records.append(contentsOf: type.utf8)
    appendLength(8 + image.count, to: &records)
    records.append(image)
}
var icon = Data("icns".utf8)
appendLength(8 + records.count, to: &icon)
icon.append(records)
try icon.write(to: output, options: .atomic)
