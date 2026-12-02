import AppKit
import LiteCompressCore
import SwiftUI

struct MainWindowView: View {
    @Bindable var model: CompressorViewModel

    var body: some View {
        VStack(spacing: 0) {
            if let error = model.importError { banner(error, icon: "exclamationmark.circle", tint: .red) }
            if let notice = model.notice { banner(notice, icon: "info.circle", tint: .secondary) }
            if let asset = model.asset {
                HStack(spacing: 0) {
                    PreviewCanvasView(model: model, asset: asset).id(asset.id)
                    Divider()
                    ControlPanelView(model: model, asset: asset)
                }
            } else {
                empty
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(alignment: .bottom) {
            if let url = model.savedURL {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text("已保存至下载文件夹：\(url.lastPathComponent)").lineLimit(1)
                    Button("在 Finder 中显示") {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                }
                .padding(10)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                .shadow(radius: 6, y: 2)
                .padding(.horizontal, 16)
                .padding(.bottom, 54)
            }
        }
        .overlay {
            if model.dropTarget {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.accentColor.opacity(0.10))
                    .strokeBorder(Color.accentColor, lineWidth: 3)
                    .overlay {
                        Label("松手导入图片", systemImage: "arrow.down.to.line")
                            .font(.headline)
                            .padding(16)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                    }
                    .padding(6)
                    .allowsHitTesting(false)
            }
        }
    }

    private var empty: some View {
        VStack(spacing: 18) {
            VStack(spacing: 14) {
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.system(size: 47, weight: .light))
                    .foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                if model.phase == .loading {
                    ProgressView("正在读取图片…")
                } else {
                    Text("将图片拖拽到此处开始压缩").font(.title2.weight(.semibold))
                    Text("支持 JPEG / PNG / WebP / HEIC").foregroundStyle(.secondary)
                    Button("选择本地图片", action: model.open).buttonStyle(.borderedProminent)
                    Text("⌘O 打开 · ⌘V 粘贴").font(.callout).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.quaternary.opacity(0.22), in: RoundedRectangle(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(.tertiary, style: StrokeStyle(lineWidth: 1, dash: [6, 5]))
            }
            Label("纯离线本地处理 · 图片绝不上传网络", systemImage: "lock.shield")
                .font(.callout).foregroundStyle(.secondary)
        }
        .padding(32)
        .padding(.horizontal, 28)
    }
}

private struct ControlPanelView: View {
    @Bindable var model: CompressorViewModel
    let asset: ImageAsset
    private let targets = [30, 50, 100]

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    Text("压缩模式").font(.headline)
                    Picker("压缩模式", selection: $model.mode) {
                        ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .onChange(of: model.mode) { model.recompress() }
                    if model.mode == .target { targetControls }
                    else { qualityControls }
                    Divider().padding(.vertical, 2)
                    Text("图片信息").font(.headline)
                    // 格式行跟随实际结果，预览原图时仍保留对输出格式的说明。
                    let converted = model.result?.outputFormat == .jpeg && asset.format == .png
                    statistic("格式", converted ? "PNG → JPEG" : asset.format.label)
                    statistic("分辨率", "\(asset.pixelWidth) × \(asset.pixelHeight) px")
                    statistic("原大小", byteLabel(asset.originalByteCount))
                    statistic("压缩后", model.result.map { byteLabel($0.byteCount) } ?? "—")
                    statistic("已节省", model.result.map {
                        (1 - Double($0.byteCount) / Double(asset.originalByteCount))
                            .formatted(.percent.precision(.fractionLength(1)))
                    } ?? "—")
                    if let result = model.result, let status = statusText(result) {
                        Label(status.text, systemImage: status.icon)
                            .foregroundStyle(status.tint)
                            .font(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(16)
                .disabled(model.saving)
            }
            Divider()
            Button(action: model.save) {
                Label("下载图片 (⌘S)", systemImage: "arrow.down.to.line")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!model.canSave)
            .padding(12)
        }
        .frame(width: 260)
        .background(.regularMaterial)
    }

    private var targetControls: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                ForEach(targets, id: \.self) { kb in
                    Button { model.chooseTarget(kb) } label: { Text("\(kb) KB").frame(maxWidth: .infinity) }
                        .buttonStyle(.bordered)
                        .tint(model.target == kb ? .accentColor : .secondary)
                }
            }
            Text("自定义大小").font(.callout).foregroundStyle(.secondary)
            HStack {
                TextField("目标大小", text: Binding(get: { model.targetText }, set: model.editTarget))
                    .onSubmit { model.recompress() }
                    .monospacedDigit()
                Text("KB").foregroundStyle(.secondary)
            }
            if model.target == nil {
                Text("请输入 1 ~ 51200 之间的整数").font(.caption).foregroundStyle(.orange)
            }
        }
    }

    private var qualityControls: some View {
        VStack(spacing: 6) {
            ForEach(QualityPreset.allCases, id: \.self) { preset in
                Button {
                    model.quality = preset
                    model.recompress()
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: model.quality == preset ? "largecircle.fill.circle" : "circle")
                            .foregroundStyle(model.quality == preset ? Color.accentColor : .secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(preset.title).fontWeight(.medium)
                            Text(preset.subtitle).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(model.quality == preset ? .isSelected : [])
            }
        }
    }

    private func statistic(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).monospacedDigit()
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }

    private func statusText(_ result: CompressionResult) -> (text: String, icon: String, tint: Color)? {
        switch result.status {
        case .ready:
            if result.outputFormat == .jpeg && asset.format == .png {
                return ("已转为 JPG 并达标", "checkmark.circle", .green)
            }
            return model.mode == .target ? ("已达标", "checkmark.circle", .green) : nil
        case .alreadyUnderTarget:
            return ("原图已满足目标", "info.circle", .blue)
        case .targetUnreachable:
            return ("未达目标大小", "exclamationmark.triangle", .yellow)
        case .noFurtherReduction:
            return ("已保留原图", "info.circle", .blue)
        }
    }
}

