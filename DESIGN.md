# macOS 轻量级图片压缩应用设计文档

> **文档状态**：草案完成（已对齐全部需求与架构决策）  
> **文档范围**：产品规格、交互设计、系统架构、压缩算法、数据模型、离线安全与测试验收标准（本文档不包含具体实现代码）

---

## 1. 项目概述与设计原则

### 1.1 产品定位

打造一款**极简、原生、100% 纯离线**的 macOS 桌面端图片压缩小工具，应用中文名称定义为 **「图片压缩」**（macOS 应用程序目录、Dock、菜单栏与窗口标题栏统一显示为 `图片压缩`；工程代码与模块内部标识符可使用英文 `LiteCompress`）。面向日常办公、内容发布、前端研发与设计自查等高频场景，解决「快速把一张图片压到指定 KB（如 50KB）或按指定力度压缩、对比确认画质后一键保存到下载目录」的痛点。

### 1.2 核心设计原则

1. **极致轻量**：基于 Swift + SwiftUI 构建原生 macOS 应用，安装包体积控制在数 MB 级，冷启动耗时 < 300ms，空闲内存占用极低。
2. **纯离线与隐私优先**：所有图片解码、量化、编码计算均在本地 CPU 完成；零网络请求、零云端上传、零遥测埋点，断网环境下全功能 100% 可用。
3. **专注单张体验**：一次仅处理一张图片，省去复杂的批处理队列与表单配置，拖入即压、切换即看、点击即存。
4. **保格式、保尺寸**：严格保留原文件图片格式与像素分辨率，不做静默格式转换或分辨率缩水，给用户可预期的压缩结果。
5. **macOS 原生质感**：遵循 Apple Human Interface Guidelines（HIG），原生支持浅色/暗黑模式、系统级拖拽反馈、原生 Alert 确认框与 Finder 联动。

### 1.3 明确的边界与非目标（Non-Goals）

为保持工具轻巧克制，以下能力明确**不纳入**首期版本：

- ❌ 不支持多图批量队列压缩与文件夹递归导入。
- ❌ 不支持图片格式互转（例如 PNG 转 JPG、HEIC 转 WebP）。
- ❌ 不支持自动或手动修改图片像素尺寸（裁剪、等比缩放）。
- ❌ 不支持动图（GIF / APNG / 动画 WebP）逐帧压缩。
- ❌ 不支持任何在线更新检查、账号登录、云存储同步或第三方统计 SDK。

---

## 2. 功能需求与交互规格

### 2.1 支持格式清单

应用支持以下 4 类主流静态图片格式，并**严格保留原文件格式及扩展名**输出：

| 图片格式 | 支持输入后缀（不区分大小写） | 输出格式与后缀规则 | 色彩与透明通道 |
| --- | --- | --- | --- |
| **JPEG** | `.jpg`, `.jpeg` | 保留原后缀（如 `.jpg` 仍输出 `.jpg`，`.JPG` 仍输出 `.JPG`） | 不透明（sRGB / Display P3，保留 ICC 配置） |
| **PNG** | `.png` | 保留原后缀 `.png` | 支持 Alpha 透明通道（8-bit 索引色 + 透明表） |
| **WebP** | `.webp` | 保留原后缀 `.webp` | 支持有损编码及 Alpha 透明通道 |
| **HEIC / HEIF** | `.heic`, `.heif` | 保留原后缀 `.heic` / `.heif` | 支持透明通道与广色域（Display P3） |

### 2.2 图片导入与替换交互

- **导入方式**：
  1. **拖拽导入**：将任意支持格式的图片直接拖入主窗口任意区域（空状态与已有图片状态均支持）。拖入时窗口展示 macOS 原生高亮边框与松手提示文案。
  2. **文件选择**：点击空状态引导按钮、顶部工具栏「打开」按钮，或按下快捷键 `⌘O` 调起原生 `NSOpenPanel`（仅允许单选且自动过滤支持的文件类型）。
  3. **剪贴板粘贴（可选便捷能力）**：支持 `⌘V` 粘贴剪贴板中的图片数据；若剪贴板为无名位图，默认按 `.png` 格式加载并以 `clipboard_YYYYMMDD_HHMMSS` 作为基础文件名。
- **换图规则**：当工作区已有图片时，再次拖入或选择新图片会**直接替换**当前图片，取消正在进行中的旧压缩任务，并以当前参数立即触发新图片的压缩计算。
- **非法文件拦截**：拖入多张图片时，提示“单张模式仅支持处理一张图片”或自动取首张并给出轻量提示（设计推荐：**仅接受首张并弹出轻提示**，降低操作挫败感）；拖入不支持格式（如 `.svg`、`.gif`、`.pdf`）时，顶部弹出非阻塞错误提示条并保留当前画布状态。

### 2.3 压缩参数配置规格

参数区提供**互斥的两种压缩模式**，通过 macOS 原生分段选择器（Segmented Picker）切换：

#### 模式 A：按目标大小（默认模式）

