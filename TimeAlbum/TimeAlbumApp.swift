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

// MARK: - 设置页

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss

    @AppStorage(TAKeys.theme) private var theme: Int = 0
    @AppStorage(TAKeys.columns) private var columns: Int = 5
    @AppStorage(TAKeys.showDuration) private var showDuration: Bool = true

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
                    guideRow(glyph: "sparkles", title: "重新观看欢迎页") {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                            NotificationCenter.default.post(name: .taShowWelcome, object: nil)
                        }
                    }

                    guideRow(glyph: "hand.tap", title: "重看操作提示") {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                            NotificationCenter.default.post(name: .taShowCoach, object: nil)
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
                            .clipShape(RoundedRectangle(cornerRadius: AppStyle.Radius.medium, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: AppStyle.Radius.medium, style: .continuous)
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
        // 设置页走系统分组列表：浅灰底 + 白色圆角卡片，不叠照片模糊底，避免控件和背景糊成同色
        .scrollContentBackground(.hidden)
        // 底栏是悬浮玻璃条，最后一行要能滚到它上面，不然会被压住半行
        .contentMargins(.bottom, 80, for: .scrollContent)
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.large)
        .enableSwipeBack()
        .onAppear {
            #if DEBUG
            // 调试钩子：模拟器点不动 Form 行，用环境变量直接把面板顶出来截图
            if ProcessInfo.processInfo.environment["TA_SHOW_UPDATE"] == "1" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { showUpdateCheck = true }
            }
            #endif
            refreshCacheInfo()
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
    }

    /// 设置页的可点行：彩色方角图标 + 主文字色标题 + 右侧箭头
    private func setRow(icon: String, tint: Color, title: String,
                         action: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            aboutIcon(icon, tint: tint)
            Text(title)
                .foregroundStyle(.primary)
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .frame(minHeight: 28)
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
    }

    /// 新手引导行的图标回到以前的样子：直接一枚强调色 SF Symbol，不用彩色方角块
    private func guideRow(glyph: String, title: String,
                          action: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Image(systemName: glyph)
                .font(.system(size: 18))
                .foregroundStyle(Color.accentColor)
                .frame(width: 26, alignment: .center)
            Text(title)
                .foregroundStyle(.primary)
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .frame(minHeight: 28)
        .contentShape(Rectangle())
        .onTapGesture(perform: action)
    }

    /// 关于页里统一方角图标，尺寸和名字行对齐
    private func aboutIcon(_ name: String, tint: Color) -> some View {
        Image(systemName: name)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 28, height: 28)
            .background(
                RoundedRectangle(cornerRadius: AppStyle.Radius.tag, style: .continuous)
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

}
// MARK: - 全局背景
//
// TabView 每一页都自带不透明底，所以每页自己铺一层纯色底（与系统「照片」一致），
// 不再叠照片模糊底。

struct TaBackdropModifier: ViewModifier {
    func body(content: Content) -> some View {
        ZStack {
            Color(uiColor: .systemBackground)
                .ignoresSafeArea()
            content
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
                            RoundedRectangle(cornerRadius: AppStyle.Radius.large, style: .continuous)
                                .fill(Color(.secondarySystemGroupedBackground))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: AppStyle.Radius.large, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
                        )
                        .shadow(color: .black.opacity(AppStyle.Shadow.overlayOpacity), radius: AppStyle.Shadow.overlayRadius, y: AppStyle.Shadow.overlayY)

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
                                    RoundedRectangle(cornerRadius: AppStyle.Radius.small, style: .continuous)
                                        .fill(Color.primary.opacity(0.06))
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
            RoundedRectangle(cornerRadius: AppStyle.Radius.small, style: .continuous)
                .fill(Color.primary.opacity(0.06))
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
                    RoundedRectangle(cornerRadius: AppStyle.Radius.medium, style: .continuous)
                        .fill(Color.accentColor)
                } else {
                    RoundedRectangle(cornerRadius: AppStyle.Radius.medium, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: AppStyle.Radius.medium, style: .continuous))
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
                RoundedRectangle(cornerRadius: AppStyle.Radius.small, style: .continuous)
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

/// 设置页自己的分段控件（底栏那颗玻璃的滑动版）。
///
/// 系统 `.pickerStyle(.segmented)` 在 iOS 26 上是玻璃材质，但轨道和选中块几乎同色，
/// 放在白色卡片上完全分不出选中项，所以自己画一层：
/// 一条玻璃轨道 + 一颗不染色的玻璃滑块，滑块和底栏选中项一样会「滑」过去——
/// 既能在分段之间点按，也能按住整条左右拖着走，滑块 1:1 跟手，松手弹到最近的一格。
struct TASegmented<Value: Hashable>: View {
    @Binding var value: Value
    let items: [(value: Value, title: String)]

