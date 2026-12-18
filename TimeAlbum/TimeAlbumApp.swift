import SwiftUI
import PhotosUI
import Photos

@main
struct TimeAlbumApp: App {
    // 0 跟随系统 1 浅色 2 深色
    @AppStorage(TAKeys.theme) private var theme: Int = 0

    var body: some Scene {
        WindowGroup {
            ContentView()
                .preferredColorScheme(colorScheme)
        }
    }

    private var colorScheme: ColorScheme? {
        switch theme {
        case 1: return .light
        case 2: return .dark
        default: return nil
        }
    }
}

// MARK: - 启动遮罩
//
// 进 App 时照片库还在读，原来就是一片空白。
// 这里盖一层：最近一张照片做高斯模糊底 + 上浅下深的渐变做提亮，
// 中间是放大的 App 图标（轻微呼吸），照片读完再淡出、同时轻微放大离场。

struct SplashView: View {
    /// 背景图（最近一张照片，或用户自定义的那张）
    let asset: PHAsset?
    /// 宿主请求退场：整层（含图标）一起淡出，避免背景先走、图标卡片残留
    var exiting: Bool = false

    @AppStorage(TAKeys.blurRadius) private var blurRadiusSetting: Double = 40
    @AppStorage(TAKeys.blurStyle) private var blurStyle: Int = 1
    @AppStorage(TAKeys.iconAnim) private var iconAnim: Bool = true
    @AppStorage(TAKeys.splashSource) private var splashSource: Int = 0

    @State private var backdrop: UIImage?
    @State private var enter = false
    @State private var breathe = false

    private var blurRadius: CGFloat { CGFloat(blurRadiusSetting) }

    /// 0 纯模糊 / 1 磨砂白 / 2 磨砂暗
    private var veil: Color {
        switch blurStyle {
        case 1: return Color.white.opacity(0.18)
        case 2: return Color.black.opacity(0.34)
        default: return .clear
        }
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                // 兜底底色：没有照片时也压成深色，白字白图标始终看得见；
                // 中心叠一团柔和的品牌色光，避免露出一块死灰
                LinearGradient(
                    colors: [Color(white: 0.11), Color(white: 0.03)],
                    startPoint: .top, endPoint: .bottom
                )

                if let backdrop {
                    Image(uiImage: backdrop)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                        // 模糊会把边缘吃掉，底图多放大一点不留白边
                        .scaleEffect((enter ? 1.0 : 1.12) + (blurRadius / 100))
                        .blur(radius: blurRadius, opaque: true)
                } else {
                    RadialGradient(
                        colors: [
                            Color(red: 0.20, green: 0.30, blue: 0.55).opacity(0.55),
                            .clear
                        ],
                        center: .center,
                        startRadius: 0,
                        endRadius: geo.size.width * 0.7
                    )
                }

                // 磨砂样式：整层再压一层半透明白/黑
                veil

                // 上浅下深：上方压一层浅色提亮，下方压深让图标和字更立得住
                LinearGradient(
                    stops: [
                        .init(color: .white.opacity(0.06), location: 0),
                        .init(color: .clear, location: 0.42),
                        .init(color: .black.opacity(0.42), location: 1)
                    ],
                    startPoint: .top, endPoint: .bottom
                )

                // 中心径向提亮，把视线收到图标上
                RadialGradient(
                    colors: [.white.opacity(0.10), .clear],
                    center: .center,
                    startRadius: 0,
                    endRadius: geo.size.width * 0.75
                )

                VStack(spacing: 18) {
                    FlowerMark(animate: enter, breathe: breathe)
                        .frame(width: 104, height: 104)
                        .shadow(color: .black.opacity(0.28), radius: 22, y: 10)

                    Text("相册")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.92))
                        .shadow(color: .black.opacity(0.35), radius: 6, y: 1)
                        .opacity(enter ? 1 : 0)
                        .offset(y: enter ? 0 : 8)
                }
                // 退场：图标、文字和背景同一层一起淡出，不再单独留下卡片
                .opacity(exiting ? 0 : 1)
                .scaleEffect(exiting ? 0.94 : 1)
            }
            .ignoresSafeArea()
        }
        .onAppear {
            withAnimation(.spring(response: 0.72, dampingFraction: 0.78)) { enter = true }
            if iconAnim {
                withAnimation(.easeInOut(duration: 1.5).repeatForever(autoreverses: true)) {
                    breathe = true
                }
            }
        }
        .task(id: asset?.localIdentifier) {
            if splashSource == 1, let fileImage = TAFiles.image(TAFiles.splashCustomName) {
                backdrop = fileImage
                return
            }
            guard let asset else { return }
            await ThumbnailGate.shared.acquire()
            let img = await PhotoImageLoader.load(asset, target: CGSize(width: 900, height: 900))
            await ThumbnailGate.shared.release()
            if let img { backdrop = img }
        }
    }
}