- **预设选项**：`30 KB`、`50 KB`（默认选中）、`100 KB` 三个快捷胶囊/分段按钮。
- **自定义手动输入**：
  - 提供数值输入框（单位固定标注 `KB`），支持直接键入目标大小。
  - 点击预设按钮时同步回填输入框数值；用户在输入框手动输入非预设值时，取消预设按钮高亮态。
  - **输入校验规则**：
    - 仅允许输入正整数，有效范围：`1` ~ `51200`（即 1KB ~ 50MB）。
    - 非法字符自动过滤；清空输入框或输入 `0` 时，不触发压缩并在输入框下方展示轻量校验提示“请输入 1 ~ 51200 之间的整数”。
    - 输入后采用 **300ms 防抖（Debounce）** 自动触发重新压缩，同时支持按回车键 `Return` 立即触发。
- **核心约束**：严格保留原图分辨率；若原尺寸下已达最低压缩极限仍大于目标值，保留最小压缩结果并展示未达标提示（详见第 5.3 节）。

#### 模式 B：按压缩质量（按压缩力度语义）

- **预设三档**（三选一，默认选中「中 (50%)」）：

| 档位标签 | 副标题说明 | 内部编码质量目标 | 预期效果 |
| --- | --- | --- | --- |
| **高 (30%)** | 强压缩 · 体积最小 | 约 `30%` 编码质量 | 压缩力度最大，文件体积极小，适合对画质要求不高的缩略图/证件上传 |
| **中 (50%)** | 均衡 · 推荐 | 约 `50%` 编码质量 | 体积与清晰度兼顾，适合日常网页配图与文档插图 |
| **低 (70%)** | 轻压缩 · 画质优先 | 约 `70%` 编码质量 | 压缩力度轻，细节保留度高，肉眼几乎无损 |

> **文案设计说明**：界面上保留需求指定的「高 (30%)」「中 (50%)」「低 (70%)」主标签，并在下方辅以极简副标题（如“体积最小 / 均衡 / 画质优先”），消除「高压缩力度」与「高画质」的语义歧义。

### 2.4 压缩前/后预览规格（单图切换对比）

- **主画布展示**：
  - 同一时刻画布仅显示一张图片；压缩完成后默认显示**「压缩后」**视图。
  - 透明背景图片（含 Alpha 通道的 PNG / WebP / HEIC）在画布后方渲染标准灰白棋盘格底纹，便于识别透明边缘与抠图质量。
- **切换对比交互**：
  - 画布顶部或底部居中提供分段切换控件：**`压缩前` / `压缩后`**。
  - 提供**长按对比按钮**（按住「按住看原图」按钮或按住键盘 `Space` 空格键时瞬时切换显示「压缩前」原图，松手恢复「压缩后」），实现零视差原地对比像素差异。
- **细节缩放查看**：
  - 默认以「适应窗口（Fit）」完整显示图片；支持通过缩放按钮（`适应窗口` / `100% 原始尺寸`）或触控板双指捏合缩放与拖拽平移，且在切换「压缩前 / 压缩后」时**保持当前缩放倍率与视口位置完全一致**，方便精准对比细节噪点。
- **状态与体积对比信息栏**：
  - 始终清晰展示：原文件格式、原始像素分辨率（如 `1920 × 1080`）、原始大小（如 `1.42 MB`） → 压缩后大小（如 `48.6 KB`）、体积变化率（如 `-96.6%`）。
  - 特殊状态标识：
    - 🟢 **已达标**（按目标大小模式且 `compressedBytes <= targetBytes`）。
    - 🟡 **未达目标大小**（原尺寸极限压缩仍超标，明确提示：“原分辨率下已压缩至极限 84.2 KB，无法进一步压缩至 50 KB”）。
    - 🔵 **原图已满足目标**（原图体积本身已 ≤ 目标 KB，提示：“原图（36.4 KB）已小于目标大小 50 KB，无需二次压缩”）。

### 2.5 下载保存与重名冲突处理

- **保存位置**：固定为当前登录用户的 macOS 默认下载文件夹（`~/Downloads`）。
- **文件命名规则**：
  - 规则：`<原文件名不含扩展名>_compression.<原扩展名>`。
  - 示例：`banner.png` → `banner_compression.png`；`my.photo.v2.JPG` → `my.photo.v2_compression.JPG`。
  - 特殊说明：若为「原图已满足目标大小」状态，点击下载仍允许将原图数据按上述命名规则保存至 `~/Downloads`，保证用户操作闭环一致。
- **重名冲突弹窗**：
  - 执行写入前检测目标路径是否已存在同名文件。
  - 若存在，弹出 macOS 原生确认框（`NSAlert`）：
    - 标题：`文件“xxx_compression.png”已存在`
    - 正文：`“下载”文件夹中已包含同名文件。请选择处理方式：`
    - 按钮（从主操作到次操作）：
      1. **保留两者**（自动按序号递增命名，如 `xxx_compression_1.png`、`xxx_compression_2.png`，直至找到未占用的文件名）
      2. **覆盖**（以原子替换方式覆盖已有文件）
      3. **取消**（中止本次下载，不做文件写入）
