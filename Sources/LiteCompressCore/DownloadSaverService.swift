import Darwin
import Foundation

public enum DownloadChoice: Sendable { case keepBoth, replace, cancel }

public struct DownloadSaverService: Sendable {
    public let directory: URL

    public init(directory: URL) { self.directory = directory }

    public static func downloads() throws -> Self {
        let directory = try FileManager.default.url(for: .downloadsDirectory, in: .userDomainMask,
                                                     appropriateFor: nil, create: false)
        return Self(directory: directory)
    }

    /// 统一生成首次保存、冲突提示和编号副本的文件名，默认保留原扩展名大小写。
    public func destination(for asset: ImageAsset, index: Int = 0, outputExtension: String? = nil) -> URL {
        let name = asset.originalFileName.replacingOccurrences(of: "/", with: "_")
        let number = index == 0 ? "" : "_\(index)"
        let suffix = outputExtension ?? asset.originalExtension
        return directory.appendingPathComponent("\(name)_compression\(number).\(suffix)")
    }

    /// 原子创建新文件。若名称在检查与写入之间被占用，则返回 nil 交给调用方处理冲突。
    public func saveNew(_ data: Data, for asset: ImageAsset, outputExtension: String? = nil) throws -> URL? {
        let url = destination(for: asset, outputExtension: outputExtension)
        if FileManager.default.fileExists(atPath: url.path) { return nil }
        return try withTemporaryFile(data) { try install($0, at: url) ? url : nil }
    }

    /// 覆盖和保留两者均沿用首次尝试保存时使用的扩展名。
    public func resolve(_ choice: DownloadChoice, data: Data, asset: ImageAsset,
                        outputExtension: String? = nil) throws -> URL? {
        switch choice {
        case .cancel: return nil
        case .replace:
            let url = destination(for: asset, outputExtension: outputExtension)
            if FileManager.default.fileExists(atPath: url.path) {
                let properties = try url.resourceValues(forKeys: [.isUserImmutableKey, .isWritableKey])
                guard properties.isUserImmutable != true, properties.isWritable != false else {
                    throw CocoaError(.fileWriteNoPermission)
                }
            }
            try data.write(to: url, options: .atomic)
            return url
        case .keepBoth:
            return try withTemporaryFile(data) { temporary in
                for index in 1..<Int.max {
                    let url = destination(for: asset, index: index, outputExtension: outputExtension)
                    if try install(temporary, at: url) { return url }
                }
                throw CocoaError(.fileWriteFileExists)
            }
        }
    }

    private func withTemporaryFile<T>(_ data: Data, use: (URL) throws -> T) throws -> T {
        let temporary = directory.appendingPathComponent(".图片压缩-\(UUID().uuidString).tmp")
        defer { try? FileManager.default.removeItem(at: temporary) }
        try data.write(to: temporary, options: .withoutOverwriting)
        return try use(temporary)
    }

    /// 同目录硬链接一次完成可见性提交和占用检查，避免并发保存时覆盖其他文件。
    private func install(_ temporary: URL, at url: URL) throws -> Bool {
        let value = temporary.withUnsafeFileSystemRepresentation { source in
            url.withUnsafeFileSystemRepresentation { target in Darwin.link(source, target) }
        }
        if value == 0 { return true }
        let code = errno
        if code == EEXIST { return false }
        throw NSError(domain: NSPOSIXErrorDomain, code: Int(code))
    }
}