/// 启动页花形图标：10 片花瓣各自独立成层，入场时从四散位置错开飞入、合成完整花朵。
private struct FlowerMark: View {
    let animate: Bool
    let breathe: Bool

    /// 花瓣颜色（顺时针，从正上方开始），和 App 图标保持一致的彩虹轮
    private let petals: [Color] = [
        Color(red: 1.00, green: 0.59, blue: 0.00), // 橙
        Color(red: 1.00, green: 0.80, blue: 0.00), // 黄
        Color(red: 0.66, green: 0.85, blue: 0.24), // 黄绿
        Color(red: 0.20, green: 0.78, blue: 0.35), // 绿
        Color(red: 0.19, green: 0.84, blue: 0.78), // 青
        Color(red: 0.04, green: 0.52, blue: 1.00), // 蓝
        Color(red: 0.48, green: 0.35, blue: 0.98), // 紫
        Color(red: 0.69, green: 0.32, blue: 0.87), // 品紫
        Color(red: 1.00, green: 0.22, blue: 0.37), // 粉
        Color(red: 1.00, green: 0.27, blue: 0.23)  // 红
    ]

    var body: some View {
        ZStack {
            // 白色圆角底卡（替代素材图自带的白底）
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Color.white)
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(.white.opacity(0.22), lineWidth: 0.8)

            ZStack {
                ForEach(petals.indices, id: \.self) { i in
                    Petal(color: petals[i],
                          angle: Double(i) * 360.0 / Double(petals.count),
                          index: i,
                          animate: animate,
                          breathe: breathe)
                }
                // 花心留白
                Circle()
                    .fill(Color.white)
                    .frame(width: 18, height: 18)
            }
            .frame(width: 84, height: 84)
        }
    }
}

private struct Petal: View {
    let color: Color
    let angle: Double
    let index: Int
    let animate: Bool
    let breathe: Bool

    var body: some View {
        Ellipse()
            .fill(color.opacity(0.92))
            .frame(width: 23, height: 62)
            .offset(y: -31)
            .rotationEffect(.degrees(angle))
            // 入场：花瓣从中心外散、缩小并多转一个角度，随后弹簧回位；
            // 每片错一点点延迟，形成花瓣依次合拢的层次
            .scaleEffect(animate ? 1 : 0.15)
            .opacity(animate ? 1 : 0)
            .rotationEffect(.degrees(animate ? 0 : 28))
            .offset(x: animate ? 0 : 26, y: animate ? 0 : -20)
            .animation(
                .spring(response: 0.62, dampingFraction: 0.62)
                    .delay(0.06 + Double(index) * 0.045),
                value: animate
            )
            // 整体呼吸（花瓣跟着同一份呼吸状态缩放）
            .scaleEffect(breathe ? 1.035 : 1.0, anchor: .center)
    }
}