private struct PreviewCanvasView: View {
    @Bindable var model: CompressorViewModel
    let asset: ImageAsset
    @Environment(\.displayScale) private var displayScale
    private var scaleState = SwiftUI.State<CGFloat?>(wrappedValue: nil)
    private var offsetState = SwiftUI.State(wrappedValue: CGSize.zero)
    private var fixedScale: CGFloat? {
        get { scaleState.wrappedValue }
        nonmutating set { scaleState.wrappedValue = newValue }
    }
    private var offset: CGSize {
        get { offsetState.wrappedValue }
        nonmutating set { offsetState.wrappedValue = newValue }
    }
    @GestureState private var translation = CGSize.zero
    @GestureState private var magnification: CGFloat = 1

    var body: some View {
        VStack(spacing: 0) {
            Picker("对比预览", selection: $model.preview) {
                ForEach(PreviewMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 190)
            .disabled(model.result == nil)
            .padding(9)
            if let result = model.result {
                switch result.status {
                case .alreadyUnderTarget:
                    banner("原图（\(byteLabel(asset.originalByteCount))）已满足目标大小 \(model.target ?? 0) KB，无需二次压缩",
                           icon: "info.circle", tint: .blue)
                case .targetUnreachable:
                    let action = result.outputFormat == .jpeg && asset.format == .png ? "已转为 JPG 压缩" : "已压缩"
                    banner("原分辨率下\(action)至极限 \(byteLabel(result.byteCount))，无法达到 \(model.target ?? 0) KB",
                           icon: "exclamationmark.triangle", tint: .yellow)
                case .noFurtherReduction:
                    banner("原图已足够精简，当前档位未进一步减小体积", icon: "info.circle", tint: .blue)
                case .ready: EmptyView()
                }
            }
            GeometryReader { proxy in
                let fit = min(1, min(max(1, proxy.size.width - 28) / CGFloat(asset.pixelWidth),
                                     max(1, proxy.size.height - 28) / CGFloat(asset.pixelHeight)))
                let scale = max(0.01, min(8, (fixedScale ?? fit) * magnification))
                ZStack {
                    let overviewLimit = min(2560, max(asset.pixelWidth, asset.pixelHeight))
                    let useOverview = CGFloat(max(asset.pixelWidth, asset.pixelHeight)) * scale * displayScale
                        <= CGFloat(overviewLimit)
                    if let image = model.imageForDisplay(useOverview: useOverview) {
                        let size = CGSize(width: CGFloat(asset.pixelWidth) * scale,
                                          height: CGFloat(asset.pixelHeight) * scale)
                        let center = CGPoint(x: proxy.size.width / 2 + offset.width + translation.width,
                                             y: proxy.size.height / 2 + offset.height + translation.height)
                        ImageViewport(image: image, size: size, center: center,
                                      checkerboard: asset.normalizedCGImage.hasAlpha)
                    }
                    if model.phase == .compressing || model.phase == .loading {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(model.phase == .loading ? "正在读取图片…" : "正在压缩…")
                        }
                        .padding(9)
                        .background(.regularMaterial, in: Capsule())
                        .frame(maxHeight: .infinity, alignment: .top)
                        .padding(8)
                        .allowsHitTesting(false)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .clipped()
                .gesture(DragGesture().updating($translation) { value, state, _ in state = value.translation }
                    .onEnded { value in
                        offset.width += value.translation.width
                        offset.height += value.translation.height
                    })
                .simultaneousGesture(MagnifyGesture()
                    .updating($magnification) { value, state, _ in state = value.magnification }
                    .onEnded { value in fixedScale = max(0.01, min(8, (fixedScale ?? fit) * value.magnification)) })
            }
            .background(Color(nsColor: .underPageBackgroundColor))
            Divider()
            HStack {
                Button("适应窗口") { fixedScale = nil; offset = .zero }
                Button("100% 原始尺寸") { fixedScale = 1 / displayScale; offset = .zero }
                Spacer(minLength: 5)
                Button {
                    model.preview = .compressed
                } label: {
                    Label("按住看原图", systemImage: "eye")
                }
                .buttonStyle(PeekButtonStyle(model: model))
                .help("按住鼠标或空格键查看原图")
                .disabled(model.result == nil)
            }
            .controlSize(.small)
            .padding(10)
        }
    }
}

/// 固定以视口大小绘制，棋盘格仅出现在图片覆盖的范围内。
private struct ImageViewport: View {
    let image: CGImage
    let size: CGSize
    let center: CGPoint
    let checkerboard: Bool

    var body: some View {
        Canvas { context, viewport in
            let imageRect = CGRect(x: center.x - size.width / 2, y: center.y - size.height / 2,
                                   width: size.width, height: size.height)
            let visible = imageRect.intersection(CGRect(origin: .zero, size: viewport))
            guard !visible.isNull, !visible.isEmpty else { return }
            if checkerboard {
                context.fill(Path(visible), with: .color(Color(white: 0.94)))
                let cell: CGFloat = 10
                let firstX = Int(floor((visible.minX - imageRect.minX) / cell))
                let firstY = Int(floor((visible.minY - imageRect.minY) / cell))
                let lastX = Int(ceil((visible.maxX - imageRect.minX) / cell))
                let lastY = Int(ceil((visible.maxY - imageRect.minY) / cell))
                var tiles = Path()
                for y in firstY..<lastY {
                    for x in firstX..<lastX where (x + y).isMultiple(of: 2) {
                        let tile = CGRect(x: imageRect.minX + CGFloat(x) * cell,
                                          y: imageRect.minY + CGFloat(y) * cell, width: cell, height: cell)
                        tiles.addRect(tile.intersection(visible))
                    }
                }
                context.fill(tiles, with: .color(Color(white: 0.78)))
            }
            if max(image.width, image.height) > 4096 && visible != imageRect {
                // 放大大图时仅将当前可视的原图区域交给渲染器，外扩像素保持插值边缘连续。
                let xScale = imageRect.width / CGFloat(image.width)
                let yScale = imageRect.height / CGFloat(image.height)
                let pixelRect = CGRect(x: (visible.minX - imageRect.minX) / xScale,
                                       y: (visible.minY - imageRect.minY) / yScale,
                                       width: visible.width / xScale, height: visible.height / yScale)
                    .integral.insetBy(dx: -2, dy: -2)
                    .intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
                if let tile = image.cropping(to: pixelRect) {
                    let destination = CGRect(x: imageRect.minX + pixelRect.minX * xScale,
                                             y: imageRect.minY + pixelRect.minY * yScale,
                                             width: pixelRect.width * xScale, height: pixelRect.height * yScale)
                    context.draw(Image(decorative: tile, scale: 1), in: destination)
                }
            } else {
                context.draw(Image(decorative: image, scale: 1), in: imageRect)
            }
        }
        .accessibilityLabel("图片预览")
    }
}

private struct PeekButtonStyle: ButtonStyle {
    let model: CompressorViewModel

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 5))
            .onChange(of: configuration.isPressed) { _, pressed in model.mousePeek = pressed }
            .onDisappear { model.mousePeek = false }
    }
}

private func banner(_ text: String, icon: String, tint: Color) -> some View {
    Label(text, systemImage: icon)
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 6))
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .accessibilityAddTraits(.updatesFrequently)
}

/// 预览、图片信息和确认框统一显示文件大小。
func byteLabel(_ bytes: Int) -> String {
    let number = Double(bytes)
    if bytes >= 1024 * 1024 { return "\((number / 1_048_576).formatted(.number.precision(.fractionLength(2)))) MB" }
    return "\((number / 1024).formatted(.number.precision(.fractionLength(1)))) KB"
}