    init(value: Binding<Value>, items: [(Value, String)]) {
        self._value = value
        self.items = items.map { (value: $0.0, title: $0.1) }
    }

    /// 拖动中滑块的连续位置（0…count-1），nil 表示停在选中项上
    @State private var dragProgress: CGFloat?
    @State private var pressFeedback = UISelectionFeedbackGenerator()

    private var fontSize: CGFloat { items.count > 4 ? 12 : 13 }
    private let pillHeight: CGFloat = 32
    private var corner: CGFloat { pillHeight / 2 }
    private var selectedIndex: Int {
        items.firstIndex { $0.value == value } ?? 0
    }
    private var restProgress: CGFloat { CGFloat(selectedIndex) }
    private var liveProgress: CGFloat { dragProgress ?? restProgress }

    var body: some View {
        GeometryReader { geo in
            // 3pt 轨道内边距，滑块宽度正好等于一格
            let inner = max(1, geo.size.width - 6)
            let step = inner / CGFloat(max(1, items.count))

            ZStack(alignment: .leading) {
                // 滑块压在文字下面：玻璃会把身后那一格糊掉，所以文字要另起一层盖在上面
                Capsule()
                    .fill(Color.clear)
                    .frame(width: step, height: pillHeight)
                    .liquidGlass(Capsule(), interactive: true)
                    .shadow(color: .black.opacity(0.10), radius: 6, y: 2)
                    .offset(x: step * liveProgress)
                    .allowsHitTesting(false)

                HStack(spacing: 0) {
                    ForEach(items.indices, id: \.self) { i in
                        Button {
                            guard i != selectedIndex else { return }
                            pressFeedback.selectionChanged()
                            withAnimation(.spring(response: 0.38, dampingFraction: 0.78)) {
                                value = items[i].value
                            }
                        } label: {
                            Text(items[i].title)
                                .font(.system(size: fontSize, weight: i == selectedIndex ? .semibold : .regular))
                                .foregroundStyle(i == selectedIndex ? Color.primary : Color.secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .frame(maxWidth: .infinity)
                                .frame(height: pillHeight)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(3)
            .liquidGlass(RoundedRectangle(cornerRadius: corner + 3, style: .continuous))
            .contentShape(Rectangle())
            .simultaneousGesture(dragGesture(step: step))
        }
        .frame(height: pillHeight + 6)
    }

    /// 按住整条左右拖着走：滑块连续跟手，松手弹到最近一格
    private func dragGesture(step: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { g in
                // 竖向滑动留给列表滚动，只有横向更明显时才接管
                guard dragProgress != nil
                        || abs(g.translation.width) > abs(g.translation.height) else { return }

                let raw = (g.startLocation.x - 3 - step / 2 + g.translation.width) / step
                let clamped = min(max(raw, 0), CGFloat(items.count - 1))
                dragProgress = clamped

                let nearest = Int(clamped.rounded())
                if nearest != selectedIndex {
                    pressFeedback.selectionChanged()
                    value = items[nearest].value
                }
            }
            .onEnded { _ in
                guard dragProgress != nil else { return }
                let nearest = Int((dragProgress ?? restProgress).rounded())
                withAnimation(.spring(response: 0.38, dampingFraction: 0.78)) {
                    dragProgress = nil
                    value = items[min(max(nearest, 0), items.count - 1)].value
                }
            }
    }
}