// MARK: - 设置页

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss

    @AppStorage(TAKeys.theme) private var theme: Int = 0
    @AppStorage(TAKeys.splashSource) private var splashSource: Int = 0
    @AppStorage(TAKeys.splashAssetID) private var splashAssetID: String = ""
    @AppStorage(TAKeys.blurRadius) private var blurRadiusSetting: Double = 40
    @AppStorage(TAKeys.blurStyle) private var blurStyle: Int = 1
    @AppStorage(TAKeys.splashEnabled) private var splashEnabled: Bool = true
    @AppStorage(TAKeys.mainBlur) private var mainBlur: Bool = true
    @AppStorage(TAKeys.mainSource) private var mainSource: Int = 0
    @AppStorage(TAKeys.mainAssetID) private var mainAssetID: String = ""
    @AppStorage(TAKeys.mainBlurRadius) private var mainRadiusSetting: Double = 40
    @AppStorage(TAKeys.mainBlurStyle) private var mainBlurStyle: Int = 1
    @AppStorage(TAKeys.iconAnim) private var iconAnim: Bool = true
    @AppStorage(TAKeys.columns) private var columns: Int = 5
    @AppStorage(TAKeys.showDuration) private var showDuration: Bool = true

    @State private var pickerItem: PhotosPickerItem?
    @State private var mainPickerItem: PhotosPickerItem?
    @State private var mainPreview: UIImage?
    @State private var splashPreview: UIImage?
    @State private var cacheBytes: Int = 0
    @State private var cacheCount: Int = 0
    @State private var showClearDone = false
    @State private var showSupport = false
    @State private var showUpdateCheck = false

    private var versionText: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "2.0.0"
        let build = info?["CFBundleVersion"] as? String ?? "21"
        return "\(short) (\(build))"
    }

    var body: some View {
        // 以 push 方式进入（和相簿详情一样从右侧推入、可左滑返回），不再从底部弹出
        Form {
                // MARK: 新手引导
                Section {
                    Button {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                            NotificationCenter.default.post(name: .taShowWelcome, object: nil)
                        }
                    } label: {
                        HStack {
                            Label("重新观看欢迎页", systemImage: "sparkles")
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }

                    Button {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                            NotificationCenter.default.post(name: .taShowCoach, object: nil)
                        }
                    } label: {
                        HStack {
                            Label("重看操作提示", systemImage: "hand.tap")
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                    }
                } header: {
                    Text("新手引导")
                } footer: {
                    Text("欢迎页看整体介绍；操作提示会用四步圈出日期、照片、相簿和设置。随时可看，不会重置任何设置。")
                }
                .listRowBackground(Color(.secondarySystemGroupedBackground))

                // MARK: 外观
                Section {
                    TASegmented(value: $theme, items: [(0, "跟随系统"), (1, "浅色"), (2, "深色")])
                } header: {
                    Text("外观")
                }
                .listRowBackground(Color(.secondarySystemGroupedBackground))

                // MARK: 背景模糊
                Section {
                    Toggle("主界面模糊背景", isOn: $mainBlur)
                    if mainBlur {
                        TASegmented(value: $mainSource, items: [(0, "最近一张照片"), (1, "自定义图片")])
                        .onChange(of: mainSource) { _, newValue in
                            if newValue == 0 { mainPickerItem = nil }
                        }

                        if mainSource == 1 {
                            PhotosPicker(selection: $mainPickerItem, matching: .images) {
                                HStack {
                                    Text("选择图片")
                                    Spacer()
                                    if let mainPreview {
                                        Image(uiImage: mainPreview)
                                            .resizable()
                                            .scaledToFill()
                                            .frame(width: 34, height: 34)
                                            .clipShape(RoundedRectangle(cornerRadius: 7))
                                    } else {
                                        Text("未选择").foregroundStyle(.secondary)
                                    }
                                    Image(systemName: "chevron.right")
                                        .font(.footnote.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .onChange(of: mainPickerItem) { _, item in
                                guard let item else { return }
                                Task { await loadMainCustom(item) }
                            }
                        }

                        HStack {
                            Text("模糊半径")
                            Slider(value: $mainRadiusSetting, in: 0...100, step: 2) {
                                Text("模糊半径")
                            } minimumValueLabel: {
                                Image(systemName: "drop")
                            } maximumValueLabel: {
                                Image(systemName: "drop.fill")
                            }
                            Text("\(Int(mainRadiusSetting))")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .frame(width: 34, alignment: .trailing)
                        }
                        TASegmented(value: $mainBlurStyle, items: [(0, "纯模糊"), (1, "磨砂白"), (2, "磨砂暗")])
                    }
                } header: {
                    Text("背景")
                } footer: {
                    Text("开启后主界面用最近一张照片做淡白色磨砂底，往下滑照片会透出来一点；关闭则回到纯色背景。")
                }
                .listRowBackground(Color(.secondarySystemGroupedBackground))

                // MARK: 启动页
                Section {
                    Toggle("显示启动遮罩", isOn: $splashEnabled)

                    TASegmented(value: $splashSource, items: [(0, "第一张照片"), (1, "自定义图片")])
                    .onChange(of: splashSource) { _, newValue in
                        if newValue == 0 { pickerItem = nil }
                    }

                    if splashSource == 1 {
                        PhotosPicker(selection: $pickerItem, matching: .images) {
                            HStack {
                                Text("选择图片")
                                Spacer()
                                if let splashPreview {
                                    Image(uiImage: splashPreview)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 34, height: 34)
                                        .clipShape(RoundedRectangle(cornerRadius: 7))
                                } else {
                                    Text("未选择").foregroundStyle(.secondary)
                                }
                                Image(systemName: "chevron.right")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .onChange(of: pickerItem) { _, item in
                            guard let item else { return }
                            Task { await loadCustom(item) }
                        }
                    }

                    HStack {
                        Text("模糊半径")
                        Slider(value: $blurRadiusSetting, in: 0...100, step: 2) {
                            Text("模糊半径")
                        }
                        Text("\(Int(blurRadiusSetting))")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 34, alignment: .trailing)
                    }

                    TASegmented(value: $blurStyle, items: [(0, "纯模糊"), (1, "磨砂白"), (2, "磨砂暗")])

                    Toggle("图标动画", isOn: $iconAnim)
                } header: {
                    Text("启动页")
                } footer: {
                    Text("启动时用你选的照片做模糊底，中间图标轻微呼吸；照片读完自动淡出。模糊半径越大越糊，磨砂白更通透。")
                }
                .listRowBackground(Color(.secondarySystemGroupedBackground))

                // MARK: 网格
                Section {
                    TASegmented(value: $columns, items: (3...8).map { ($0, "\($0) 列") })

                    Toggle("视频时长角标", isOn: $showDuration)

                } header: {
                    Text("网格")
                } footer: {
                    Text("列数也可以直接在相册页双指捏合调整。")
                }
                .listRowBackground(Color(.secondarySystemGroupedBackground))

                // MARK: 存储与关于
                Section {
                    HStack {
                        Text("缩略图缓存")
                        Spacer()
                        Text(cacheCount > 0
                             ? "\(cacheCount) 张 · \(ByteCountFormatter.string(fromByteCount: Int64(cacheBytes), countStyle: .file))"
                             : "空")
                            .foregroundStyle(.secondary)
                    }
                    Button {
                        ThumbnailCache.clear()
                        refreshCacheInfo()
                        showClearDone = true
                    } label: {
                        Text("清除缩略图缓存")
                    }
                    .disabled(cacheCount == 0)
                } header: {
                    Text("存储")
                }
                .listRowBackground(Color(.secondarySystemGroupedBackground))

                Section {
                    // 大图标 + 名字 + 版本：和「加入相簿」那种大行一致，一屏看得清楚
                    HStack(spacing: 16) {
                        Image("AppIconMark")
                            .resizable()
                            .scaledToFill()
                            .frame(width: 64, height: 64)
                            .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 15, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5)
                            )

                        VStack(alignment: .leading, spacing: 4) {
                            Text("时光相册")
                                .font(.system(size: 20, weight: .semibold))
                            Text("版本 \(versionText)")
                                .font(.system(size: 14))
                                .foregroundStyle(.secondary)
                        }

                        Spacer(minLength: 8)
                    }
                    .padding(.vertical, 6)

                    HStack(spacing: 14) {
                        aboutIcon("lock.shield.fill", tint: .blue)
                        Text("照片权限")
                        Spacer()
                        Text(permissionText).foregroundStyle(.secondary)
                    }

                    Button {
                        showUpdateCheck = true
                    } label: {
                        HStack(spacing: 14) {
                            aboutIcon("arrow.down.circle.fill", tint: .blue)
                            Text("检查更新")
                            Spacer()
                            Text(versionText)
                                .font(.system(size: 14))
                                .foregroundStyle(.secondary)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .foregroundStyle(.primary)
                    }
                    .buttonStyle(.tintedRow)

                    Button {
                        showSupport = true
                    } label: {
                        HStack(spacing: 14) {
                            aboutIcon("heart.fill", tint: .pink)
                            Text("资助项目")
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .foregroundStyle(.primary)
                    }
                    .buttonStyle(.tintedRow)

                    Button {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    } label: {
                        HStack(spacing: 14) {
                            aboutIcon("gearshape.fill", tint: .gray)
                            Text("打开系统设置")
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .foregroundStyle(.primary)
                    }
                    .buttonStyle(.tintedRow)
                } header: {
                    Text("关于")
                } footer: {
                    Text("时光相册由个人独立开发并免费提供，禁止任何形式的非法倒卖、二次售卖或商业牟利。")
                }
                .listRowBackground(Color(.secondarySystemGroupedBackground))
        }
        // Form 自带一层不透明底，不去掉的话背景层永远被盖住
        .scrollContentBackground(.hidden)
        .background(.clear)
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        .enableSwipeBack()
        .onAppear {
            #if DEBUG
            // 调试钩子：模拟器点不动 Form 行，用环境变量直接把面板顶出来截图
            if ProcessInfo.processInfo.environment["TA_SHOW_UPDATE"] == "1" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { showUpdateCheck = true }
            }
            #endif
            refreshCacheInfo()
            splashPreview = TAFiles.image(TAFiles.splashCustomName)
            mainPreview = TAFiles.image(TAFiles.mainCustomName)
        }
        .sheet(isPresented: $showSupport) {
            SupportSheet()
        }
        .sheet(isPresented: $showUpdateCheck) {
            UpdateCheckSheet()
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
        }
        .alert("已清除", isPresented: $showClearDone) {
            Button("好", role: .cancel) {}
        }
        .taBackdrop()
    }

    /// 关于页里统一方角图标，尺寸和名字行对齐
    private func aboutIcon(_ name: String, tint: Color) -> some View {
        Image(systemName: name)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 28, height: 28)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(tint.gradient)
            )
    }

    private var permissionText: String {
        switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
        case .authorized: return "完整访问"
        case .limited: return "受限访问"
        case .denied, .restricted: return "已拒绝"
        case .notDetermined: return "未询问"
        @unknown default: return "未知"
        }
    }

    private func refreshCacheInfo() {
        cacheBytes = ThumbnailCache.usedBytes
        cacheCount = ThumbnailCache.usedCount
    }

    /// PhotosPicker 给的是临时副本：这里把它转成一个相册里的 PHAsset，
    /// 只为了记住 localIdentifier（重启后还能取到）。
    private func loadCustom(_ item: PhotosPickerItem) async {
        guard let data = try? await item.loadTransferable(type: Data.self),
              let image = UIImage(data: data) else { return }
        // 统一落盘：受限图库下 itemIdentifier 换不到 PHAsset，存文件才靠得住
        TAFiles.save(image, as: TAFiles.splashCustomName)
        await MainActor.run {
            splashPreview = image
            splashSource = 1
            splashAssetID = ""
        }
    }

    private func loadMainCustom(_ item: PhotosPickerItem) async {
        guard let data = try? await item.loadTransferable(type: Data.self),
              let image = UIImage(data: data) else { return }
        TAFiles.save(image, as: TAFiles.mainCustomName)
        await MainActor.run {
            mainPreview = image
            mainSource = 1
            mainAssetID = ""
        }
    }

    static func customSplashURL() -> URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent("splash-custom.png")
    }
}
// MARK: - 主界面背景
//
// 白色淡磨砂：用最近一张照片压到自己几乎看不见的程度，
// 只剩一点点颜色温度透上来，滚动时也不会抢照片的注意力。

