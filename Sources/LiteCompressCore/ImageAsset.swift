import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum ImageFormat: String, Sendable, CaseIterable {
    case jpeg, png, webp, heic

    public var type: UTType {
        switch self {
        case .jpeg: .jpeg
        case .png: .png
        case .webp: .webP
        case .heic: .heic
        }
    }

    public var label: String { self == .heic ? "HEIC / HEIF" : rawValue.uppercased() }

    public init?(fileExtension: String) {
        switch fileExtension.lowercased() {
        case "jpg", "jpeg": self = .jpeg
        case "png": self = .png
        case "webp": self = .webp
        case "heic", "heif": self = .heic
        default: return nil
        }
    }
}

public enum ImageError: LocalizedError {
    case unsupported, damaged, animated, encoding, invalidTarget
    public var errorDescription: String? {
        switch self {
        case .unsupported: "暂不支持该格式，请选择 JPEG、PNG、WebP 或 HEIC 图片"
        case .damaged: "图片文件已损坏或无法解析"
        case .animated: "暂不支持动图，请选择静态图片"
        case .encoding: "无法在原尺寸下编码此图片"
        case .invalidTarget: "请输入 1 ~ 51200 之间的整数"
        }
    }
}

/// 缓存已纠正方向的全分辨率像素，以及可直接复用的输入文件字节。
public struct ImageAsset: Sendable {
    public let id = UUID()
    public let sourceURL: URL?
    public let originalFileName: String
    public let originalExtension: String
    public let format: ImageFormat
    public let originalData: Data
    public let normalizedCGImage: CGImage
    /// PNG 由加载器检查实际像素，其他格式沿用通道信息。
    public let hasTransparentPixels: Bool
    public var originalByteCount: Int { originalData.count }
    public var pixelWidth: Int { normalizedCGImage.width }
    public var pixelHeight: Int { normalizedCGImage.height }

    init(sourceURL: URL?, originalFileName: String, originalExtension: String, format: ImageFormat,
         originalData: Data, normalizedCGImage: CGImage, hasTransparentPixels: Bool? = nil) {
        self.sourceURL = sourceURL
        self.originalFileName = originalFileName
        self.originalExtension = originalExtension
        self.format = format
        self.originalData = originalData
        self.normalizedCGImage = normalizedCGImage
        self.hasTransparentPixels = hasTransparentPixels ?? normalizedCGImage.hasAlpha
    }
}

public enum ImageLoaderService {
    public static func load(_ url: URL) throws -> ImageAsset {
        guard url.isFileURL, ImageFormat(fileExtension: url.pathExtension) != nil else {
            throw ImageError.unsupported
        }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        try Task.checkCancellation()
        return try load(Data(contentsOf: url), named: url.deletingPathExtension().lastPathComponent,
                        extension: url.pathExtension, sourceURL: url)
    }

    public static func load(_ data: Data, named name: String, extension suffix: String,
                            sourceURL: URL? = nil) throws -> ImageAsset {
        guard let format = ImageFormat(fileExtension: suffix) else { throw ImageError.unsupported }
        let image = try decode(data, format: format, validateInput: true)
        let hasTransparentPixels = try format == .png ? pngHasTransparentPixels(image) : image.hasAlpha
        return ImageAsset(sourceURL: sourceURL, originalFileName: name, originalExtension: suffix,
                          format: format, originalData: data, normalizedCGImage: image,
                          hasTransparentPixels: hasTransparentPixels)
    }

    /// 统一像素布局后逐行检查 Alpha，区分带 Alpha 通道的截图和真正透明的图片。
    private static func pngHasTransparentPixels(_ image: CGImage) throws -> Bool {
        guard image.hasAlpha else { return false }
        try Task.checkCancellation()
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        // 16 位 PNG 保留 Alpha 精度，避免 65534 等近不透明值在 RGBA8 中舍入为 255。
        let is16Bit = image.bitsPerComponent > 8
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
            | (is16Bit ? CGBitmapInfo.byteOrder16Little.rawValue : 0)
        guard let space = rgbColorSpace(for: image),
              let context = CGContext(data: nil, width: image.width, height: image.height,
                                      bitsPerComponent: is16Bit ? 16 : 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: bitmapInfo),
              let data = context.data else { throw ImageError.encoding }
        context.setBlendMode(.copy)
        context.draw(image, in: bounds)
        for row in 0..<image.height {
            try Task.checkCancellation()
            let rowData = data.advanced(by: row * context.bytesPerRow)
            if is16Bit {
                let pixels = rowData.assumingMemoryBound(to: UInt16.self)
                for column in 0..<image.width where pixels[column * 4 + 3] != UInt16.max { return true }
            } else {
                let pixels = rowData.assumingMemoryBound(to: UInt8.self)
                for column in 0..<image.width where pixels[column * 4 + 3] < 255 { return true }
            }
        }
        return false
    }

