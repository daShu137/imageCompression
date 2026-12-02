import CoreGraphics
import CWebPBridge
import Foundation

public enum QualityPreset: String, Sendable, CaseIterable {
    case high, medium, low
    public var title: String {
        switch self { case .high: "高 (30%)"; case .medium: "中 (50%)"; case .low: "低 (70%)" }
    }
    public var subtitle: String {
        switch self {
        case .high: "强压缩 · 体积最小"
        case .medium: "均衡 · 推荐"
        case .low: "轻压缩 · 画质优先"
        }
    }
    var quality: Double {
        switch self { case .high: 0.30; case .medium: 0.50; case .low: 0.70 }
    }
    var palette: PaletteSetting {
        switch self {
        case .high: PaletteSetting(64, 35, 0.6)
        case .medium: PaletteSetting(128, 60, 0.8)
        case .low: PaletteSetting(256, 85, 1)
        }
    }
}

public enum CompressionMode: Sendable {
    case targetSize(targetKB: Int)
    case quality(QualityPreset)
}

public enum CompressionStatus: Sendable {
    case ready, alreadyUnderTarget, targetUnreachable, noFurtherReduction
}

public struct CompressionResult: Sendable {
    public let data: Data
    public let previewImage: CGImage
    /// 结果字节的实际格式，复用原图时记录原始格式。
    public let outputFormat: ImageFormat
    public let status: CompressionStatus
    public let appliedQualitySummary: String
    public let elapsedMs: Int
    public var byteCount: Int { data.count }
}

struct PaletteSetting {
    let colors: Int32
    let quality: Int
    let dither: Float

    init(_ colors: Int32, _ quality: Int, _ dither: Float) {
        self.colors = colors
        self.quality = quality
        self.dither = dither
    }

    var label: String { "\(colors) 色 · 量化质量 \(quality)" }
}

public enum CompressionEngine {
    private static let pngSteps: [PaletteSetting] = [
        .init(16, 10, 0.3), .init(24, 18, 0.35), .init(32, 25, 0.45), .init(48, 30, 0.52),
        .init(64, 35, 0.6), .init(96, 48, 0.7), .init(128, 60, 0.8), .init(160, 72, 0.9),
        .init(208, 85, 0.95), .init(256, 95, 1)
    ]

    private struct Candidate {
        let data: Data
        let summary: String
    }

    /// 缓存同一轮搜索使用的像素，逐轮检查取消，最终只解码被选中的产物。
    public static func compress(_ asset: ImageAsset, mode: CompressionMode,
                                outputFormat: ImageFormat? = nil) throws -> CompressionResult {
        let targetFormat = outputFormat ?? asset.format
        // 唯一允许的跨格式路径是不含透明像素的 PNG 转 JPEG。
        guard targetFormat == asset.format ||
                (asset.format == .png && targetFormat == .jpeg && !asset.hasTransparentPixels) else {
            throw ImageError.encoding
        }
        let start = DispatchTime.now().uptimeNanoseconds
        func result(_ candidate: Candidate?, _ status: CompressionStatus) throws -> CompressionResult {
            try Task.checkCancellation()
            let preview = try candidate.map { try ImageLoaderService.decode($0.data, format: targetFormat) }
                ?? asset.normalizedCGImage
            guard preview.width == asset.pixelWidth, preview.height == asset.pixelHeight else {
                throw ImageError.encoding
            }
            return CompressionResult(data: candidate?.data ?? asset.originalData, previewImage: preview,
                                     outputFormat: candidate == nil ? asset.format : targetFormat,
                                     status: status, appliedQualitySummary: candidate?.summary ?? "原图",
                                     elapsedMs: Int((DispatchTime.now().uptimeNanoseconds - start) / 1_000_000))
        }

        let target: Int?
        switch mode {
        case .targetSize(let kb):
            guard (1...51200).contains(kb) else { throw ImageError.invalidTarget }
            target = kb * 1024
            if asset.originalByteCount <= kb * 1024 { return try result(nil, .alreadyUnderTarget) }
        case .quality: target = nil
        }

        // JPEG 质量搜索的各轮共用同一张无 Alpha 原尺寸图，避免反复绘制。
        let image = try targetFormat == .jpeg
            ? ImageLoaderService.jpegSource(asset.normalizedCGImage) : asset.normalizedCGImage
        let raster = try (targetFormat == .png || targetFormat == .webp) ? PixelRaster(image) : nil
        func encode(_ quality: Double, _ palette: PaletteSetting? = nil) throws -> Candidate {
            try Task.checkCancellation()
            let data: Data
            switch targetFormat {
            case .png:
                guard let raster, let palette else { throw ImageError.encoding }
                data = try raster.png(palette)
            case .webp:
                guard let raster else { throw ImageError.encoding }
                data = try raster.webp(quality)
            case .jpeg, .heic:
                data = try ImageLoaderService.encodeImageIO(image, type: targetFormat.type, quality: quality)
            }
            return Candidate(data: data, summary: palette?.label ?? "\(Int((quality * 100).rounded()))% 编码质量")
        }

        if case .quality(let preset) = mode {
            let candidate = try encode(preset.quality, targetFormat == .png ? preset.palette : nil)
            return candidate.data.count >= asset.originalByteCount
                ? try result(nil, .noFurtherReduction) : try result(candidate, .ready)
        }
        guard let target else { throw ImageError.invalidTarget }
        var smallest: Candidate?
        var best: Candidate?
        func sample(_ candidate: Candidate) -> Bool {
            let size = candidate.data.count
            if smallest.map({ size < $0.data.count }) ?? true { smallest = candidate }
            if size <= target { best = candidate; return true }
            return false
        }

        if targetFormat == .png {
            var low = 0, high = pngSteps.count - 1
            while low <= high {
                let middle = (low + high) / 2
                if sample(try encode(0, pngSteps[middle])) { low = middle + 1 }
                else { high = middle - 1 }
            }
        } else {
            var low = 0.05, high = 0.95
            for _ in 0..<8 {
                let quality = (low + high) / 2
                let candidate = try encode(quality)
                if sample(candidate) {
                    if candidate.data.count * 100 >= target * 95 { break }
                    low = quality
                } else { high = quality }
            }
            if best == nil {
                if !sample(try encode(0.05)) { _ = sample(try encode(0.01)) }
            } else if best.map({ $0.data.count * 100 < target * 95 }) == true && high == 0.95 {
                _ = sample(try encode(0.95))
            }
        }
        if let best { return try result(best, .ready) }
        if targetFormat == .png, let smallest, smallest.data.count >= asset.originalByteCount {
            return try result(nil, .targetUnreachable)
        }
        return try result(smallest, .targetUnreachable)
    }
}

