import SwiftUI
import Photos
import CoreImage
import CoreImage.CIFilterBuiltins

/// 照片编辑器（系统「照片」编辑器的同款布局与手感）
///
/// 布局对齐系统照片 App：
/// - 顶部：取消 / 完成
/// - 中部：图片实时预览
/// - 底部一级：裁剪旋转 / 调整 / 滤镜 / 标记 四个圆形入口
/// - 底部二级：选中某项后展开对应面板，可「还原」或切回一级
///
/// 性能说明：预览基于降采样小图（长边约 1400pt）实时渲染，
/// 点「完成」时才请求全尺寸原图套用同一套参数导出，避免拖滑块时全分辨率重算卡死。
struct PhotoEditorView: View {
    let asset: PHAsset
    let onSave: (UIImage) -> Void

    @Environment(\.dismiss) private var dismiss

    // 预览源图（降采样）与渲染结果
    @State private var previewSource: UIImage?
    @State private var preview: UIImage?

    // 编辑参数
    @State private var filterIndex = 0
    @State private var exposure: Double = 0      // -1...1
    @State private var contrast: Double = 1      // 0.5...1.5
    @State private var brightness: Double = 0    // -0.3...0.3
    @State private var saturation: Double = 1    // 0...2
    @State private var warmth: Double = 0        // -1...1
    @State private var sharpness: Double = 0     // 0...1
    @State private var rotationDegrees = 0       // 0/90/180/270
    @State private var flipH = false
    @State private var flipV = false

    @State private var activeTool: Tool? = nil
    @State private var isExporting = false

    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    enum Tool: String, CaseIterable {
        case crop, adjust, filters, markup
        var title: String {
            switch self {
            case .crop: return "裁剪旋转"
            case .adjust: return "调整"
            case .filters: return "滤镜"
            case .markup: return "标记"
            }
        }
        var icon: String {
            switch self {
            case .crop: return "crop.rotate"
            case .adjust: return "slider.horizontal.3"
            case .filters: return "camera.filters"
            case .markup: return "pencil.tip.crop.circle"
            }
        }
    }

    /// 系统照片风格的滤镜名（与 CIFilter 一一对应）
    private let filterNames = ["原图", "鲜明", "鲜暖色", "鲜冷色",
                               "反差色", "反差暖色", "单色", "银色调", "黑白"]
    private let filterIdentifiers: [String] = [
        "", "CIPhotoEffectChrome", "CIPhotoEffectProcess", "CIPhotoEffectTransfer",
        "CIPhotoEffectFade", "CIPhotoEffectInstant", "CIPhotoEffectMono",
        "CIPhotoEffectTonal", "CIPhotoEffectNoir"
    ]

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(spacing: 0) {
                topBar
                previewArea
                bottomArea
            }

