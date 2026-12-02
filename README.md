# 图片压缩（v2.0）

一款面向 macOS 的**轻量级、原生、100% 纯离线**图片压缩桌面小工具。基于 Swift + SwiftUI 构建，当前版本 `2.0 (2)`，打包体积约 2.0 MB，专注单张图片的极速压缩、无视差切换对比与一键保存。

---

## 核心特性

- **100% 纯离线运行**：所有编解码均在本地 CPU 完成，不调用任何云端 API、无遥测上报，沙盒配置显式不申请任何网络权限，断网环境全功能可用。
- **支持主流静态图片格式并默认保留原格式**：支持 `JPEG / JPG`、`PNG`、`WebP`、`HEIC / HEIF`，默认保持原文件格式与扩展名（含原扩展名大小写）。
- **双模式灵活压缩（互斥切换）**：
  - **按目标大小（默认）**：内置 `30 KB`、`50 KB`（默认）、`100 KB` 快捷预设，支持手动输入 `1 ~ 51200 KB` 目标体积，采用二分搜索在原尺寸下精准逼近目标大小。
  - **不透明 PNG 未达目标时弹窗转为 JPG（v2.0 新增）**：无需额外设置开关；当不含实际透明像素（含 32 位全不透明截图与 16 位高精度像素检测）的 PNG 在目标大小模式下无法达标时，先预览原分辨率下的最小 PNG 结果，再通过 macOS 原生 Sheet 弹窗询问「转为 JPG」或「保留 PNG」。用户确认后仅在 JPG 体积更小时采用，面板格式显示 `PNG → JPEG`；含实际透明像素的 PNG 不会弹窗；每次修改目标大小都会重新从 PNG 开始压缩。
  - **按压缩质量（压缩力度）**：提供三档预设——**高 (30%)**（强压缩·体积最小）、**中 (50%)**（均衡·推荐）、**低 (70%)**（轻压缩·画质优先）。
- **严格保留原图分辨率与色彩**：绝不缩放像素尺寸；自动纠正 EXIF 方向、剥离 EXIF/GPS 隐私信息，同时保留 ICC 色彩配置与 PNG/WebP 透明通道（PNG 采用本地 RGBA Median-Cut 调色板量化 + Floyd–Steinberg 抖动编码）。
- **单图切换对比预览**：支持「压缩前 / 压缩后」切换，以及按住「按住看原图」按钮或按住 `Space` 空格键瞬时对比原图；透明图片自动显示棋盘格底纹，支持「适应窗口 / 100% 原始尺寸」与触控板双指缩放、拖拽平移且前后视口完全同步。
- **一键下载至默认下载目录**：保存到 `~/Downloads`，默认命名为 `<原文件名>_compression.<原扩展名>`；经弹窗确认由 PNG 转为 JPG 时保存为 `<原文件名>_compression.jpg`。若存在同名文件，弹出 macOS 原生确认框选择「保留两者（自动递增编号）」「覆盖」或「取消」，保存后支持一键「在 Finder 中显示」。

---

## 版本更新

### v2.0
- 新增**不透明 PNG 目标大小未达标时弹窗转为 JPG** 功能：不增加界面选项，先展示 PNG 最小结果，经原生弹窗确认后以原分辨率按 JPEG 压缩；仅当 JPG 体积更小时采用，并在右侧信息栏标示 `PNG → JPEG`、下载保存为 `<原文件名>_compression.jpg`。
- 新增 **PNG 实际透明像素精准检测**（兼容 8 位与 16 位 Alpha 通道），避免把全不透明 32 位截图误判为透明图，同时严格保护含透明/半透明像素的 PNG 不误转 JPG。
- 新增 3 项核心单元测试，覆盖透明像素检测、不透明 PNG 转 JPG 达标与极限兜底，以及 `.jpg` 扩展名保存与重名冲突逻辑。

### v1.0
- 首个纯离线 macOS 原生版本：支持 JPEG/PNG/WebP/HEIC 单张压缩、按目标大小/按压缩质量双模式、前后对比预览、EXIF 方向纠正与隐私剥离，以及下载目录重名处理。

---

## 快速使用

### 直接运行已打包应用

如果你已经构建出应用包，可直接在访达中双击打开 `dist/图片压缩.app`（也可将其拖入 `/Applications` 应用程序文件夹），或在终端执行：

```bash
open dist/图片压缩.app
```

