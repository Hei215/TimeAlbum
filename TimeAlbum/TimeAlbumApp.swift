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
                // 兜底底色：没有照片时也压成深色，白字白图标始终看得见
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
                    LinearGradient(
                        colors: [Color(uiColor: .secondarySystemBackground), Color(uiColor: .systemBackground)],
                        startPoint: .top, endPoint: .bottom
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
                    Image("AppIconMark")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 104, height: 104)
                        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                                .strokeBorder(.white.opacity(0.22), lineWidth: 0.8)
                        }
                        .shadow(color: .black.opacity(0.28), radius: 22, y: 10)
                        .scaleEffect(iconAnim ? (enter ? 1.0 : 0.84) * (breathe ? 1.035 : 1.0) : 1.0)
                        .opacity(enter ? 1 : 0)

                    Text("相册")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.92))
                        .shadow(color: .black.opacity(0.35), radius: 6, y: 1)
                        .opacity(enter ? 1 : 0)
                        .offset(y: enter ? 0 : 8)
                }
            }
            .ignoresSafeArea()
        }
        .onAppear {
            withAnimation(.spring(response: 0.72, dampingFraction: 0.78)) { enter = true }
            withAnimation(.easeOut(duration: 1.4)) { }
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
                } header: {
                    Text("新手引导")
                } footer: {
                    Text("再看看时光相册的五个小特点，看完直接「完成」即可，不会重置任何设置。")
                }

                // MARK: 外观
                Section {
                    Picker("主题", selection: $theme) {
                        Text("跟随系统").tag(0)
                        Text("浅色").tag(1)
                        Text("深色").tag(2)
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("外观")
                }

                // MARK: 背景模糊
                Section {
                    Toggle("主界面模糊背景", isOn: $mainBlur)
                    if mainBlur {
                        Picker("背景图片", selection: $mainSource) {
                            Text("最近一张照片").tag(0)
                            Text("自定义图片").tag(1)
                        }
                        .pickerStyle(.segmented)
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
                            Slider(value: $blurRadiusSetting, in: 0...100, step: 2) {
                                Text("模糊半径")
                            } minimumValueLabel: {
                                Image(systemName: "drop")
                            } maximumValueLabel: {
                                Image(systemName: "drop.fill")
                            }
                            Text("\(Int(blurRadiusSetting))")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .frame(width: 34, alignment: .trailing)
                        }
                        Picker("模糊样式", selection: $blurStyle) {
                            Text("纯模糊").tag(0)
                            Text("磨砂白").tag(1)
                            Text("磨砂暗").tag(2)
                        }
                        .pickerStyle(.segmented)
                    }
                } header: {
                    Text("背景")
                } footer: {
                    Text("开启后主界面用最近一张照片做淡白色磨砂底，往下滑照片会透出来一点；关闭则回到纯色背景。")
                }

                // MARK: 启动页
                Section {
                    Toggle("显示启动遮罩", isOn: $splashEnabled)

                    Picker("背景来源", selection: $splashSource) {
                        Text("第一张照片").tag(0)
                        Text("自定义图片").tag(1)
                    }
                    .pickerStyle(.segmented)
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

                    Picker("模糊样式", selection: $blurStyle) {
                        Text("纯模糊").tag(0)
                        Text("磨砂白").tag(1)
                        Text("磨砂暗").tag(2)
                    }
                    .pickerStyle(.segmented)

                    Toggle("图标动画", isOn: $iconAnim)
                } header: {
                    Text("启动页")
                } footer: {
                    Text("启动时用你选的照片做模糊底，中间图标轻微呼吸；照片读完自动淡出。模糊半径越大越糊，磨砂白更通透。")
                }

                // MARK: 网格
                Section {
                    Picker("列数", selection: $columns) {
                        ForEach(3...8, id: \.self) { n in
                            Text("\(n) 列").tag(n)
                        }
                    }
                    .pickerStyle(.segmented)

                    Toggle("视频时长角标", isOn: $showDuration)

                } header: {
                    Text("网格")
                } footer: {
                    Text("列数也可以直接在相册页双指捏合调整。")
                }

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
                    .buttonStyle(.plain)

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
                    .buttonStyle(.plain)
                } header: {
                    Text("关于")
                } footer: {
                    Text("时光相册由个人独立开发并免费提供，禁止任何形式的非法倒卖、二次售卖或商业牟利。")
                }
        }
        // Form 自带一层不透明底，不去掉的话背景层永远被盖住
        .scrollContentBackground(.hidden)
        .background(.clear)
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.inline)
        .enableSwipeBack()
        .onAppear {
            refreshCacheInfo()
            splashPreview = TAFiles.image(TAFiles.splashCustomName)
            mainPreview = TAFiles.image(TAFiles.mainCustomName)
        }
        .sheet(isPresented: $showSupport) {
            SupportSheet()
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
    @AppStorage(TAKeys.blurRadius) private var radiusSetting: Double = 40
    @AppStorage(TAKeys.blurStyle) private var style: Int = 1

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
