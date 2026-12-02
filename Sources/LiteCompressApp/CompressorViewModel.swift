import AppKit
import LiteCompressCore
import Observation
import UniformTypeIdentifiers

enum Mode: String, CaseIterable { case target = "目标大小", quality = "压缩质量" }
enum PreviewMode: String, CaseIterable { case original = "压缩前", compressed = "压缩后" }
enum Phase { case empty, loading, compressing, ready, saving, conflictPrompt, writing }

/// 在主线程更新界面，并通过可取消的后台工作完成文件读写和编解码。
@MainActor @Observable
final class CompressorViewModel {
    var mode = Mode.target
    var targetText = "50"
    var quality = QualityPreset.medium
    var preview = PreviewMode.original
    var keyboardPeek = false
    var mousePeek = false
    var dropTarget = false
    var savedURL: URL?
    private(set) var asset: ImageAsset?
    private(set) var result: CompressionResult?
    private var originalOverview: CGImage?
    private var compressedOverview: CGImage?
    private(set) var phase = Phase.empty
    private(set) var importError: String?
    private(set) var notice: String?
    @ObservationIgnored private var compressionTask: Task<Void, Never>?
    @ObservationIgnored private var importTask: Task<Void, Never>?
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored weak var window: NSWindow?

    var target: Int? { Int(targetText).flatMap { (1...51200).contains($0) ? $0 : nil } }
    var validParameters: Bool { mode == .quality || target != nil }
    var canSave: Bool { phase == .ready && result != nil && validParameters }
    var saving: Bool { phase == .saving || phase == .conflictPrompt || phase == .writing }
    private var displayingOriginal: Bool { keyboardPeek || mousePeek || preview == .original }

    func imageForDisplay(useOverview: Bool) -> CGImage? {
        if displayingOriginal || result == nil {
            return (useOverview ? originalOverview : nil) ?? asset?.normalizedCGImage
        }
        return (useOverview ? compressedOverview : nil) ?? result?.previewImage
    }

