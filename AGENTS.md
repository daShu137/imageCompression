# 图片压缩（LiteCompress）项目规范

## 产品硬性红线（修改代码时严禁违背）

1. **应用名称**：中文显示名称固定为「图片压缩」（`Info.plist`、`zh-Hans.lproj/InfoPlist.strings`、窗口标题及主菜单保持一致）。
2. **纯离线零网络**：禁止引入远程 SwiftPM 依赖，禁止使用 `URLSession` / `NWConnection` 等任何网络 API，禁止在 `Resources/LiteCompress.entitlements` 中声明网络权限。
3. **格式与分辨率约束**：支持 JPEG/JPG、PNG、WebP、HEIC/HEIF；默认严格保留原文件格式与原扩展名大小写。仅当不含实际透明像素的 PNG 在按目标大小模式下无法达标且经用户弹窗确认后，允许转为 JPEG。**任何模式下严禁修改原图分辨率**，无法达到目标大小时保留原尺寸最小结果并提示用户。
4. **压缩模式语义**：「按目标大小」（默认 50KB，预设 30/50/100KB + 手输）与「按压缩质量」互斥；质量档位按压缩力度定义为高 (30%)、中 (50%)、低 (70%)。
5. **下载保存规则**：默认保存至 `~/Downloads`，命名 `<原文件名>_compression.<原扩展名>`；经上述弹窗确认并采用 JPEG 结果时，保存为 `<原文件名>_compression.jpg`。重名时必须弹出原生 `NSAlert` 提供「保留两者 / 覆盖 / 取消」。
6. **语言规范**：所有界面文案、错误提示与代码注释使用简体中文。

## 构建与验收命令

- 运行核心测试：`bash scripts/test_core.sh`（若在受限沙盒内遇到 HEIC/VideoToolbox 报错，需在本机真实环境复验）。
- 构建并打包应用：`bash scripts/build_app.sh`（产物为 `dist/图片压缩.app`，脚本内置 `codesign --verify` 与 `otool -L` 零 Homebrew 动态库检查）。