struct MainBlurBackground: View {
    let asset: PHAsset?

    @AppStorage(TAKeys.mainBlur) private var enabled: Bool = true
    @AppStorage(TAKeys.mainBlurRadius) private var radiusSetting: Double = 40
    @AppStorage(TAKeys.mainBlurStyle) private var style: Int = 1

    @AppStorage(TAKeys.mainSource) private var source = 0
    @State private var image: UIImage?

    /// 蒙版浓淡：自定义图片是用户自己挑的，压太死等于白选，所以比「最近一张」更淡一档
    private var veil: Color {
        let custom = source == 1
        switch style {
        case 1: return Color(uiColor: .systemBackground).opacity(custom ? 0.80 : 0.88)
        case 2: return Color(uiColor: .systemBackground).opacity(custom ? 0.66 : 0.78)
        default: return Color(uiColor: .systemBackground).opacity(custom ? 0.42 : 0.58)
        }
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color(uiColor: .systemBackground)
                if enabled, let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                        .blur(radius: CGFloat(radiusSetting) * 0.9, opaque: true)
                    veil
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .task(id: "\(source)-\(asset?.localIdentifier ?? "")") {
            // 自定义图片优先读沙盒文件（不依赖照片权限），没有再退回照片
            if source == 1, let fileImage = TAFiles.image(TAFiles.mainCustomName) {
                image = fileImage
                return
            }
            guard let asset else { image = nil; return }
            await ThumbnailGate.shared.acquire()
            let img = await PhotoImageLoader.load(asset, target: CGSize(width: 700, height: 700))
            await ThumbnailGate.shared.release()
            if let img { image = img }
        }
    }
}