    /// 大图的适屏概览独立于原像素。仅显示时使用缩小图，压缩和 100% 预览仍读取完整图。
    private nonisolated static func overview(_ image: CGImage) -> CGImage? {
        let limit = 2560
        let longSide = max(image.width, image.height)
        guard longSide > limit, !Task.isCancelled else { return nil }
        let scale = Double(limit) / Double(longSide)
        let width = max(1, Int((Double(image.width) * scale).rounded()))
        let height = max(1, Int((Double(image.height) * scale).rounded()))
        guard let colorSpace = (image.colorSpace?.model == .rgb ? image.colorSpace : nil)
                ?? CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: colorSpace,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    func open() {
        guard !saving, let window, window.attachedSheet == nil else { return }
        let panel = NSOpenPanel()
        panel.title = "选择本地图片"
        panel.allowedContentTypes = ImageFormat.allCases.map(\.type) + [.heif]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.beginSheetModal(for: window) { [weak self] response in
            if response == .OK, let url = panel.url { self?.loadFile(url) }
        }
    }

    func paste() {
        let board = NSPasteboard.general
        if let url = (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])?.first as? URL) {
            loadFile(url)
            return
        }
        let bitmapTypes = [NSPasteboard.PasteboardType.png, .tiff]
            + [UTType.jpeg, .webP, .heic, .heif].map { NSPasteboard.PasteboardType($0.identifier) }
        guard let data = bitmapTypes.lazy.compactMap({ board.data(forType: $0) }).first else {
            importError = "剪贴板中没有可导入的图片"
            return
        }
        beginImport { try await Self.background { try ImageLoaderService.clipboard(data) } }
    }

    func drop(_ urls: [URL]) -> Bool {
        guard !urls.isEmpty, !saving else { return false }
        beginImport(multiple: urls.count > 1) {
            guard let url = urls.first(where: { ImageFormat(fileExtension: $0.pathExtension) != nil }) else {
                throw ImageError.unsupported
            }
            return try await Self.background { try ImageLoaderService.load(url) }
        }
        return true
    }

    private func loadFile(_ url: URL) {
        beginImport { try await Self.background { try ImageLoaderService.load(url) } }
    }

    private func beginImport(multiple: Bool = false, operation: @escaping @MainActor () async throws -> ImageAsset) {
        guard !saving else { return }
        importTask?.cancel()
        compressionTask?.cancel()
        importError = nil
        notice = nil
        keyboardPeek = false
        mousePeek = false
        phase = .loading
        importTask = Task { [weak self] in
            do {
                let loaded = try await operation()
                let overview = try await Self.background { Self.overview(loaded.normalizedCGImage) }
                try Task.checkCancellation()
                guard let self else { return }
                asset = loaded
                originalOverview = overview
                compressedOverview = nil
                result = nil
                preview = .original
                if multiple { notice = "当前为单张模式，已加载第一张支持的图片" }
                phase = .ready
                recompress()
            } catch {
                guard !Task.isCancelled, let self else { return }
                importError = (error as? ImageError)?.errorDescription ?? "无法读取图片，请检查文件权限后重试"
                phase = asset == nil ? .empty : .ready
                if result == nil, asset != nil { recompress() }
            }
        }
    }

    func editTarget(_ text: String) {
        targetText = String(text.utf8.filter { (48...57).contains($0) }.map { Character(UnicodeScalar($0)) })
        recompress(debounce: true)
    }

    func chooseTarget(_ kb: Int) {
        targetText = String(kb)
        recompress()
    }

    /// 参数一变即取消旧任务。只有当前任务完成后才发布结果，防止旧结果覆盖。
    func recompress(debounce: Bool = false) {
        compressionTask?.cancel()
        guard phase != .loading, !saving, let asset else { return }
        result = nil
        compressedOverview = nil
        preview = .original
        guard validParameters else { phase = .ready; return }
        let config = mode == .quality ? CompressionMode.quality(quality) : .targetSize(targetKB: target ?? 50)
        phase = .compressing
        compressionTask = Task { [weak self] in
            do {
                if debounce { try await Task.sleep(for: .milliseconds(300)) }
                let (output, overview) = try await Self.background {
                    let output = try CompressionEngine.compress(asset, mode: config)
                    let overview = output.status == .alreadyUnderTarget || output.status == .noFurtherReduction
                        ? nil : Self.overview(output.previewImage)
                    return (output, overview)
                }
                try Task.checkCancellation()
                guard let self else { return }
                result = output
                compressedOverview = output.status == .alreadyUnderTarget || output.status == .noFurtherReduction
                    ? originalOverview : overview
                preview = .compressed
                phase = .ready
            } catch {
                guard !Task.isCancelled, let self else { return }
                importError = error.localizedDescription
                phase = .ready
            }
        }
    }

    func save() {
        guard canSave, let asset, let result else { return }
        phase = .saving
        Task {
            defer { phase = .ready }
            var replacing = false
            do {
                let saver = try DownloadSaverService.downloads()
                let url: URL?
                phase = .writing
                if let fresh = try await Self.background({ try saver.saveNew(result.data, for: asset) }) {
                    url = fresh
                } else {
                    phase = .conflictPrompt
                    let choice = await conflict(for: saver.destination(for: asset))
                    replacing = choice == .replace
                    phase = .writing
                    url = try await Self.background { try saver.resolve(choice, data: result.data, asset: asset) }
                }
                if let url { showToast(url) }
            } catch {
                let alert = NSAlert()
                alert.alertStyle = .warning
                alert.messageText = replacing ? "无法覆盖已有文件" : "无法保存到下载文件夹"
                alert.informativeText = replacing
                    ? "请检查文件是否被锁定或没有写入权限，也可以选择“保留两者”。"
                    : "请在系统设置中检查下载文件夹访问权限，并确认磁盘有足够空间。"
                alert.addButton(withTitle: "好")
                if let window {
                    _ = await alert.beginSheetModal(for: window)
                }
            }
        }
    }

    private func conflict(for url: URL) async -> DownloadChoice {
        guard let window else { return .cancel }
        let alert = NSAlert()
        alert.messageText = "文件“\(url.lastPathComponent)”已存在"
        alert.informativeText = "“下载”文件夹中已包含同名文件。请选择处理方式。"
        alert.addButton(withTitle: "保留两者")
        alert.addButton(withTitle: "覆盖")
        alert.addButton(withTitle: "取消").keyEquivalent = "\u{1B}"
        switch await alert.beginSheetModal(for: window) {
        case .alertFirstButtonReturn: return .keepBoth
        case .alertSecondButtonReturn: return .replace
        default: return .cancel
        }
    }

    private func showToast(_ url: URL) {
        toastTask?.cancel()
        savedURL = url
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { self?.savedURL = nil }
        }
    }

    /// 把取消传递给分离任务，让搜索与本地 C 编码器读到同一取消状态。
    private nonisolated static func background<T: Sendable>(
        _ operation: @escaping @Sendable () throws -> T
    ) async throws -> T {
        let worker = Task.detached(priority: .userInitiated, operation: operation)
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }
}