/// 将 Core Graphics 的预乘像素转换为本地编码器使用的直通 RGBA。
private struct PixelRaster {
    let width: Int32
    let height: Int32
    let alpha: Bool
    let bytes: Data
    let icc: Data

    init(_ image: CGImage) throws {
        let w = image.width, h = image.height
        let (pixels, overflow) = w.multipliedReportingOverflow(by: h)
        guard !overflow, pixels <= Int.max / 4, w <= Int32.max / 4, h <= Int32.max else {
            throw ImageError.encoding
        }
        width = Int32(w)
        height = Int32(h)
        alpha = image.hasAlpha
        guard let space = (image.colorSpace?.model == .rgb ? image.colorSpace : nil)
                ?? CGColorSpace(name: CGColorSpace.sRGB) else { throw ImageError.encoding }
        icc = space.copyICCData().map { $0 as Data } ?? Data()
        var rgba = Data(count: pixels * 4)
        try rgba.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) in
            guard let context = CGContext(data: buffer.baseAddress, width: w, height: h,
                                          bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                throw ImageError.encoding
            }
            context.setBlendMode(.copy)
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            if image.hasAlpha {
                let values = buffer.bindMemory(to: UInt8.self)
                for row in 0..<h {
                    try Task.checkCancellation()
                    for offset in stride(from: row * w * 4, to: (row + 1) * w * 4, by: 4) {
                        let a = Int(values[offset + 3])
                        if a == 0 || a == 255 { continue }
                        for c in 0..<3 {
                            values[offset + c] = UInt8(min(255, (Int(values[offset + c]) * 255 + a / 2) / a))
                        }
                    }
                }
            }
        }
        bytes = rgba
    }

    func png(_ palette: PaletteSetting) throws -> Data {
        var size = 0
        let encoded = bytes.withUnsafeBytes { rgba in
            icc.withUnsafeBytes { profile in
                lc_png(rgba.bindMemory(to: UInt8.self).baseAddress, width, height, palette.colors,
                       Int32(palette.quality), palette.dither, profile.bindMemory(to: UInt8.self).baseAddress, icc.count,
                       { Task.isCancelled }, &size)
            }
        }
        return try consume(encoded, size: size, deallocator: .custom { bytes, _ in lc_png_free(bytes) })
    }

    func webp(_ quality: Double) throws -> Data {
        var size = 0
        let encoded = bytes.withUnsafeBytes {
            lc_webp($0.bindMemory(to: UInt8.self).baseAddress, width, height, alpha,
                    Float(quality * 100), { Task.isCancelled }, &size)
        }
        let raw = try consume(encoded, size: size, deallocator: .custom { bytes, _ in lc_webp_free(bytes) })
        guard !icc.isEmpty else { return raw }

        // 为普通与扩展 WebP 统一添加 ICCP，并保留 VP8X 的实际 Alpha 标志。
        let extended = raw[12..<16].elementsEqual("VP8X".utf8)
        var header = extended ? Data(raw[20..<30]) : Data(repeating: 0, count: 10)
        header[0] |= 0x20
        for (offset, dimension) in [(4, width - 1), (7, height - 1)] {
            for byte in 0..<3 { header[offset + byte] = UInt8(truncatingIfNeeded: dimension >> (8 * byte)) }
        }
        var payload = Data("WEBPVP8X".utf8)
        payload.append(contentsOf: [10, 0, 0, 0])
        payload.append(header)
        payload.append(contentsOf: "ICCP".utf8)
        appendSize(icc.count, to: &payload)
        payload.append(icc)
        if icc.count % 2 != 0 { payload.append(0) }
        payload.append(contentsOf: raw.dropFirst(extended ? 30 : 12))
        var output = Data("RIFF".utf8)
        appendSize(payload.count, to: &output)
        output.append(payload)
        return output
    }

    private func appendSize(_ size: Int, to data: inout Data) {
        for byte in 0..<4 { data.append(UInt8(truncatingIfNeeded: size >> (byte * 8))) }
    }

    private func consume(_ pointer: UnsafeMutablePointer<UInt8>?, size: Int, deallocator: Data.Deallocator) throws -> Data {
        guard let pointer else {
            try Task.checkCancellation()
            throw ImageError.encoding
        }
        return Data(bytesNoCopy: pointer, count: size, deallocator: deallocator)
    }
}