// MARK: - 全局背景
//
// TabView 每一页都自带不透明底，往最外层挂 .background 会被整页盖掉；
// 所以做成「每页自己铺一层」：ZStack 底层放 MainBlurBackground，上层放页面内容。
// 除了启动页，所有页面都套这个。

struct TaBackdropModifier: ViewModifier {
    @AppStorage(TAKeys.mainBlur) private var mainBlur = true
    @State private var fallback: PHAsset?

    func body(content: Content) -> some View {
        ZStack {
            if mainBlur {
                MainBlurBackground(asset: fallback)
            } else {
                Color(uiColor: .systemBackground).ignoresSafeArea()
            }
            content
        }
        .task {
            if fallback == nil { fallback = PhotoManager.latestAsset() }
        }
    }
}

extension View {
    func taBackdrop() -> some View { modifier(TaBackdropModifier()) }
}

// MARK: - 资助项目
//
// 收款码走本地资源（Assets 里的 SupportQR），不联网，也不会被当成功能解锁：
// 资助纯属自愿，点了看不到任何「已解锁」之类的东西。

struct SupportSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    VStack(spacing: 8) {
                        Image(systemName: "heart.fill")
                            .font(.system(size: 26))
                            .foregroundStyle(.pink)
                        Text("支持时光相册")
                            .font(.system(size: 22, weight: .semibold))
                        Text("如果它帮你少翻了几次相册，可以请我喝杯咖啡。\n金额随意，纯属心意。")
                            .font(.system(size: 14))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.top, 6)

                    Image("SupportQR")
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 280)
                        .padding(12)
                        .background(
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .fill(Color(.secondarySystemGroupedBackground))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
                        )
                        .shadow(color: .black.opacity(0.08), radius: 16, y: 6)

                    Text("支付宝「扫一扫」扫码，或长按图片识别")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)

                    Text("时光相册完全免费，资助不会解锁任何功能，也不影响后续更新。\n禁止任何人以本项目名义收费、倒卖或商业牟利。")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                        .padding(.top, 2)
                }
                .frame(maxWidth: .infinity)
                .padding(.bottom, 30)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