- **下载完成反馈**：
  - 窗口底部浮现轻量 Toast 提示（3 秒后自动消失）：“已保存至下载文件夹：`xxx_compression.png`”，并附带快捷按钮 **「在 Finder 中显示」**（点击后调用系统 Finder 定位并高亮该文件）。
  - 支持快捷键 `⌘S` 直接触发下载。

---

## 3. UI 布局与界面线框图

### 3.1 窗口规格

- **应用名称与窗口标题**：中文显示名称固定为 **图片压缩**（通过 `CFBundleDisplayName` 及简体中文本地化 `zh-Hans.lproj/InfoPlist.strings` 配置，确保窗口标题栏、菜单栏、Dock 与应用程序目录均显示「图片压缩」）。
- **窗口形态**：标准 macOS 独立桌面窗口（带原生标题栏、红绿灯控制按钮与工具栏），支持单窗口运行。
- **尺寸规范**：
  - 默认启动尺寸：`860 × 580 pt`
  - 最小窗口尺寸：`720 × 480 pt`（支持用户自由拉伸放大以查看高清大图）
- **视觉风格**：遵循 macOS 原生材质（侧栏采用系统浅灰/毛玻璃材质，画布采用柔和中性底色，完整适配系统 Light / Dark Mode）。

### 3.2 空状态（导入引导）线框图

```text
+-----------------------------------------------------------------------------+
| ● ● ●                         图片压缩                                      |
+-----------------------------------------------------------------------------+
|                                                                             |
|           + - - - - - - - - - - - - - - - - - - - - - - - - - - +           |
|           |                                                     |           |
|           |                     [ 图片图标 ]                     |           |
|           |                                                     |           |
|           |              将图片拖拽到此处开始压缩                  |           |
|           |         支持 JPEG / PNG / WebP / HEIC 格式           |           |
|           |                                                     |           |
|           |                  [ 选择本地图片 ]                    |           |
|           |                 或按 ⌘O 打开 / ⌘V 粘贴               |           |
|           |                                                     |           |
|           + - - - - - - - - - - - - - - - - - - - - - - - - - - +           |
|                                                                             |
|                        纯离线本地处理 · 图片绝不上传网络                       |
+-----------------------------------------------------------------------------+
```

### 3.3 工作状态（预览 + 控制侧栏）线框图

采用经典左画布（自适应伸展）+ 右控制面板（固定宽度 `260 pt`）布局，确保单图预览区面积最大化：

```text
+-----------------------------------------------------------------------------+
| ● ● ●     图片压缩           [ 换图 (⌘O) ]          [ 压缩前 | *压缩后* ]    |
+-----------------------------------------------------+-----------------------+
|                                                     |  压缩模式              |
|  [ 🟡 提示条（仅在未达标/原图已达标/报错时出现） ]      |  [*目标大小* | 压缩质量]|
|                                                     |                       |
|                                                     |  目标大小预设          |
|                 +-------------------+               |  [30KB] [*50KB*] [100]|
|                 |                   |               |                       |
|                 |    主画布预览区     |               |  自定义大小            |
|                 |  （透明图配棋盘格） |               |  [ 50           KB ]  |
|                 |                   |               |                       |
|                 +-------------------+               |  -------------------  |
|                                                     |  (切换至压缩质量时显示) |
|                                                     |  ● 高 (30%) 体积最小   |
|                                                     |  ○ 中 (50%) 均衡      |
|                                                     |  ○ 低 (70%) 画质优先   |
|                                                     |                       |
|                                                     |  -------------------  |
|                                                     |  图片信息              |
|                                                     |  格式: PNG (保持原格式)|
|                                                     |  尺寸: 1920 × 1080    |
|                                                     |  原大小: 1.42 MB      |
|                                                     |  压缩后: 48.6 KB      |
|                                                     |  已节省: -96.6%       |
|                                                     |                       |
|  [ 适应窗口 ] [ 100% ]        [ 👁 按住看原图 (Space) ]|  [  下载图片 (⌘S)  ]  |
+-----------------------------------------------------+-----------------------+
```

---

## 4. 系统架构与技术栈选型

### 4.1 技术栈选型

| 层级 | 选型方案 | 选型理由 |
| --- | --- | --- |
| **开发语言与 UI** | **Swift 5.9+ / SwiftUI**（辅以少量 AppKit 桥接） | 原生体验最佳，内存占用极低，编译后产物轻量，无浏览器内核开销 |
| **最低系统版本** | **macOS 14.0 (Sonoma)** 及以上 | 原生支持 `@Observable`、现代化 SwiftUI 拖拽与并发特性，覆盖主流 macOS 用户 |
| **系统图像框架** | **ImageIO (`CGImageSource` / `CGImageDestination`) + CoreGraphics** | 系统内置硬件加速，原生高质量支持 JPEG、HEIC/HEIF 解码与编码，以及 PNG/WebP 解码 |
| **WebP 编码库** | **libwebp**（通过 SwiftPM 静态编译集成） | macOS `ImageIO` 原生支持 WebP 解码，但编码支持在旧版/参数控制上有限；引入静态 `libwebp` 可实现精确 `0~100` 质量调节与 Alpha 透明通道编码 |
| **PNG 量化与编码** | **libimagequant + libpng**（或基于 `CGImage` 的索引色 PNG 写入封装，静态编译集成） | PNG 为无损格式，纯无损压缩难以达到 30~100KB 目标；`libimagequant`（TinyPNG 同款核心算法）可在保留 `.png` 格式与 Alpha 透明通道前提下实现 60%~85% 的体积缩减 |
| **并发模型** | **Swift Concurrency (`async/await`, `Task`, `actor`)** | 轻松实现后台线程高耗时编解码、300ms 防抖与旧任务协作式取消，主线程零卡顿 |

