import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// 用归一化坐标绘制统一图稿，每种图标尺寸独立栅格化。
func render(size: Int) throws -> Data {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    guard let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                                  bytesPerRow: size * 4, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        throw CocoaError(.fileWriteUnknown)
    }
    let scale = CGFloat(size) / 1024
    context.scaleBy(x: scale, y: scale)
    func color(_ red: CGFloat, _ green: CGFloat, _ blue: CGFloat, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(red: red, green: green, blue: blue, alpha: alpha)
    }
    func rounded(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ radius: CGFloat) -> CGPath {
        CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h),
               cornerWidth: radius, cornerHeight: radius, transform: nil)
    }
    func fill(_ shape: CGPath, _ tint: CGColor) {
        context.setFillColor(tint)
        context.addPath(shape)
        context.fillPath()
    }

    let tile = rounded(91, 91, 842, 842, 195)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -18), blur: 34, color: color(0.05, 0.12, 0.3, 0.37))
    fill(tile, color(0.10, 0.25, 0.67))
    context.restoreGState()
    context.addPath(tile)
    context.clip()
    let gradient = CGGradient(colorsSpace: space, colors: [
        color(0.10, 0.29, 0.71), color(0.25, 0.38, 0.89), color(0.40, 0.69, 0.99)
    ] as CFArray, locations: [0, 0.55, 1])!
    context.drawLinearGradient(gradient, start: CGPoint(x: 210, y: 130),
                               end: CGPoint(x: 800, y: 940), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    context.setStrokeColor(color(1, 1, 1, 0.23))
    context.setLineWidth(7)
    context.addPath(rounded(95, 95, 834, 834, 191))
    context.strokePath()

    let card = rounded(205, 245, 614, 519, 95)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -20), blur: 30, color: color(0.06, 0.13, 0.40, 0.4))
    fill(card, color(0.94, 0.97, 1))
    context.restoreGState()
    fill(rounded(242, 282, 540, 445, 68), color(0.79, 0.90, 1))
    context.setFillColor(color(1, 0.82, 0.45))
    context.fillEllipse(in: CGRect(x: 610, y: 550, width: 90, height: 90))

    let mountains = CGMutablePath()
    mountains.move(to: CGPoint(x: 275, y: 310))
    mountains.addLines(between: [CGPoint(x: 275, y: 387), CGPoint(x: 422, y: 580),
                                CGPoint(x: 528, y: 456), CGPoint(x: 630, y: 521),
                                CGPoint(x: 749, y: 380), CGPoint(x: 749, y: 310)])
    mountains.closeSubpath()
    fill(mountains, color(0.23, 0.44, 0.83))

    fill(rounded(599, 157, 239, 239, 75), color(0.09, 0.20, 0.49))
    context.setStrokeColor(color(1, 1, 1))
    context.setLineWidth(23)
    context.setLineCap(.round)
    context.setLineJoin(.round)
    context.move(to: CGPoint(x: 718, y: 327))
    context.addLine(to: CGPoint(x: 718, y: 244))
    context.move(to: CGPoint(x: 678, y: 280))
    context.addLines(between: [CGPoint(x: 718, y: 240), CGPoint(x: 758, y: 280)])
    context.move(to: CGPoint(x: 671, y: 219))
    context.addLine(to: CGPoint(x: 765, y: 219))
    context.strokePath()

    let png = NSMutableData()
    guard let image = context.makeImage(),
          let destination = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil)
    else { throw CocoaError(.fileWriteUnknown) }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
    return png as Data
}

// ICNS 包含十种 Retina 与标准尺寸资源。每个条目使用独立 PNG，长度以大端写入。
func appendLength(_ size: Int, to data: inout Data) {
    var length = UInt32(size).bigEndian
    withUnsafeBytes(of: &length) { data.append(contentsOf: $0) }
}

let variants = [
    ("icp4", 16), ("ic11", 32), ("icp5", 32), ("ic12", 64), ("ic07", 128),
    ("ic13", 256), ("ic08", 256), ("ic14", 512), ("ic09", 512), ("ic10", 1024)
]
var chunks = Data()
for (type, pixels) in variants {
    let png = try render(size: pixels)
    chunks.append(contentsOf: type.utf8)
    appendLength(png.count + 8, to: &chunks)
    chunks.append(png)
}
var icon = Data("icns".utf8)
appendLength(chunks.count + 8, to: &icon)
icon.append(chunks)
try icon.write(to: URL(fileURLWithPath: CommandLine.arguments[1]), options: .atomic)