// MARK: - 检查更新

/// 只在用户点「检查更新」时才发一次请求：
/// 读 GitHub 的 releases/latest，比对版本号，然后给两个下载入口。
/// 没有后台轮询、不上传任何数据。
enum UpdateChecker {
    static let repoAPI = URL(string: "https://api.github.com/repos/Hei215/TimeAlbum/releases/latest")!
    /// 直链安装包：放在项目自己的 Pages 上（docs/files/TimeAlbum-latest-unsigned.ipa，每次发版覆盖）。
    /// 以前这儿指向 GitHub 的发布页 —— 点一下先跳网页，还得再找 asset 点一次，
    /// 手机上多这一步很容易被当成「下载没反应」。现在点一下就是文件本身。
    static let directDownload = URL(string: "https://hei215.github.io/TimeAlbum/files/TimeAlbum-latest-unsigned.ipa")!
    /// 发布页（写更新日志、看历史版本时用），不再当下载入口
    static let releasePage = URL(string: "https://github.com/Hei215/TimeAlbum/releases/latest")!
    static let panDownload = URL(string: "https://pan.baidu.com/s/1G1dkYoTE1w6tvhchP7zwUw?pwd=8Ss6")!

    struct Release {
        let version: String   // 2.29
        let build: Int        // 29
        /// Release 正文（新版才有）
        var notes: String = ""
        var display: String { "\(version)（Build \(build)）" }
    }

    enum Result {
        case newer(Release)
        case current
        case failed
    }

    /// 从 `v2.29-b29` 这种 tag 里拆出版本和构建号；拆不出来就当失败
    static func parse(tag: String) -> Release? {
        let cleaned = tag.trimmingCharacters(in: .whitespaces).lowercased()
        guard cleaned.hasPrefix("v") else { return nil }
        var body = cleaned.dropFirst()
        var build: Int?
        if let range = body.range(of: "-b") {
            build = Int(body[range.upperBound...])
            body = body[..<range.lowerBound]
        }
        let version = String(body)
        guard !version.isEmpty, let build else { return nil }
        return Release(version: version, build: build)
    }

    /// 当前安装的版本，格式和 parse 出来的对齐
    static var installed: Release {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "0"
        let build = Int(info?["CFBundleVersion"] as? String ?? "0") ?? 0
        return Release(version: short, build: build)
    }