### 4.2 系统分层架构图

```mermaid
flowchart TD
    subgraph UILayer["表现层 (SwiftUI + AppKit Bridge)"]
        MainWindow["MainWindowView (主窗口与拖拽容器)"]
        PreviewCanvas["PreviewCanvasView (单图切换 / 缩放 / 棋盘格)"]
        ControlPanel["ControlPanelView (模式切换 / 参数配置 / 下载触发)"]
        SystemDialogs["AppKitDialogs (NSOpenPanel / NSAlert / Finder 定位)"]
    end

    subgraph StateLayer["状态与编排层 (@Observable ViewModel)"]
        WorkspaceVM["CompressorViewModel (单向状态流 / 防抖 / Task 取消)"]
    end

    subgraph DomainLayer["领域服务层 (纯本地离线)"]
        ImageLoader["ImageLoaderService (格式校验 / 元数据读取 / 方向纠正)"]
        Engine["CompressionEngine (策略路由 / 二分搜索控制器)"]
        FileSaver["DownloadSaverService (命名生成 / 重名检测 / 原子写入)"]
    end

    subgraph CodecLayer["编解码适配层 (Static Native Codecs)"]
        ImageIOCodec["ImageIOCodec (JPEG / HEIC 硬件编解码)"]
        WebPCodec["WebPCodec (libwebp 静态编码器)"]
        PNGQuantCodec["PNGQuantCodec (libimagequant 调色板量化 + PNG 编码)"]
    end

    MainWindow --> WorkspaceVM
    PreviewCanvas --> WorkspaceVM
    ControlPanel --> WorkspaceVM
    WorkspaceVM --> SystemDialogs

    WorkspaceVM --> ImageLoader
    WorkspaceVM --> Engine
    WorkspaceVM --> FileSaver

    Engine --> ImageIOCodec
    Engine --> WebPCodec
    Engine --> PNGQuantCodec
```

### 4.3 建议工程目录规划（仅供后续编码参考）

```text
LiteCompress/
├── Package.swift / LiteCompress.xcodeproj
├── LiteCompress/
│   ├── App/
│   │   ├── LiteCompressApp.swift          # 应用入口、窗口尺寸与快捷键命令菜单
│   │   ├── Info.plist                     # CFBundleDisplayName 配置为「图片压缩」
│   │   └── LiteCompress.entitlements      # 沙盒权限声明（显式零网络权限）
│   ├── Resources/
│   │   └── zh-Hans.lproj/
│   │       └── InfoPlist.strings          # 简体中文本地化应用名称（图片压缩）
│   ├── Models/
│   │   ├── ImageFormat.swift              # 支持格式枚举与 UTType/后缀映射
│   │   ├── CompressionConfig.swift        # 压缩模式、目标大小与质量预设模型
│   │   ├── ImageAsset.swift               # 原图资产模型（原始字节、像素、ICC、扩展名）
│   │   └── CompressionResult.swift        # 压缩产物、达标状态与统计信息
│   ├── ViewModels/
│   │   └── CompressorViewModel.swift      # 主状态机、参数防抖、任务调度与取消
│   ├── Services/
│   │   ├── ImageLoaderService.swift       # 本地文件读取、格式嗅探与方向标准化
│   │   ├── DownloadSaverService.swift     # ~/Downloads 命名、重名检测与原子写盘
│   │   └── Compression/
│   │       ├── CompressionEngine.swift    # 压缩引擎入口与二分搜索算法
│   │       ├── ImageCodecProtocol.swift   # 编解码器统一协议
│   │       ├── ImageIOCodec.swift         # JPEG & HEIC 编解码实现
│   │       ├── WebPCodec.swift            # libwebp 桥接封装
│   │       └── PNGQuantCodec.swift        # libimagequant 调色板量化与 PNG 编码封装
│   └── Views/
│       ├── MainContentView.swift          # 主窗口容器与拖拽区域
│       ├── EmptyDropZoneView.swift        # 空态引导视图
│       ├── PreviewCanvasView.swift        # 单图预览、缩放平移与长按对比
│       ├── ControlPanelView.swift         # 右侧参数配置与信息统计区
│       └── ToastOverlayView.swift         # 底部轻提示与「在 Finder 中显示」
└── LiteCompressTests/                     # 单元测试（编解码、二分收敛、命名冲突）
```

