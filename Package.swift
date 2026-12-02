// swift-tools-version: 6.0
import PackageDescription

// 仅使用本地静态归档与 macOS 系统库。
let webp = "/opt/homebrew/opt/webp"
let package = Package(
    name: "LiteCompress",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "LiteCompressApp", targets: ["LiteCompressApp"])],
    targets: [
        .target(name: "CWebPBridge",
                cSettings: [.unsafeFlags(["-isystem", "\(webp)/include", "-O3"])],
                linkerSettings: [.unsafeFlags(["\(webp)/lib/libwebp.a", "\(webp)/lib/libsharpyuv.a"]),
                                 .linkedLibrary("z")]),
        .target(name: "LiteCompressCore", dependencies: ["CWebPBridge"]),
        .executableTarget(name: "LiteCompressApp", dependencies: ["LiteCompressCore"]),
        .testTarget(name: "LiteCompressCoreTests", dependencies: ["LiteCompressCore"])
    ]
)