    /// 把 Release 正文里的 markdown 记号去掉，只留人话
    static func cleanNotes(_ body: String) -> String {
        body.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .compactMap { line -> String? in
                guard !line.isEmpty, line != "#", !line.hasPrefix("---") else { return nil }
                var text = line.replacingOccurrences(of: "**", with: "")
                if text.hasPrefix("- ") || text.hasPrefix("* ") { text = "· " + text.dropFirst(2) }
                while text.hasPrefix("#") { text = String(text.dropFirst()).trimmingCharacters(in: .whitespaces) }
                return text
            }
            .joined(separator: "\n")
    }

    /// 本机这一版的改动摘要，用来在「已是最新」时告诉用户这版做了什么
    static func localNotes(version: String, build: Int) -> String {
        let table: [String: String] = [
            "2.30": """
            · 搜索改成原地展开，不再整页弹出
            · 大图沉浸式修掉上下黑边，截图能铺满
            · 分享不再先弹空白窗，命中缓存直接弹
            · 实况文本菜单、分享面板系统项改中文
            · 「关于」里按钮按下有反馈，不再像没点
            · 检查更新面板重做，没有新版就不给下载按钮
            · 大图页底部缩略条不再是一排灰块
            """,
            "2.29": """
            · 相簿页重新设计，封面 + 张数 + 长按菜单
            · 新增回收站，删除的照片可恢复
            · 右侧时间索引条，长列表快速跳转
            · 设置页新增网格列数、缩略图缓存管理
            """
        ]
        if let text = table[version] { return text }
        return "当前安装的是 \(version)（Build \(build)）。"
    }

    static func check() async -> Result {
        var request = URLRequest(url: repoAPI)
        request.timeoutInterval = 12
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return .failed }
            guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tag = object["tag_name"] as? String,
                  var latest = parse(tag: tag) else { return .failed }
            latest.notes = cleanNotes(object["body"] as? String ?? "")
            let me = installed
            // 先比构建号，构建号相同再比版本数字
            if latest.build > me.build { return .newer(latest) }
            if latest.build == me.build, latest.version.compare(me.version, options: .numeric) == .orderedDescending {
                return .newer(latest)
            }
            return .current
        } catch {
            return .failed
        }
    }
}