### 快捷键一览

| 快捷键 | 功能 |
| --- | --- |
| `⌘O` | 打开或更换本地图片 |
| `⌘V` | 粘贴剪贴板中的图片（无名位图默认以 `clipboard_YYYYMMDD_HHMMSS.png` 导入） |
| 按住 `Space` | 瞬时切换查看「压缩前」原图，松手恢复「压缩后」 |
| `⌘S` | 下载压缩后的图片到 `~/Downloads` |
| `⌘W` / `⌘Q` | 关闭窗口 / 退出应用 |

---

## 从源码构建与测试

### 环境要求

- **系统**：macOS 14.0 (Sonoma) 及以上
- **工具链**：Apple Swift 6.0+（Xcode 或 Xcode Command Line Tools 均可）
- **本地构建依赖**：Homebrew `webp`（仅编译期用于静态链接 `libwebp.a` 与 `libsharpyuv.a`，打包后的 `.app` 运行时不依赖 Homebrew）

```bash
# 若本机尚未安装 webp 静态库，可通过 Homebrew 安装
brew install webp
```

### 运行核心单元测试

```bash
bash scripts/test_core.sh
```

测试套件覆盖 JPEG / PNG / WebP / HEIC 编解码与文件头校验、PNG 实际透明像素检测及原尺寸转 JPG、Alpha 透明与 Display P3 ICC 色彩保留、目标大小二分收敛、三档压缩质量体积递增、EXIF 方向纠正与 GPS 剥离，以及 `~/Downloads` 命名和重名冲突处理。

### 构建并打包独立 `.app`

```bash
bash scripts/build_app.sh
```

脚本会自动完成以下流程：
1. 以 Release 模式编译 `LiteCompressApp`；
2. 程序化生成 10 种分辨率的原生 `AppIcon.icns`；
3. 组装 `dist/图片压缩.app`（写入中文名称 `Info.plist` 与简体中文本地化 `zh-Hans.lproj/InfoPlist.strings`）；
4. 使用 `Resources/LiteCompress.entitlements` 进行 ad-hoc 签名与严格校验；
5. 通过 `otool -L` 校验最终二进制不包含任何 `/opt/homebrew` 动态库依赖。

---

## 项目结构

```text
imageCompression/
├── AGENTS.md                                  # 项目产品规范与构建验收红线
├── DESIGN.md                                  # 完整产品与技术设计文档
├── Package.swift                              # SwiftPM 工程定义（纯本地零远程依赖）
├── Resources/
│   ├── Info.plist                             # 应用元数据（CFBundleDisplayName = 图片压缩）
│   ├── LiteCompress.entitlements              # macOS 沙盒权限声明（零网络权限）
│   └── zh-Hans.lproj/InfoPlist.strings        # 简体中文本地化名称配置
├── Sources/
│   ├── CWebPBridge/                           # 静态 libwebp 封装 & 本地 PNG 量化编码器（C）
│   ├── LiteCompressCore/                      # 领域模型、图片加载、压缩引擎与下载保存服务
│   └── LiteCompressApp/                       # SwiftUI 界面、状态管理、AppKit 弹窗与拖放桥接
├── Tests/
│   └── LiteCompressCoreTests/                 # 核心编解码、算法与文件保存单元测试
├── scripts/
│   ├── build_app.sh                           # Release 构建与 dist/图片压缩.app 打包脚本
│   ├── test_core.sh                           # 核心测试运行脚本（兼容纯 CommandLineTools）
│   └── GenerateIcon.swift                     # 多分辨率应用图标生成工具
└── dist/
    └── 图片压缩.app                            # 打包产出的独立 macOS 桌面应用
```

---

## 隐私与沙盒权限说明

应用在 `Resources/LiteCompress.entitlements` 中仅申请最小必要权限：

- `com.apple.security.app-sandbox = true`（开启系统沙盒）
- `com.apple.security.files.user-selected.read-only = true`（读取用户主动拖入或选择的图片）
- `com.apple.security.files.downloads.read-write = true`（向 `~/Downloads` 保存压缩结果）

**显式未声明** `com.apple.security.network.client` 与 `com.apple.security.network.server`，从系统沙盒层面杜绝任何网络访问。

---

## 参考文档

更多产品规格、界面线框图、算法细节与状态机设计，请参阅 [DESIGN.md](./DESIGN.md)。