            if isExporting {
                Color.black.opacity(0.55).ignoresSafeArea()
                VStack(spacing: 12) {
                    ProgressView().tint(.white).scaleEffect(1.2)
                    Text("正在保存…").font(.footnote).foregroundStyle(.white.opacity(0.85))
                }
                .padding(24)
                .liquidGlass(RoundedRectangle(cornerRadius: AppStyle.Radius.medium))
            }
        }
        .task { loadPreview() }
        .task(id: renderKey) { renderPreview() }
    }

    // MARK: - 顶部

    private var topBar: some View {
        HStack {
            Button("取消") { dismiss() }
                .foregroundStyle(.white)
            Spacer()
            Text(activeTool?.title ?? "编辑")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
            Spacer()
            Button("完成") { exportFullSize() }
                .fontWeight(.semibold)
                .foregroundStyle(.yellow)
                .disabled(previewSource == nil || isExporting)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    // MARK: - 预览

    private var previewArea: some View {
        ZStack {
            if let img = preview {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFit()
                    .padding(.horizontal, 8)
            } else {
                ProgressView().tint(.white)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 底部

    @ViewBuilder
    private var bottomArea: some View {
        VStack(spacing: 0) {
            if let tool = activeTool {
                toolPanel(tool)
                    .frame(height: 140)
            }
            toolBar
        }
        .background(Color.black)
    }

    private var toolBar: some View {
        HStack(spacing: 0) {
            ForEach(Tool.allCases, id: \.self) { tool in
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        activeTool = (activeTool == tool) ? nil : tool
                    }
                } label: {
                    VStack(spacing: 5) {
                        Image(systemName: tool.icon)
                            .font(.system(size: 20, weight: .regular))
                        Text(tool.title).font(.system(size: 10))
                    }
                    .foregroundStyle(activeTool == tool ? Color.yellow : Color.white.opacity(0.72))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.top, 8)
        .padding(.bottom, 24)
    }

    @ViewBuilder
    private func toolPanel(_ tool: Tool) -> some View {
        switch tool {
        case .crop:
            cropPanel
        case .adjust:
            adjustPanel
        case .filters:
            filterPanel
        case .markup:
            markupPanel
        }
    }

    private var cropPanel: some View {
        HStack(spacing: 34) {
            cropAction("左转", icon: "rotate.left") {
                rotationDegrees = (rotationDegrees + 270) % 360
            }
            cropAction("右转", icon: "rotate.right") {
                rotationDegrees = (rotationDegrees + 90) % 360
            }
            cropAction("水平翻转", icon: "arrow.left.and.right.righttriangle.left.righttriangle.right") {
                flipH.toggle()
            }
            cropAction("垂直翻转", icon: "arrow.up.and.down.righttriangle.up.righttriangle.down") {
                flipV.toggle()
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 12)
        .frame(maxHeight: .infinity)
    }

    private func cropAction(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 20))
                Text(title).font(.system(size: 10))
            }
            .foregroundStyle(.white.opacity(0.9))
            .frame(width: 62)
        }
        .buttonStyle(.plain)
    }

    private var adjustPanel: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: 4) {
                sliderRow("曝光", value: $exposure, range: -1...1, reset: 0)
                sliderRow("对比度", value: $contrast, range: 0.5...1.5, reset: 1)
                sliderRow("亮度", value: $brightness, range: -0.3...0.3, reset: 0)
                sliderRow("饱和度", value: $saturation, range: 0...2, reset: 1)
                sliderRow("色温", value: $warmth, range: -1...1, reset: 0)
                sliderRow("锐度", value: $sharpness, range: 0...1, reset: 0)
            }
            .padding(.horizontal, 18)
            .padding(.top, 4)
        }
    }

    private func sliderRow(_ title: String, value: Binding<Double>,
                           range: ClosedRange<Double>, reset: Double) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.system(size: 11))
                .foregroundStyle(.white.opacity(0.65))
                .frame(width: 42, alignment: .leading)
            Slider(value: value, in: range)
                .tint(.white)
            Button {
                value.wrappedValue = reset
            } label: {
                Image(systemName: "arrow.counterclockwise")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.5))
            }
            .buttonStyle(.plain)
        }
        .frame(height: 30)
    }

    private var filterPanel: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(0..<filterNames.count, id: \.self) { i in
                    Button {
                        filterIndex = i
                    } label: {
                        VStack(spacing: 6) {
                            ZStack {
                                if let src = previewSource {
                                    Image(uiImage: src)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 54, height: 54)
                                        .clipped()
                                } else {
                                    Rectangle().fill(Color.gray.opacity(0.3))
                                        .frame(width: 54, height: 54)
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: AppStyle.Radius.tag))
                            .overlay(
                                RoundedRectangle(cornerRadius: AppStyle.Radius.tag)
                                    .stroke(filterIndex == i ? Color.yellow : .clear, lineWidth: 2)
                            )
                            Text(filterNames[i])
                                .font(.system(size: 10))
                                .foregroundStyle(filterIndex == i ? .yellow : .white.opacity(0.7))
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 8)
        }
    }

    private var markupPanel: some View {
        VStack(spacing: 8) {
            Image(systemName: "pencil.tip.crop.circle")
                .font(.system(size: 26))
                .foregroundStyle(.white.opacity(0.5))
            Text("标记功能需系统「标记」扩展，\n当前版本暂未内置")
                .font(.system(size: 11))
                .multilineTextAlignment(.center)
                .foregroundStyle(.white.opacity(0.5))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 渲染

    /// 参数指纹：任一参数变化即触发重新渲染预览
    private var renderKey: String {
        "\(filterIndex)|\(exposure)|\(contrast)|\(brightness)|\(saturation)|\(warmth)|\(sharpness)|\(rotationDegrees)|\(flipH)|\(flipV)"
    }

    private func loadPreview() {
        guard previewSource == nil else { return }
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        // 降采样到长边 1400，保证滑块交互流畅
        // 用回调式而非 continuation：requestImage 可能多次回调，重复 resume 会崩溃
        let target = CGSize(width: 1400, height: 1400)
        PHImageManager.default().requestImage(
            for: asset, targetSize: target,
            contentMode: .aspectFit, options: options
        ) { result, info in
            if let degraded = info?[PHImageResultIsDegradedKey] as? Bool, degraded { return }
            guard let result else { return }
            DispatchQueue.main.async {
                previewSource = result
                renderPreview()
            }
        }
    }

    private func renderPreview() {
        guard let src = previewSource else { return }
        preview = render(image: src)
    }

    /// 把当前参数应用到任意尺寸的图片
    private func render(image input: UIImage) -> UIImage? {
        guard let cg = input.cgImage else { return input }
        var ci = CIImage(cgImage: cg)

        // 1) 曝光
        if exposure != 0 {
            let f = CIFilter.exposureAdjust()
            f.inputImage = ci
            f.ev = Float(exposure * 2)
            ci = f.outputImage ?? ci
        }

        // 2) 亮度 / 对比度 / 饱和度
        if brightness != 0 || contrast != 1 || saturation != 1 {
            let f = CIFilter.colorControls()
            f.inputImage = ci
            f.brightness = Float(brightness)
            f.contrast = Float(contrast)
            f.saturation = Float(saturation)
            ci = f.outputImage ?? ci
        }

        // 3) 色温
        if warmth != 0 {
            let f = CIFilter.temperatureAndTint()
            f.inputImage = ci
            f.neutral = CIVector(x: 6500, y: 0)
            f.targetNeutral = CIVector(x: 6500 + CGFloat(warmth) * 2000, y: 0)
            ci = f.outputImage ?? ci
        }

        // 4) 锐度
        if sharpness > 0 {
            let f = CIFilter.sharpenLuminance()
            f.inputImage = ci
            f.sharpness = Float(sharpness * 2)
            ci = f.outputImage ?? ci
        }

        // 5) 滤镜
        let identifier = filterIdentifiers[min(filterIndex, filterIdentifiers.count - 1)]
        if !identifier.isEmpty, let f = CIFilter(name: identifier) {
            f.setValue(ci, forKey: kCIInputImageKey)
            ci = f.outputImage ?? ci
        }

        // 6) 旋转 / 翻转（先归零原点到 (0,0)，避免负坐标导致输出被裁）
        if rotationDegrees != 0 {
            let radians = CGFloat(rotationDegrees) * .pi / 180
            ci = ci.transformed(by: CGAffineTransform(rotationAngle: radians))
        }
        if flipH || flipV {
            var t = CGAffineTransform.identity
            if flipH { t = t.scaledBy(x: -1, y: 1) }
            if flipV { t = t.scaledBy(x: 1, y: -1) }
            ci = ci.transformed(by: t)
        }
        let extent = ci.extent
        if !extent.isInfinite, extent.origin != .zero {
            ci = ci.transformed(by: CGAffineTransform(translationX: -extent.origin.x,
                                                     y: -extent.origin.y))
        }

        guard let outCG = ciContext.createCGImage(ci, from: ci.extent) else { return input }
        return UIImage(cgImage: outCG, scale: input.scale, orientation: input.imageOrientation)
    }

    // MARK: - 导出

    private func exportFullSize() {
        isExporting = true
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .none

        PHImageManager.default().requestImage(
            for: asset, targetSize: PHImageManagerMaximumSize,
            contentMode: .aspectFit, options: options
        ) { img, info in
            // 跳过低清占位回调，等高清结果
            if let degraded = info?[PHImageResultIsDegradedKey] as? Bool, degraded { return }
            DispatchQueue.main.async {
                isExporting = false
                if let img, let out = render(image: img) {
                    onSave(out)
                    dismiss()
                }
            }
        }
    }
}