---

## 5. 核心压缩引擎设计

### 5.1 压缩执行流程

```mermaid
flowchart TD
    Start["触发压缩 (原图 + 配置参数)"] --> CheckMode{"当前压缩模式?"}

    CheckMode -- "按压缩质量" --> MapPreset["映射质量档位: 高=0.30 / 中=0.50 / 低=0.70"]
    MapPreset --> SingleEncode["按原格式执行单次编码 (不改分辨率)"]
    SingleEncode --> CompareSize{"压缩后体积 >= 原图体积?"}
    CompareSize -- "是" --> FallbackOrig["保留原图数据并标注已是最佳体积"]
    CompareSize -- "否" --> DoneReady["返回 CompressionResult (status = .ready)"]

    CheckMode -- "按目标大小" --> PreCheck{"原图体积 <= 目标字节数?"}
    PreCheck -- "是" --> AlreadyMet["跳过有损重编码, 复用原图数据 (status = .alreadyUnderTarget)"]
    PreCheck -- "否" --> FormatDispatch{"分发至对应格式编码器"}

    FormatDispatch -- "JPEG / HEIC / WebP" --> LossyBS["质量二分搜索 (quality ∈ [0.05, 0.95], 最多 8 次迭代)"]
    FormatDispatch -- "PNG" --> PngBS["调色板量化二分搜索 (colors ∈ [16, 256] + qualityMax ∈ [10, 95])"]

    LossyBS --> CheckTarget{"找到 <= 目标字节数的解?"}
    PngBS --> CheckTarget

    CheckTarget -- "是" --> ReturnBest["返回最接近目标字节数且 <= 目标的最大质量结果 (status = .ready)"]
    CheckTarget -- "否" --> MinLimit["返回最低质量/色数下的最小结果 (status = .targetUnreachable)"]
```

### 5.2 各格式压缩参数映射与算法策略

所有格式在编码前均遵循统一的**预处理规范**：
- **保持原分辨率**：严禁任何像素重采样（Resampling）操作，输出宽高严格等于原图宽高。
- **方向正确性**：若原图包含非标准 EXIF Orientation（如手机竖拍照片的方向标签 `6`/`8`），在解码为 `CGImage` 后预先执行像素级正向旋转，并清空 Orientation 标签（或按正向 `1` 写入），防止剥离 EXIF 后图片横置。
- **元数据与色彩配置**：默认剥离 EXIF 拍摄参数、GPS 定位、厂商私有 Makernote 与内嵌缩略图（常见手机照片仅缩略图与元数据即可占用 20~60KB）；同时**保留 ICC 色彩配置文件（ColorSpace）**，避免广色域图片（Display P3）在 macOS 上发灰偏色。

#### 5.2.1 JPEG / JPG（`ImageIO`）
- **编码参数**：`kCGImageDestinationLossyCompressionQuality`（浮点范围 `0.0` ~ `1.0`）。
- **按压缩质量模式**：高 → `0.30`、中 → `0.50`、低 → `0.70`。
- **按目标大小模式**：
  - 搜索区间：`low = 0.05`, `high = 0.95`（避免 `0.0` 导致的严重色块崩坏，若 `0.05` 仍超标，再额外尝试一次极限下界 `0.01` 确认最低体积）。
  - 收敛条件：最多执行 8 次二分迭代（精度约 `0.35%`），或当满足 `0.95 * targetBytes <= encodedBytes <= targetBytes` 时提前收敛结束，兼顾画质与响应速度。

#### 5.2.2 HEIC / HEIF（`ImageIO`）
- **编码参数**：使用 `AVFileType.heic` / `UTType.heic`（或 `.heif` 对应容器类型），通过 `kCGImageDestinationLossyCompressionQuality` 控制质量。
- **按压缩质量模式**：高 → `0.30`、中 → `0.50`、低 → `0.70`。
- **按目标大小模式**：与 JPEG 相同的二分搜索算法（区间 `[0.05, 0.95]`，极限下探 `0.01`，最多 8 次迭代）。

#### 5.2.3 WebP（静态 `libwebp`）
- **编码参数**：调用 `WebPEncodeRGBA` / `WebPEncodeRGB`（有损模式，`quality` 浮点范围 `0.0` ~ `100.0`，`method = 4` 平衡速度与压缩率）。
- **按压缩质量模式**：高 → `30.0`、中 → `50.0`、低 → `70.0`。
- **按目标大小模式**：在 `[5.0, 95.0]` 区间二分搜索（极限下探 `1.0`），最多 8 次迭代，同时保留 Alpha 通道。

#### 5.2.4 PNG（`libimagequant` + 无损 Deflate 编码）
由于标准 24/32-bit PNG 为无损格式，无法像 JPEG 一样直接调小质量系数，因此采用业界成熟的**有损调色板量化（Indexed 8-bit PNG）+ 最大压缩级别 Deflate**方案，在**100% 保持 `.png` 格式、原分辨率与 Alpha 透明通道**的前提下实现高倍率压缩：

