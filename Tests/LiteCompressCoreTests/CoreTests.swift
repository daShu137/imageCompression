import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import LiteCompressCore

struct CoreTests {
    /// 固定随机种子的多色图。可构造三种 Alpha 区域，也可仅调整末尾一个像素的 Alpha。
    private func fixture(width: Int = 640, height: Int = 440, alpha: Bool = false,
                         space: CGColorSpace = CGColorSpace(name: CGColorSpace.sRGB)!,
                         lastPixelAlpha: UInt8? = nil) -> CGImage {
        var state: UInt32 = 72
        var bytes = Data(capacity: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                state = 1664525 &* state &+ 1013904223
                let noise = Int(state >> 26)
                var opacity = alpha && x < width / 4 ? (y < height / 2 ? 0 : 130) : 255
                if let lastPixelAlpha, x == width - 1, y == height - 1 { opacity = Int(lastPixelAlpha) }
                for value in [(x / 2 + noise) % 256, (y + noise) % 256, (x + y * 2 + noise) % 256] {
                    bytes.append(UInt8(value * opacity / 255))
                }
                bytes.append(UInt8(opacity))
            }
        }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: width * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: alpha || lastPixelAlpha != nil
                                                ? CGImageAlphaInfo.premultipliedLast.rawValue
                                                : CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: CGDataProvider(data: bytes as CFData)!, decode: nil,
                       shouldInterpolate: false, intent: .defaultIntent)!
    }

    private func nativeAsset(_ format: ImageFormat, suffix: String, alpha: Bool = false,
                             space: CGColorSpace = CGColorSpace(name: CGColorSpace.sRGB)!) throws -> ImageAsset {
        let image = fixture(alpha: alpha, space: space)
        let data = try ImageLoaderService.encodeImageIO(image, type: format.type, quality: 1)
        return try ImageLoaderService.load(data, named: "demo.v2", extension: suffix)
    }

    private func assertDimensions(_ result: CompressionResult, _ asset: ImageAsset,
                                  sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(result.previewImage.width == asset.pixelWidth, sourceLocation: sourceLocation)
        #expect(result.previewImage.height == asset.pixelHeight, sourceLocation: sourceLocation)
    }

    private func assertAlpha(_ image: CGImage, sourceLocation: SourceLocation = #_sourceLocation) throws {
        #expect(image.hasAlpha, sourceLocation: sourceLocation)
        let w = image.width, h = image.height
        var values = [UInt8](repeating: 0, count: w * h * 4)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        try values.withUnsafeMutableBytes { bytes in
            let context = try #require(CGContext(data: bytes.baseAddress, width: w, height: h,
                                                  bitsPerComponent: 8, bytesPerRow: w * 4, space: space,
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        #expect(values[(w + 4) * 4 + 3] == 0, sourceLocation: sourceLocation)
        #expect(abs(Int(values[((h - 2) * w + 4) * 4 + 3]) - 130) <= 3, sourceLocation: sourceLocation)
        #expect(values[(w + w / 2) * 4 + 3] == 255, sourceLocation: sourceLocation)
    }

    @Test func testJPEGTrendsAndSignature() throws {
        let asset = try nativeAsset(.jpeg, suffix: "JpEg")
        let outputs = try QualityPreset.allCases.map { try CompressionEngine.compress(asset, mode: .quality($0)) }
        #expect(outputs[0].byteCount < outputs[1].byteCount)
        #expect(outputs[1].byteCount < outputs[2].byteCount)
        for output in outputs {
            #expect(output.status == .ready)
            #expect(Array(output.data.prefix(3)) == [0xff, 0xd8, 0xff])
            assertDimensions(output, asset)
        }
    }

    @Test func testPNGIndexedAlphaICCAndQualityTrends() throws {
        let space = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        let asset = try nativeAsset(.png, suffix: "PNG", alpha: true, space: space)
        let outputs = try QualityPreset.allCases.map { try CompressionEngine.compress(asset, mode: .quality($0)) }
        #expect(outputs[0].byteCount < outputs[1].byteCount)
        #expect(outputs[1].byteCount < outputs[2].byteCount)
        for output in outputs {
            #expect(output.byteCount < asset.originalByteCount / 2)
            #expect(Array(output.data.prefix(8)) == [137, 80, 78, 71, 13, 10, 26, 10])
            #expect(Array(output.data[24...25]) == [8, 3])
            for chunk in ["PLTE", "tRNS", "iCCP", "IDAT", "IEND"] {
                #expect(output.data.range(of: Data(chunk.utf8)) != nil)
            }
            assertDimensions(output, asset)
            try assertAlpha(output.previewImage)
            #expect(output.previewImage.colorSpace?.copyICCData() == asset.normalizedCGImage.colorSpace?.copyICCData())
        }
        let target = try CompressionEngine.compress(asset, mode: .targetSize(targetKB: 90))
        #expect(target.status == .ready)
        #expect(target.byteCount <= 90 * 1024)
        assertDimensions(target, asset)
        let limit = try CompressionEngine.compress(asset, mode: .targetSize(targetKB: 1))
        #expect(limit.status == .targetUnreachable)
        #expect(limit.byteCount > 1024)
        assertDimensions(limit, asset)
    }

    @Test func testWebPAlphaAndProfile() throws {
        let space = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        let png = try nativeAsset(.png, suffix: "png", alpha: true, space: space)
        // 高质量源图仍由 WebP 本地编码器生成，后续覆盖完整 WebP 导入和压缩路线。
        let input = ImageAsset(sourceURL: nil, originalFileName: "图", originalExtension: "WeBP", format: .webp,
                               originalData: png.originalData, normalizedCGImage: png.normalizedCGImage)
        let encoded = try CompressionEngine.compress(input, mode: .quality(.low))
        let webp = try ImageLoaderService.load(encoded.data, named: "图", extension: "WeBP")
        let output = try CompressionEngine.compress(webp, mode: .quality(.high))
        #expect(output.status == .ready)
        #expect(output.data.prefix(4).elementsEqual("RIFF".utf8))
        #expect(output.data[8..<12].elementsEqual("WEBP".utf8))
        #expect(output.data.range(of: Data("ICCP".utf8)) != nil)
        #expect(output.previewImage.colorSpace?.copyICCData() == webp.normalizedCGImage.colorSpace?.copyICCData())
        assertDimensions(output, webp)
        try assertAlpha(output.previewImage)
    }

    @Test func testHEICAndHEIFExtension() throws {
        let space = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        let asset = try nativeAsset(.heic, suffix: "HEIF", alpha: true, space: space)
        let outputs = try QualityPreset.allCases.map { try CompressionEngine.compress(asset, mode: .quality($0)) }
        #expect(asset.originalExtension == "HEIF")
        #expect(outputs[0].byteCount < outputs[1].byteCount)
        #expect(outputs[1].byteCount < outputs[2].byteCount)
        for output in outputs {
            #expect(output.status == .ready)
            #expect(output.data[4..<8].elementsEqual("ftyp".utf8))
            assertDimensions(output, asset)
            try assertAlpha(output.previewImage)
        }
    }

    @Test func testTargetSearchAndBoundaryStates() throws {
        let asset = try nativeAsset(.jpeg, suffix: "jpg")
        let converged = try CompressionEngine.compress(asset, mode: .targetSize(targetKB: 55))
        #expect(converged.status == .ready)
        #expect(converged.byteCount <= 55 * 1024)
        #expect(converged.byteCount > 47 * 1024)
        assertDimensions(converged, asset)
        let reused = try CompressionEngine.compress(asset, mode: .targetSize(targetKB: 51200))
        #expect(reused.status == .alreadyUnderTarget)
        #expect(reused.data == asset.originalData)
        let limit = try CompressionEngine.compress(asset, mode: .targetSize(targetKB: 1))
        #expect(limit.status == .targetUnreachable)
        #expect(limit.byteCount > 1024)
        assertDimensions(limit, asset)
        #expect(throws: (any Error).self) { try CompressionEngine.compress(asset, mode: .targetSize(targetKB: 0)) }
        let tiny = try ImageLoaderService.encodeImageIO(asset.normalizedCGImage, type: .jpeg, quality: 0.01)
        let smallAsset = try ImageLoaderService.load(tiny, named: "图", extension: "jpg")
        let fallback = try CompressionEngine.compress(smallAsset, mode: .quality(.low))
        #expect(fallback.status == .noFurtherReduction)
        #expect(fallback.data == tiny)
    }

    @Test func testOrientationAndMetadataRemoval() throws {
        let source = fixture(width: 120, height: 75)
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, ImageFormat.jpeg.type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, source, [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 37.5]
        ] as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        let asset = try ImageLoaderService.load(data as Data, named: "竖拍", extension: "jpg")
        #expect(asset.pixelWidth == 75)
        #expect(asset.pixelHeight == 120)
        let output = try CompressionEngine.compress(asset, mode: .quality(.high))
        #expect(output.status == .ready)
        assertDimensions(output, asset)
        let decoded = try #require(CGImageSourceCreateWithData(output.data as CFData, nil))
        let properties = CGImageSourceCopyPropertiesAtIndex(decoded, 0, nil) as? [CFString: Any]
        #expect(properties?[kCGImagePropertyOrientation] as? Int ?? 1 == 1)
        #expect(properties?[kCGImagePropertyGPSDictionary] == nil)
        #expect(throws: (any Error).self) { try ImageLoaderService.load(output.data, named: "伪装", extension: "png") }
        #expect(throws: (any Error).self) { try ImageLoaderService.load(Data(), named: "损坏", extension: "jpg") }
    }

    @Test func testDownloadsNamingAndConflicts() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let saver = DownloadSaverService(directory: directory)
        let asset = try nativeAsset(.jpeg, suffix: "JPG")
        let original = Data([1, 2, 3]), updated = Data([4, 5])
        let saved = try #require(try saver.saveNew(original, for: asset))
        #expect(saved.lastPathComponent == "demo.v2_compression.JPG")
        #expect(try saver.saveNew(updated, for: asset) == nil)
        #expect(try saver.resolve(.cancel, data: updated, asset: asset) == nil)
        #expect(try Data(contentsOf: saved) == original)
        for index in 1...2 {
            let other = try #require(try saver.resolve(.keepBoth, data: updated, asset: asset))
            #expect(other.lastPathComponent == "demo.v2_compression_\(index).JPG")
            #expect(try Data(contentsOf: other) == updated)
        }
        #expect(try saver.resolve(.replace, data: updated, asset: asset) == saved)
        #expect(try Data(contentsOf: saved) == updated)
        let clipboard = try ImageLoaderService.clipboard(asset.originalData, date: Date(timeIntervalSince1970: 1_700_000_000))
        #expect(saver.destination(for: clipboard).lastPathComponent.range(
            of: #"^clipboard_\d{8}_\d{6}_compression\.png$"#, options: .regularExpression) != nil)
    }

    @Test func testPNGTransparentPixelDetection() throws {
        let rgb = try nativeAsset(.png, suffix: "PNG")
        #expect(!rgb.normalizedCGImage.hasAlpha)
        #expect(!rgb.hasTransparentPixels)

        // 每种透明度独立导入，确保一个完全透明或半透明像素都足以阻止转换。
        for alpha: UInt8 in [255, 0, 130] {
            let image = fixture(width: 16, height: 12, lastPixelAlpha: alpha)
            let data = try ImageLoaderService.encodeImageIO(image, type: .png)
            let png = try ImageLoaderService.load(data, named: "透明度", extension: "PNG")
            #expect(png.normalizedCGImage.hasAlpha)
            #expect(png.hasTransparentPixels == (alpha < 255))
        }

        // 16 位 Alpha 只差一个单位也属于透明，不能按 8 位舍入后的值判断。
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let bitmapInfo = CGBitmapInfo.byteOrder16Little.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        for alpha: UInt16 in [65535, 65534] {
            let pixels: [UInt16] = [0, 0, 0, 65535, 0, 0, 0, alpha]
            let bytes = pixels.withUnsafeBytes { Data($0) }
            let provider = try #require(CGDataProvider(data: bytes as CFData))
            let image = try #require(CGImage(width: 2, height: 1, bitsPerComponent: 16, bitsPerPixel: 64,
                                            bytesPerRow: 16, space: space, bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
                                            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
            let data = try ImageLoaderService.encodeImageIO(image, type: .png)
            let png = try ImageLoaderService.load(data, named: "高位深", extension: "png")
            #expect(png.normalizedCGImage.bitsPerComponent == 16)
            #expect(png.hasTransparentPixels == (alpha < 65535))
        }
    }

    @Test func testOpaquePNGToJPEGTargetAndFallback() throws {
        let space = try #require(CGColorSpace(name: CGColorSpace.displayP3))
        let image = fixture(space: space, lastPixelAlpha: 255)
        let data = try ImageLoaderService.encodeImageIO(image, type: .png)
        let png = try ImageLoaderService.load(data, named: "多色", extension: "PNG")
        #expect(png.normalizedCGImage.hasAlpha)
        #expect(!png.hasTransparentPixels)

        let jpeg = try CompressionEngine.compress(png, mode: .targetSize(targetKB: 50), outputFormat: .jpeg)
        #expect(jpeg.status == .ready)
        #expect(jpeg.byteCount <= 50 * 1024)
        #expect(jpeg.outputFormat == .jpeg)
        #expect(Array(jpeg.data.prefix(3)) == [0xff, 0xd8, 0xff])
        #expect(!jpeg.previewImage.hasAlpha)
        #expect(jpeg.previewImage.colorSpace?.copyICCData() == png.normalizedCGImage.colorSpace?.copyICCData())
        assertDimensions(jpeg, png)

        // 极小目标比较两种格式在原分辨率下的极限结果。
        let pngLimit = try CompressionEngine.compress(png, mode: .targetSize(targetKB: 1))
        let jpegLimit = try CompressionEngine.compress(png, mode: .targetSize(targetKB: 1), outputFormat: .jpeg)
        #expect(pngLimit.status == .targetUnreachable)
        #expect(pngLimit.outputFormat == .png)
        #expect(jpegLimit.status == .targetUnreachable)
        #expect(jpegLimit.outputFormat == .jpeg)
        #expect(jpegLimit.byteCount < pngLimit.byteCount / 2)
        assertDimensions(jpegLimit, png)

        let reused = try CompressionEngine.compress(png, mode: .targetSize(targetKB: 51200), outputFormat: .jpeg)
        #expect(reused.status == .alreadyUnderTarget)
        #expect(reused.outputFormat == .png)
        #expect(reused.data == data)

        let transparent = try nativeAsset(.png, suffix: "PNG", alpha: true)
        #expect(throws: ImageError.encoding) {
            try CompressionEngine.compress(transparent, mode: .targetSize(targetKB: 50), outputFormat: .jpeg)
        }
        #expect(throws: ImageError.encoding) {
            try CompressionEngine.compress(png, mode: .targetSize(targetKB: 50), outputFormat: .webp)
        }
    }

    @Test func testDownloadsOutputExtensionOverride() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let saver = DownloadSaverService(directory: directory)
        let png = try nativeAsset(.png, suffix: "PnG")
        let jpgData = Data([0xff, 0xd8, 0xff])

        // 默认 PNG 文件和确认转换后的 JPG 各自使用对应的名称处理重名。
        let original = try #require(try saver.saveNew(png.originalData, for: png))
        #expect(original.lastPathComponent == "demo.v2_compression.PnG")
        let jpg = try #require(try saver.saveNew(jpgData, for: png, outputExtension: "jpg"))
        #expect(jpg.lastPathComponent == "demo.v2_compression.jpg")
        #expect(saver.destination(for: png, outputExtension: "jpg") == jpg)
        #expect(try saver.saveNew(jpgData, for: png, outputExtension: "jpg") == nil)
        for index in 1...2 {
            let other = try #require(try saver.resolve(.keepBoth, data: jpgData, asset: png, outputExtension: "jpg"))
            #expect(other.lastPathComponent == "demo.v2_compression_\(index).jpg")
        }
        let replacement = Data([0xff, 0xd8, 0xff, 0xd9])
        #expect(try saver.resolve(.replace, data: replacement, asset: png, outputExtension: "jpg") == jpg)
        #expect(try Data(contentsOf: jpg) == replacement)
        #expect(try Data(contentsOf: original) == png.originalData)
    }
}