    /// 剪贴板位图先规范化成 PNG，再沿用路径导入的压缩和命名逻辑。
    public static func clipboard(_ data: Data, date: Date = Date()) throws -> ImageAsset {
        let image = try decode(data)
        let png = try encodeImageIO(image, type: .png)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd_HHmmss"
        return try load(png, named: "clipboard_\(formatter.string(from: date))", extension: "png")
    }

    static func decode(_ data: Data, format: ImageFormat? = nil,
                       validateInput: Bool = false) throws -> CGImage {
        try Task.checkCancellation()
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source) as String? else { throw ImageError.damaged }
        if let format, type != format.type.identifier,
           !(format == .heic && type == UTType.heif.identifier) {
            throw ImageError.damaged
        }
        if validateInput {
            if CGImageSourceGetCount(source) > 1 ||
                (format == .webp && data.dropFirst(12).prefix(4).elementsEqual("VP8X".utf8)
                 && (data.dropFirst(20).first ?? 0) & 0x02 != 0) {
                throw ImageError.animated
            }
        }

        let index = format == .heic ? CGImageSourceGetPrimaryImageIndex(source) : 0
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        let orientation = properties?[kCGImagePropertyOrientation] as? Int ?? 1
        let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        let image: CGImage?
        if (2...8).contains(orientation),
           let width = properties?[kCGImagePropertyPixelWidth] as? Int,
           let height = properties?[kCGImagePropertyPixelHeight] as? Int,
           width > 0, height > 0 {
            // 使用全尺寸的方向变换，避免先解码原像素、再解码一次方向图。
            let transformOptions = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: max(width, height),
                kCGImageSourceShouldCacheImmediately: true
            ] as CFDictionary
            guard let corrected = CGImageSourceCreateThumbnailAtIndex(source, index, transformOptions),
                  corrected.width == (orientation >= 5 ? height : width),
                  corrected.height == (orientation >= 5 ? width : height) else {
                throw ImageError.damaged
            }
            image = corrected
        } else {
            image = CGImageSourceCreateImageAtIndex(source, index, options)
        }
        guard let image, CGImageSourceGetStatusAtIndex(source, index) == .statusComplete else {
            throw ImageError.damaged
        }
        return image
    }

    static func encodeImageIO(_ image: CGImage, type: UTType, quality: Double? = nil) throws -> Data {
        let outputImage = try type == .jpeg ? jpegSource(image) : image
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else {
            throw ImageError.encoding
        }
        // 只从解码像素构造输出，原容器中的 EXIF、GPS 和缩略图不会传递到编码端。
        var properties: [CFString: Any] = [kCGImageDestinationEmbedThumbnail: false]
        if let quality { properties[kCGImageDestinationLossyCompressionQuality] = quality }
        CGImageDestinationAddImage(destination, outputImage, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ImageError.encoding }
        try Task.checkCancellation()
        return data as Data
    }

    /// 保留原像素尺寸与 RGB 色彩空间，生成 ImageIO 可直接写入 JPEG 的无 Alpha 像素。
    static func jpegSource(_ image: CGImage) throws -> CGImage {
        guard image.hasAlpha else { return image }
        try Task.checkCancellation()
        guard let space = rgbColorSpace(for: image),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw ImageError.encoding
        }
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(bounds)
        context.setBlendMode(.copy)
        context.draw(image, in: bounds)
        guard let output = context.makeImage() else { throw ImageError.encoding }
        return output
    }

    private static func rgbColorSpace(for image: CGImage) -> CGColorSpace? {
        (image.colorSpace?.model == .rgb ? image.colorSpace : nil) ?? CGColorSpace(name: CGColorSpace.sRGB)
    }
}

public extension CGImage {
    var hasAlpha: Bool {
        switch alphaInfo {
        case .first, .last, .premultipliedFirst, .premultipliedLast, .alphaOnly: true
        default: false
        }
    }
}