- **按压缩质量模式**：
  - **高 (30%)**：最大色数 `maxColors = 64`，质量区间 `[0, 35]`，适度抖动（`dithering = 0.6`），Deflate 压缩级别 9。
  - **中 (50%)**：最大色数 `maxColors = 128`，质量区间 `[0, 60]`，标准抖动（`dithering = 0.8`），Deflate 压缩级别 9。
  - **低 (70%)**：最大色数 `maxColors = 256`，质量区间 `[0, 85]`，精细抖动（`dithering = 1.0`），Deflate 压缩级别 9。
- **按目标大小模式**：
  - 定义 10 级递增的量化强度阶梯表（从 `(256色, Q=95)` 递减至极限 `(16色, Q=10, dithering=0.3)`），在该有序阶梯表上执行**二分搜索（仅需 4 次量化编码）**。
  - 这样既能大幅减少 PNG 量化耗时，又能精准找到不超过目标 KB 且色彩保留最丰富的调色板方案。
  - 特殊兜底：若原图本身为极简纯色图标（原图已极小），量化结果反而大于原图时，回退至原图字节。

### 5.3 目标大小未达标与反向膨胀边界规则

1. **原分辨率极限未达标（`targetUnreachable`）**：
   - 当算法探索到最低质量下限后，产出字节数仍大于 `targetBytes`，系统**绝不缩小分辨率**，而是取所有尝试中字节数最小的一版作为预览与可下载结果，并在界面清晰展示黄色状态条提示用户实际达成的最小体积。
2. **防止体积反向膨胀**：
   - 在「按压缩质量」模式下，若原图本身已经过高度压缩，导致按选定质量（如「低 70%」）重编码后体积反而大于原图，引擎将识别该情况并保留原图数据，同时在界面标注「原图已足够精简，当前档位未进一步减小体积」。

---

## 6. 数据模型与状态机设计

### 6.1 核心领域模型

以下为数据结构规格定义（用于指导后续 Swift 建模）：

| 模型名称 | 核心字段 | 说明 |
| --- | --- | --- |
| `ImageFormat` | `jpeg`, `png`, `webp`, `heic` | 枚举值，负责关联 `UTType` 与合法扩展名白名单 |
| `CompressionMode` | `targetSize(targetKB: Int)` / `quality(QualityPreset)` | 互斥枚举，确保任一时刻仅有一种模式生效 |
| `QualityPreset` | `high` (0.30), `medium` (0.50), `low` (0.70) | 压缩力度档位，自带 UI 标题与副标题映射 |
| `TargetSizePreset` | `kb30` (30), `kb50` (50, 默认), `kb100` (100) | 目标大小快捷预设 |
| `ImageAsset` | `id`, `sourceURL`, `originalFileName` (不含后缀), `originalExtension` (保留大小写), `format`, `originalData`, `originalByteCount`, `pixelWidth`, `pixelHeight`, `normalizedCGImage` | 加载后的原图不可变实体，内存中持有标准化后的 `CGImage` 避免重复解码 |
| `CompressionStatus` | `ready`, `alreadyUnderTarget`, `targetUnreachable`, `noFurtherReduction` | 细粒度结果状态，驱动 UI 提示条颜色与文案 |
| `CompressionResult` | `data`, `byteCount`, `previewImage`, `status`, `appliedQualitySummary`, `elapsedMs` | 单次压缩产出结果，用于预览画布与下载保存 |
| `PreviewMode` | `original`, `compressed` | 当前画布展示模式（另设临时状态 `isPeekingOriginal` 支持长按/空格瞬时看原图） |

### 6.2 应用状态机流转图

```mermaid
stateDiagram-v2
    [*] --> Empty: 应用启动
    Empty --> Loading: 拖入/选择/粘贴图片
    Loading --> Empty: 首次导入失败 (格式不支持或解码失败, 显示错误提示)
    Loading --> Ready: 换图失败 (保留原画布图片并显示顶部错误提示)
    Loading --> Compressing: 解码成功, 自动按当前参数压缩

    Compressing --> Ready: 压缩完成 (达标 / 未达标提示 / 原图已达标)
    Compressing --> Compressing: 参数变更或换新图 (取消旧 Task, 防抖重启)

    Ready --> Compressing: 切换模式 / 调整预设 / 修改自定义 KB
    Ready --> Loading: 拖入或选择新图片 (直接替换)
    Ready --> Saving: 点击下载 / ⌘S

    Saving --> ConflictPrompt: ~/Downloads 存在同名文件
    ConflictPrompt --> Writing: 选择「覆盖」或「保留两者」
    ConflictPrompt --> Ready: 选择「取消」

    Saving --> Writing: 无同名冲突
    Writing --> Ready: 写入成功 (Toast + Finder 快捷定位)
    Writing --> Ready: 写入失败 (弹窗提示权限或磁盘错误)
```

### 6.3 并发控制与性能优化策略