/// 设置 › 关于 › 检查更新
///
/// 两种形态：
/// - 已是最新：写这一版改了什么，不给下载按钮；
/// - 仓库有新版本：写新版简介 + GitHub / 百度网盘两个下载入口。
struct UpdateCheckSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var state: UpdateChecker.Result?
    @State private var checking = false

    private var currentText: String {
        let me = UpdateChecker.installed
        return "\(me.version)（Build \(me.build)）"
    }

    private var isNewer: Bool {
        if case .newer = state { return true }
        return false
    }

    /// 面板里那一段「更新了什么」
    private var notesText: String? {
        switch state {
        case .newer(let release):
            return release.notes.isEmpty ? "这一版的改动可以到 GitHub 发布页查看。" : release.notes
        case .current:
            let me = UpdateChecker.installed
            return UpdateChecker.localNotes(version: me.version, build: me.build)
        case .failed, .none:
            return nil
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    VStack(spacing: 8) {
                        if state == nil {
                            ProgressView()
                                .controlSize(.regular)
                                .frame(height: 44)
                        } else {
                            Image(systemName: iconName)
                                .font(.system(size: 40, weight: .regular))
                                .foregroundStyle(iconTint)
                                .frame(height: 44)
                        }
                        Text(titleText)
                            .font(.system(size: 17, weight: .semibold))
                            .multilineTextAlignment(.center)
                        if !detailText.isEmpty {
                            Text(detailText)
                                .font(.system(size: 13))
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                    }
                    .padding(.top, 4)

                    if let notesText {
                        notesCard(notesText)
                    }

                    if isNewer {
                        VStack(spacing: 10) {
                            downloadButton("直接下载安装包",
                                           system: "arrow.down.circle",
                                           url: UpdateChecker.directDownload, filled: true)
                            downloadButton("在百度网盘下载",
                                           system: "externaldrive.badge.icloud",
                                           url: UpdateChecker.panDownload, filled: false)
                        }
                        .padding(.top, 2)
                    }

                    if case .failed = state {
                        Button {
                            state = nil
                            Task { await runCheck() }
                        } label: {
                            Text("重试")
                                .font(.system(size: 15, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .frame(height: 44)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(Color.primary.opacity(0.07))
                                )
                        }
                        .buttonStyle(PressDimStyle())
                        .padding(.top, 2)
                    }
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 26)
                .frame(maxWidth: .infinity)
            }
            .safeAreaInset(edge: .bottom) {
                Text("当前版本 \(currentText)")
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 10)
                    .padding(.bottom, 8)
                    .background(alignment: .top) {
                        // 用一条发丝线代替 .bar：.bar 是接近纯白的，
                        // 铺在面板底部会在 Home 指示条那条露出白边
                        VStack(spacing: 0) {
                            Rectangle()
                                .fill(Color.primary.opacity(0.08))
                                .frame(height: 0.5)
                            Spacer(minLength: 0)
                        }
                        .allowsHitTesting(false)
                    }
            }
            .navigationTitle("检查更新")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .task { await runCheck() }
        }
    }

    /// 更新内容小框
    private func notesCard(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(isNewer ? "新版更新内容" : "本版更新")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.secondary)
            Text(text)
                .font(.system(size: 13))
                .foregroundStyle(.primary)
                .lineSpacing(5)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
    }

    private var iconName: String {
        switch state {
        case .newer: return "arrow.down.circle.fill"
        case .current: return "checkmark.circle.fill"
        case .failed: return "wifi.exclamationmark"
        case nil: return "arrow.triangle.2.circlepath"
        }
    }

    private var iconTint: Color {
        switch state {
        case .newer: return .blue
        case .current: return .green
        case .failed: return .orange
        case nil: return .secondary
        }
    }

    private var titleText: String {
        switch state {
        case .newer(let release): return "发现新版本 \(release.display)"
        case .current: return "已是最新版本"
        case .failed: return "暂时获取不到版本信息"
        case nil: return "正在检查…"
        }
    }

    private var detailText: String {
        switch state {
        case .newer: return "你当前是 \(currentText)，可以从下面任意一处下载新包。"
        case .current: return "你现在用的是最新一版。"
        case .failed: return "可能没联网或网络受限。"
        case nil: return ""
        }
    }

    @ViewBuilder
    private func downloadButton(_ title: String, system: String, url: URL, filled: Bool) -> some View {
        Button {
            UIApplication.shared.open(url)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: system).font(.system(size: 14, weight: .semibold))
                Text(title).font(.system(size: 16, weight: .semibold))
            }
            .foregroundStyle(filled ? Color.white : Color.primary)
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .background {
                if filled {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.accentColor)
                } else {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressDimStyle())
    }

    private func runCheck() async {
        guard !checking else { return }
        checking = true
        let result = await UpdateChecker.check()
        await MainActor.run {
            withAnimation(.easeOut(duration: 0.2)) { state = result }
            checking = false
        }
    }
}

/// 按下时轻微缩小、变暗，松手回弹——自绘按钮的按压反馈
struct PressDimStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.82 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// 设置页整行按钮：按下时整行淡淡压暗，跟系统列表行一个手感
struct RowPressButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.08 : 0))
                    .padding(.horizontal, -12)
                    .padding(.vertical, -9)
                    .allowsHitTesting(false)
            )
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == RowPressButtonStyle {
    static var tintedRow: RowPressButtonStyle { RowPressButtonStyle() }
}


// MARK: - 分段控件

/// 设置页自己的分段控件。
///
/// 为什么不用系统的 `.pickerStyle(.segmented)`：设置页底下压着主界面的模糊背景，
/// 系统分段控件在 iOS 26 上是玻璃材质，轨道和选中块几乎同色 ——
/// 看起来就是「按钮和背景一个颜色」，选没选中完全分不出来。
/// 这条自己画：浅灰轨道 + 白色滑块 + 一点投影，放任何背景上都立得住。
struct TASegmented<Value: Hashable>: View {
    @Binding var value: Value
    let items: [(value: Value, title: String)]
    @Namespace private var ns

    init(value: Binding<Value>, items: [(Value, String)]) {
        self._value = value
        self.items = items.map { (value: $0.0, title: $0.1) }
    }

    private var fontSize: CGFloat { items.count > 4 ? 12 : 13 }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items.indices, id: \.self) { i in
                let item = items[i]
                let selected = item.value == value
                Button {
                    guard !selected else { return }
                    withAnimation(.snappy(duration: 0.22)) { value = item.value }
                } label: {
                    Text(item.title)
                        .font(.system(size: fontSize, weight: selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Color.primary : Color.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity)
                        .frame(height: 30)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(Color(uiColor: .secondarySystemGroupedBackground))
                                    .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
                                    .matchedGeometryEffect(id: "seg", in: ns)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(Color.primary.opacity(0.07))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
                )
        )
    }
}