- **单飞任务取消（Single-Flight Cancellation）**：`CompressorViewModel` 仅持有一个当前压缩 `Task`。每当用户切换模式、点击预设、编辑自定义 KB 或换入新图片时，立即调用 `currentTask?.cancel()`，并在二分搜索的每次迭代头部检查 `try Task.checkCancellation()`，避免无效 CPU 消耗与旧结果乱序覆盖新状态。
- **输入防抖**：针对「手动输入目标 KB」场景增加 `300ms` 防抖；针对按钮点击（预设切换、模式切换、质量切换）无防抖立即触发。
- **解码缓存**：换图加载时仅执行一次完整解码与 EXIF 方向矫正，结果缓存于 `ImageAsset.normalizedCGImage`；后续反复调整压缩参数时直接复用内存像素缓冲，显著缩短重新压缩耗时。
- **及时释放内存**：替换新图片时立即释放旧 `ImageAsset` 与旧 `CompressionResult` 的强引用，防止连续处理多张高分辨率照片导致内存累积。

---

## 7. 文件保存、权限与纯离线安全设计

### 7.1 Downloads 目录保存与命名逻辑

1. **目录定位**：通过系统标准 API `FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first` 获取当前用户的 `~/Downloads` 真实路径（兼容自定义用户目录名与系统语言本地化）。
2. **默认文件名生成**：
   - `baseName = "\(asset.originalFileName)_compression"`
   - `fileName = "\(baseName).\(asset.originalExtension)"`
   - 若来源为剪贴板粘贴且无原始文件名，使用 `clipboard_YYYYMMDD_HHMMSS_compression.png`。
3. **重名检测与「保留两者」自增算法**：
   - 检测到 `targetURL` 已存在时，挂起写入流程并弹出 macOS 原生 `NSAlert`。
   - 用户选择**「覆盖」**：使用 `Data.write(to: targetURL, options: .atomic)` 原子写入，避免写入中断产生半截损坏文件。
   - 用户选择**「保留两者」**：从 `index = 1` 开始循环检查 `"\(baseName)_\(index).\(ext)"` 是否存在，取首个可用路径执行原子写入。
   - 用户选择**「取消」**：立即结束保存流程，保持当前预览状态不变。

### 7.2 macOS 权限与纯离线安全保障

#### App Sandbox 权限配置（Entitlements）

若启用 macOS App Sandbox（推荐，适用于标准安全分发及未来可能的上架需求），仅声明以下**最小必要权限**：

| Entitlement 键 | 值 | 用途说明 |
| --- | --- | --- |
| `com.apple.security.app-sandbox` | `true` | 开启系统沙盒保护 |
| `com.apple.security.files.user-selected.read-only` | `true` | 允许读取用户通过拖放或 `NSOpenPanel` 主动选择的图片 |
| `com.apple.security.files.downloads.read-write` | `true` | 允许免弹窗直接检测并保存压缩文件到系统默认 `~/Downloads` 目录 |
| `com.apple.security.network.client` | **不声明（隐式禁用）** | **从系统内核层面彻底阻断应用发起任何出站网络请求** |
| `com.apple.security.network.server` | **不声明（隐式禁用）** | 禁止监听任何本地或网络端口 |

> **本地直装（非沙盒）分发说明**：如仅以本地 Developer ID / Ad-hoc 签名打包为独立 `.app` 使用，不开启沙盒时首次访问 `~/Downloads` 会由 macOS TCC 弹出一次性系统授权框（“允许访问下载文件夹”），用户同意后后续保存均无感直写，同样保持零网络访问特性。

#### 纯离线承诺与验证点

- **零外部运行时依赖**：`libwebp`、`libimagequant` 等 C/Native 编解码库均以静态库（`.a` / SwiftPM Target）编译链接进主二进制文件内，不依赖用户本机额外安装 Homebrew、ImageMagick、Python 或 Node 环境。
- **零遥测与零检查更新**：不集成崩溃上报 SDK、不使用 `URLSession`、不在启动时访问远程版本接口。
- **断网验收**：在关闭 Wi-Fi 与拔掉网线的完全飞行/离线状态下，从启动应用、导入图片、切换所有格式与模式、预览对比到下载保存，全链路功能与性能完全一致。

---

## 8. 异常处理与边界用例矩阵

| 场景类别 | 触发条件 | 系统预期行为与 UI 反馈 |
| --- | --- | --- |
| **不支持的文件格式** | 拖入 `.gif`、`.svg`、`.tiff`、`.pdf` 或非图片文件 | 拦截导入，顶部弹出非阻塞提示：“暂不支持该格式，请选择 JPEG、PNG、WebP 或 HEIC 图片”；保留当前已加载图片（若有） |
| **多文件同时拖入** | 一次拖入 ≥ 2 个文件 | 仅加载首个合法图片文件，同时轻提示：“当前为单张模式，已为您加载第一张图片” |
| **损坏或伪装后缀图片** | 文件扩展名为 `.png` 但内容损坏/实际为空文件 | `CGImageSource` 解码校验失败，提示：“图片文件已损坏或无法解析”，不崩溃 |
| **超大分辨率图片** | 导入 50MP+（如 8000×6000）大图 | 后台线程执行压缩，画布区域显示加载中 Spinner 指示器（不阻塞 UI 交互）；预览渲染层生成适配屏幕分辨率的展示图以控制显存占用，但底层编码始终基于原图全分辨率进行 |
| **原图已小于目标大小** | 原图 28KB，设定目标大小 50KB | 跳过有损压缩，直接展示原图，蓝色提示条显示“原图已小于目标大小，无需压缩”，仍支持点击下载生成 `_compression` 文件 |
| **原尺寸无法达标** | 4K 复杂风景 PNG 设定目标 30KB | 严守不改分辨率原则，展示最低量化后的最小结果（如 145KB），黄色提示条明确提示“原尺寸下已压缩至极限 145 KB，无法达到 30 KB”，允许用户下载或调高目标值 |
| **自定义 KB 输入非法** | 输入空值、`0`、负数、字母或超过 51200 | 过滤非法字符；空值或超界时不触发压缩，在输入框下方展示红/橙色行内校验提示 |
| **Downloads 目录无权限/满盘** | 用户拒绝 TCC 授权或磁盘空间不足 | 捕获 `NSError`，弹出明确错误弹窗（附“前往系统设置”或检查磁盘空间指引），不丢失当前内存中已压缩好的结果 |
| **文件权限只读/被占用** | 重名弹窗选择“覆盖”，但旧文件被设为锁定只读 | 捕获写入失败异常，提示“无法覆盖已有文件（可能被锁定或无写权限），建议选择‘保留两者’” |

---

## 9. 测试验收标准与性能指标

### 9.1 核心功能验收测试矩阵

后续完成开发实现后，需逐项通过以下测试用例验收：

| 编号 | 测试维度 | 测试用例描述 | 预期结果 |
| --- | --- | --- | --- |
| **T-01** | 纯离线验证 | 断开网络（关闭 Wi-Fi/以太网）后冷启动应用并完成完整导入→压缩→下载流程 | 全程无报错、无卡顿、无任何网络权限请求或外连日志 |
| **T-02** | 格式覆盖与保留 | 分别导入 `.jpg`、`.jpeg`、`.png`（含透明）、`.webp`（含透明）、`.heic` 各一张 | 均正常加载与压缩；导出文件扩展名与原文件一致，实际文件头（Magic Bytes）符合原格式；PNG/WebP 透明通道完好 |
| **T-03** | 默认参数检查 | 首次打开应用导入一张 500KB JPG | 默认处于「按目标大小」模式，默认选中 `50KB`，自动压缩至 ≤ 50KB |
| **T-04** | 目标大小手动输入 | 在「按目标大小」模式输入 `80` 并回车；再输入 `0` / `abc` | 输入 `80` 后自动压缩逼近 80KB；非法输入被拦截且不崩溃 |
| **T-05** | 压缩质量三档 | 切换至「按压缩质量」模式，依次选择 `高 (30%)`、`中 (50%)`、`低 (70%)` | 产出体积严格满足：`高 (30%) < 中 (50%) < 低 (70%)`，画质依次递增 |
| **T-06** | 分辨率不可变约束 | 对 4000×3000 高清图设置目标大小 `30KB` | 导出图片像素尺寸仍严格为 `4000 × 3000`；若无法压到 30KB，界面准确展示极限体积提示 |
| **T-07** | 单图切换对比预览 | 点击「压缩前 / 压缩后」切换，以及放大至 100% 后按住「按住看原图 / 空格键」 | 画布即时无缝切换原图与压缩图，缩放比例与视口偏移量保持完全一致 |
| **T-08** | 下载命名与重名弹窗 | 对 `demo.png` 连续两次点击下载；分别测试「取消」「保留两者」「覆盖」 | 首次生成 `~/Downloads/demo_compression.png`；二次触发原生确认框；选「保留两者」生成 `demo_compression_1.png`；选「覆盖」更新原文件时间戳与内容 |
| **T-09** | 方向与色彩保真 | 导入 iPhone 竖拍带 EXIF Orientation=6 的 HEIC/JPG 照片并压缩 | 预览与下载后的图片方向正确不横置，色彩无明显发灰偏色，GPS 隐私信息已剥离 |
| **T-10** | 频繁操作稳定性 | 快速连续切换预设（30→50→100→高→中→低）并连续拖入不同大图 10 次 | 无 UI 卡顿、无旧任务结果覆盖新参数结果、内存使用平稳无泄漏 |

### 9.2 性能目标基线（Apple Silicon M 系列参考）

| 指标项 | 目标值 |
| --- | --- |
| 应用安装包体积（`.app`） | ≤ 15 MB（含静态编解码库） |
| 冷启动至窗口可交互时间 | ≤ 300 ms |
| 2MB JPEG/HEIC 单次「按压缩质量」耗时 | ≤ 150 ms |
| 2MB JPEG/HEIC「按目标大小」二分搜索耗时 | ≤ 600 ms |
| 2MB PNG「按目标大小」调色板量化二分搜索耗时 | ≤ 1.5 s |
| 空闲状态常驻内存 | ≤ 60 MB |
