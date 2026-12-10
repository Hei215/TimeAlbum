import SwiftUI
import UIKit
import Photos
import VisionKit
import ImageIO
import CoreLocation
import LinkPresentation
import AVKit
import AVFoundation

/// 大图查看器（iOS 27 液态玻璃简约风）
/// 顶部：圆形返回 + 胶囊地点/日期 + 圆形更多
/// 底部：圆形分享 + 胶囊三按钮（收藏/信息/调整）+ 圆形删除
/// 支持：从缩略图原生缩放转场进入/退出、左右翻页、双击/捏合缩放、
///       长按用系统「实况文本」选中文字（不是自建面板）、上滑分享、查看信息
struct PhotoDetailView: View {
    @State private var assets: [PHAsset]
    @State private var currentIndex: Int
    @State private var zoomSourceID: String
    let namespace: Namespace.ID
    @State private var showShare = false
    @State private var shareItems: [Any] = []
    @State private var showDeleteConfirm = false
    @State private var errorMessage: String?
    @State private var toastText: String?
    @State private var showEditor = false
    @State private var showAddToAlbum = false
    /// 点一下图片 → 藏起顶栏、胶片条和底部工具栏，只留照片；再点一下回来
    @State private var chromeVisible = true
    /// 信息面板请求由根视图呈现，避免继承大图的缩放转场。
    @Binding var infoRequest: PhotoInfoRequest?
    /// 反地理编码得到的地名（对应截图里顶部胶囊的第一行）
    @State private var placeName: String = "未记录位置"

    /// 下拉时的轻微跟手位移：只做手感反馈，最多 28pt。
    /// 真正「退出」这一下交给系统的 zoom 转场（图从大图位置缩回缩略图）。
    /// 以前是自己把图滑出屏幕、再用 disablesAnimations 去 pop —— 那个
    /// transaction 关不掉 NavigationStack 的 zoom 转场，两套动画叠在一起，
    /// 系统缩回的是「已经空了的一页」，于是先白屏、再飞一张白卡片，才是那一抽。
    @State private var dragOffset: CGFloat = 0

    // 收藏列表：@AppStorage 不支持 [String]/Set，改用 UserDefaults 手动持久化
    @State private var favoriteIDs: Set<String> = []
    let onPhotosChanged: () -> Void
    let onMoveToTrash: ([PHAsset]) async -> Bool
    @Environment(\.dismiss) private var dismiss

    init(assets: [PHAsset], startIndex: Int,
         transitionID: String, namespace: Namespace.ID,
         onPhotosChanged: @escaping () -> Void,
         onMoveToTrash: @escaping ([PHAsset]) async -> Bool,
         infoRequest: Binding<PhotoInfoRequest?>) {
        _assets = State(initialValue: assets)
        _currentIndex = State(initialValue: startIndex)
        _zoomSourceID = State(initialValue: transitionID)
        self.namespace = namespace
        self.onPhotosChanged = onPhotosChanged
        self.onMoveToTrash = onMoveToTrash
        _infoRequest = infoRequest
    }

    var body: some View {
        ZStack {
            // 跟随系统深浅色。这里必须始终不透明：NavigationStack push 之后
            // 下面那页不参与绘制，背景一旦透明，露出来的是窗口白底 —— 那就是白闪。
            // 沉浸模式（点一下图）时背景压成纯黑，照片像浮在黑底上；
            // 恢复工具栏时再淡回系统底色
            (chromeVisible ? Color(uiColor: .systemBackground) : Color.black)
                .ignoresSafeArea()
                .animation(.easeInOut(duration: 0.22), value: chromeVisible)

            if assets.isEmpty {
                VStack(spacing: 16) {
                    Image(systemName: "photo.stack").font(.system(size: 50)).foregroundStyle(.secondary)
                    Text("没有照片了").foregroundStyle(.secondary)
                }
            } else {
                VStack(spacing: 0) {
                    // 顶部
                    HStack(spacing: 12) {
                        roundButton(system: "chevron.left", size: 44) { dismiss() }
                        VStack(spacing: 2) {
                            Text(locationTitle).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                            Text(dateSubtitle).font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .padding(.horizontal, 12)
                        .liquidGlass(Capsule(), interactive: true)
                        Menu {
                            Button("加入相簿") { showAddToAlbum = true }
                            Button("分享") { shareCurrent() }
                            Button("在系统照片中编辑") { openInPhotos() }
                            Button("删除", role: .destructive) { showDeleteConfirm = true }
                        } label: {
                            roundButton(system: "ellipsis", size: 44) {}
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .opacity(chromeVisible ? 1 : 0)
                    .allowsHitTesting(chromeVisible)

                    // 原生分页滚动：手指按下即跟手，到当天最后一张可继续翻到下一天。
                    PhotoPagerView(assets: assets, currentIndex: $currentIndex) {
                        withAnimation(.easeInOut(duration: 0.22)) { chromeVisible.toggle() }
                    }
                        .frame(maxHeight: .infinity)
                        // 下拉只做一点点跟手（≤28pt），松手后交给系统 zoom 缩回缩略图；
                        // 自己把图滑出屏幕再 pop，会和系统转场抢时间轴，那才是「抽」。
                        .offset(y: dragOffset)
                        .simultaneousGesture(dismissDragGesture)
                    
                    // 缩略图胶片条
                    //
                    // 这里以前用的是 HStack —— 非懒加载。相册里有 2 万张照片时，
                    // 一进大图就会当场创建 2 万个 FilmThumb 视图、每个还各自发一次
                    // 取图请求。这就是「点开大图要顿一下、转场发涩」的真正原因。
                    // 换成 LazyHStack 后只创建可见的十来个，并自动滚到当前这张。
                    GeometryReader { geo in
                        ScrollViewReader { proxy in
                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(spacing: 5) {
                                    ForEach(assets.indices, id: \.self) { index in
                                        FilmThumb(asset: assets[index],
                                                  isCurrent: index == currentIndex)
                                            .onTapGesture { withAnimation { currentIndex = index } }
                                    }
                                }
                                .padding(.horizontal, 16)
                            }
                            .frame(width: geo.size.width)
                            // 等一帧布局完成再滚：LazyHStack 还没铺开时 scrollTo 会落空
                            .task(id: assets.count) {
                                try? await Task.sleep(nanoseconds: 60_000_000)
                                proxy.scrollTo(currentIndex, anchor: .center)
                            }
                            .onChange(of: currentIndex) { _, newValue in
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    proxy.scrollTo(newValue, anchor: .center)
                                }
                            }
                        }
                    }
                    .frame(height: 52)
                    .opacity(chromeVisible ? 1 : 0)
                    .allowsHitTesting(chromeVisible)

                    // 底部工具栏：分享圆钮 + 胶囊（收藏 / 信息 / 调整）+ 删除圆钮
                    HStack(spacing: 12) {
                        roundButton(system: "square.and.arrow.up") { shareCurrent() }
                        HStack(spacing: 4) {
                            pillButton(system: isFavorite ? "heart.fill" : "heart",
                                       tint: isFavorite ? .orange : .primary) { toggleFavorite() }
                            // ⓘ 是「信息」入口（和系统照片一致），不再拿去触发识别文字
                            pillButton(system: "info.circle") {
                                if let asset = currentAsset {
                                    infoRequest = PhotoInfoRequest(asset: asset, placeName: placeName)
                                }
                            }
                            // 视频没有照片编辑入口，隐藏「调整」避免传出空白页
                            pillButton(system: "folder.badge.plus") { showAddToAlbum = true }
                            if currentAsset?.mediaType != .video {
                                pillButton(system: "slider.horizontal.3") { showEditor = true }
                            }
                        }
                        .padding(.horizontal, 6)
                        .liquidGlass(Capsule(), interactive: true)
                        roundButton(system: "trash", tint: .red) { showDeleteConfirm = true }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 8)
                    .opacity(chromeVisible ? 1 : 0)
                    .allowsHitTesting(chromeVisible)
                    // 大图页已经把「相册 / 相簿 / 回收站」底栏收掉了，这条路本来就该贴到最底，
                    // 所以只留安全区 + 一点点呼吸，不再额外空出一截。
                    .padding(.bottom, 4)
                }
            }

            // 轻提示
            if let toast = toastText {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.subheadline)
                        .padding(.horizontal, 18).padding(.vertical, 10)
                        .liquidGlass(Capsule())
                        .padding(.bottom, 120)
                }
                .transition(.opacity)
            }
        }
        // 原生缩放转场：进入时从点中的缩略图放大到全屏，退出时缩回原位
        // 退出这一下完全交给系统，不要在这里再叠自绘动画。
        // 必须挂在页面根视图上，挂到内部子视图（如 TabView）系统不会识别
        .navigationTransition(.zoom(sourceID: zoomSourceID, in: namespace))
        // 翻页后把转场目标切到当前这张，退出时缩回当前缩略图而非最初点的那张
        .onChange(of: currentIndex) { _, newValue in
            guard newValue >= 0, newValue < assets.count else { return }
            zoomSourceID = assets[newValue].localIdentifier
            updatePlaceName()
        }
        // 等转场动画走完再预热左右两张：不跟当前这张抢解码，
        // 但手指一划就能直接出图，不用再等 iCloud / 解码。
        .task(id: currentIndex) {
            try? await Task.sleep(nanoseconds: 350_000_000)
            var neighbors: [PHAsset] = []
            if currentIndex + 1 < assets.count { neighbors.append(assets[currentIndex + 1]) }
            if currentIndex - 1 >= 0 { neighbors.append(assets[currentIndex - 1]) }
            LargeImageCache.prefetch(neighbors)
        }
        // 页面自带顶部栏，隐藏系统导航栏避免双层
        .toolbar(.hidden, for: .navigationBar)
        // 导航栏藏了、返回按钮也藏了，系统会连带关掉边缘左滑返回，这里放开
        .enableSwipeBack()
        // 看图时隐藏系统标签栏（iOS 26 的 TabView 不会像 UIKit 那样自动隐藏）
        .toolbar(.hidden, for: .tabBar)
        .onAppear {
            favoriteIDs = FavoritesStore.load()
            updatePlaceName()
        }
        .sheet(isPresented: $showShare) { ShareSheet(activityItems: shareItems) }
        .sheet(isPresented: $showAddToAlbum) {
            AddToAlbumSheet(assets: currentAsset.map { [$0] } ?? [])
        }
        .fullScreenCover(isPresented: $showEditor) {
            if let asset = currentAsset {
                PhotoEditorView(asset: asset) { edited in
                    saveImageToPhotos(edited)
                }
            }
        }
        .confirmationDialog("移到最近删除？", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button("删除", role: .destructive) { deleteCurrent() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("照片会移到「最近删除」，可在回收站恢复。")
        }
        .alert("操作失败", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var currentAsset: PHAsset? {
        guard currentIndex < assets.count else { return nil }
        return assets[currentIndex]
    }

    /// 下拉手势：只负责「判定要不要退出」，不做位移动画。
    /// 给一点点跟手反馈（最多 28pt，松手前就归零），真正的缩回缩略图由系统
    /// zoom 转场完成 —— 这样全程只有一条时间轴，不会再有白屏 + 抽一下。
    /// 上滑 = 分享。只接管明显的竖直手势，横向仍交给分页器。
    private var dismissDragGesture: some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { value in
                let dy = value.translation.height
                let dx = value.translation.width
                guard abs(dy) > abs(dx) * 1.2, dy > 0 else { return }
                // 阻尼跟手，最多 28pt；越拖越沉，手感像有橡皮筋
                dragOffset = min(28, dy * 0.22)
            }
            .onEnded { value in
                let dy = value.translation.height
                let dx = value.translation.width
                guard abs(dy) > abs(dx) else {
                    dragOffset = 0
                    return
                }
                if dy < -80 {
                    dragOffset = 0
                    shareCurrent()
                } else if dy > 90 || value.predictedEndTranslation.height > 380 {
                    // 归零再 pop：系统抓的是「当前这一帧」的快照，
                    // 带着 28pt 位移去缩回会看到一下跳变。
                    dragOffset = 0
                    dismiss()
                } else {
                    withAnimation(.easeOut(duration: 0.18)) { dragOffset = 0 }
                }
            }
    }

    private var isFavorite: Bool {
        guard let a = currentAsset else { return false }
        return a.isFavorite || favoriteIDs.contains(a.localIdentifier)
    }

    private var locationTitle: String {
        if currentAsset?.mediaSubtypes.contains(.photoScreenshot) == true {
            return "截图"
        }
        return placeName
    }

    /// 第二行：与系统照片一致，显示「星期二 11:58」（时间跟随系统的 12/24 小时制）
    private var dateSubtitle: String {
        guard let date = currentAsset?.creationDate else { return "" }
        let weekday = DateFormatter()
        weekday.locale = Locale(identifier: "zh_CN")
        weekday.dateFormat = "EEEE"
        let time = DateFormatter()
        time.locale = Locale(identifier: "zh_CN")
        time.timeStyle = .short
        return "\(weekday.string(from: date)) \(time.string(from: date))"
    }

    /// 用坐标反查地名，失败则回退为「未记录位置」
    private func updatePlaceName() {
        guard let asset = currentAsset else { return }
        if asset.mediaSubtypes.contains(.photoScreenshot) {
            placeName = "截图"
            return
        }
        guard let loc = asset.location else {
            placeName = "未记录位置"
            return
        }
        CLGeocoder().reverseGeocodeLocation(loc, preferredLocale: Locale(identifier: "zh_CN")) { marks, _ in
            DispatchQueue.main.async {
                guard let m = marks?.first else {
                    placeName = "未记录位置"
                    return
                }
                // 优先取 POI 名（如学校、商场），其次街道、城市
                placeName = m.name ?? m.locality ?? m.administrativeArea ?? "未记录位置"
            }
        }
    }

    private func roundButton(system: String, tint: Color = .primary, size: CGFloat = 52,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: system).font(.system(size: size >= 50 ? 20 : 17, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: size, height: size)
                .liquidGlass(Circle(), interactive: true)
        }
        .buttonStyle(.plain)
    }

    private func pillButton(system: String, tint: Color = .primary,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: system).font(.system(size: 22))
                .foregroundStyle(tint)
                .frame(width: 48, height: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - 数据操作
    private func requestFullImage(_ asset: PHAsset, handler: @escaping (UIImage?) -> Void) {
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .highQualityFormat
        PHImageManager.default().requestImage(
            for: asset, targetSize: PHImageManagerMaximumSize,
            contentMode: .aspectFit, options: options
        ) { img, _ in DispatchQueue.main.async { handler(img) } }
    }

    private func shareCurrent() {
        guard let a = currentAsset else { return }
        // 必须传「文件 URL」而不是 UIImage：
        // UIActivityViewController 拿到 UIImage 时只知道"有个图片对象"，
        // 头部会显示通用图标，活动列表也只有精简几项；
        // 传照片原文件才能在头部显示照片预览，并给出「存储图像 / 拷贝照片 /
        // 添加到相簿 / 用作墙纸 / 打印」这整套系统照片活动。
        DispatchQueue.global(qos: .userInitiated).async {
            let url = ShareFileExporter.export(a)
            DispatchQueue.main.async {
                if let url {
                    // 用 item source 而不是裸 URL：可以给分享面板补上
                    // 「1 张照片」标题 + 照片缩略图，头部就和系统照片 App 一样了
                    shareItems = [PhotoShareItem(url: url)]
                    showShare = true
                } else {
                    // 导出失败（iCloud 图未下载等）时退回传图片本身，至少能分享
                    requestFullImage(a) { img in
                        guard let img else { errorMessage = "无法读取这张照片"; return }
                        shareItems = [img]
                        showShare = true
                    }
                }
            }
        }
    }

    private func saveCurrent() {
        guard let a = currentAsset else { return }
        requestFullImage(a) { img in
            guard let img else { errorMessage = "无法读取这张照片"; return }
            saveImageToPhotos(img)
        }
    }

    private func saveImageToPhotos(_ image: UIImage) {
        PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.creationRequestForAsset(from: image)
        } completionHandler: { ok, _ in
            DispatchQueue.main.async { toast(ok ? "已保存到相册" : "保存失败，请检查权限") }
        }
    }

    /// 收藏直接写进系统「照片」的收藏集合：
    /// 这里收藏 → 系统相册里也是收藏；在系统相册里取消 → App 这边角标同步消失。
    private func toggleFavorite() {
        guard let a = currentAsset else { return }
        let id = a.localIdentifier
        let target = !isFavorite

        PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest(for: a).isFavorite = target
        } completionHandler: { success, _ in
            DispatchQueue.main.async {
                guard success else {
                    toast("操作失败，请检查相册权限")
                    return
                }
                if target { favoriteIDs.insert(id) } else { favoriteIDs.remove(id) }
                // 本地那份只是兜底缓存，真正的状态以系统为准
                FavoritesStore.save(favoriteIDs)
                // 拿回最新的 PHAsset，让按钮状态立刻翻转，不用退出重进
                if let fresh = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject,
                   let index = assets.firstIndex(where: { $0.localIdentifier == id }) {
                    assets[index] = fresh
                }
                NotificationCenter.default.post(name: .favoritesChanged, object: nil)
                toast(target ? "已收藏" : "已取消收藏")
            }
        }
    }

    private func deleteCurrent() {
        guard let a = currentAsset else { return }
        Task {
            let ok = await onMoveToTrash([a])
            if ok {
                withAnimation {
                    assets.remove(at: currentIndex)
                    if currentIndex >= assets.count { currentIndex = max(0, assets.count - 1) }
                }
                onPhotosChanged()
                if assets.isEmpty { dismiss() }
            } else {
                errorMessage = "删除失败，请检查照片访问权限"
            }
        }
    }

    /// 在系统照片 App 中打开（系统原生编辑器入口）
    /// 说明：iOS 没有公开 API 能直接跳到「某张照片的编辑界面」，
    /// 只能拉起照片 App 本身。这里按兼容性依次尝试两个 scheme：
    /// photos-redirect:// 兼容性最好，photos:// 在部分系统版本会被拒。
    /// 注意 open 不需要 Info.plist 白名单（只有 canOpenURL 需要），
    /// 所以这里不再用 canOpenURL 判断——之前正是它误判导致报「无法打开系统照片」。
    private func openInPhotos() {
        // 等菜单收起动画结束再跳转，否则 open 可能被 dismiss 过程吞掉
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            openPhotoApp(attempts: ["photos-redirect://", "photos://"])
        }
    }

    private func openPhotoApp(attempts: [String]) {
        guard let scheme = attempts.first, let url = URL(string: scheme) else {
            toast("无法打开系统照片")
            return
        }
        let rest = Array(attempts.dropFirst())
        UIApplication.shared.open(url, options: [:]) { ok in
            DispatchQueue.main.async {
                if ok {
                    toast("已打开照片 App，请找到这张照片继续编辑")
                } else {
                    openPhotoApp(attempts: rest)
                }
            }
        }
    }

    // 识别文字不再走这里的自建面板：
    // 大图本身用 VisionKit 的 ImageAnalysisInteraction（见文件末尾 ZoomablePhotoView），
    // 长按图片里的文字就是系统「实况文本」——蓝框选中 + 拷贝/全选/查询/翻译菜单。

    private func toast(_ text: String) {
        toastText = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { toastText = nil }
    }
}

/// 系统分享面板
struct ShareSheet: UIViewControllerRepresentable {
    let activityItems: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let vc = UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
        return vc
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

/// 分享面板里的一个「照片条目」。
/// 实现 `UIActivityItemSource` 的目的是补 LinkMetadata：
/// 系统照片 App 的分享面板头部会显示「已选择 1 张照片」+ 照片缩略图，
/// 第三方 App 只有提供 metadata 才能得到同样的头部（否则是一行文件名 + 通用图标）。
final class PhotoShareItem: NSObject, UIActivityItemSource {
    private let url: URL
    private let preview: UIImage

    init(url: URL) {
        self.url = url
        // LinkMetadata 的 imageProvider 必须是能提供图片的 provider，
        // 不能直接塞文件 URL（部分系统会因此显示空白头部）。
        if let image = UIImage(contentsOfFile: url.path) {
            preview = image
        } else {
            preview = UIImage(systemName: "photo")!
        }
    }

    func activityViewControllerPlaceholderItem(_ activityViewController: UIActivityViewController) -> Any {
        url
    }

    func activityViewController(_ activityViewController: UIActivityViewController,
                                itemForActivityType activityType: UIActivity.ActivityType?) -> Any? {
        url
    }

    func activityViewControllerLinkMetadata(_ activityViewController: UIActivityViewController) -> LPLinkMetadata? {
        let meta = LPLinkMetadata()
        meta.title = "1 张照片"
        meta.originalURL = url
        // 明确提供 UIImage 预览；分享条目本身仍是原文件 URL。
        meta.imageProvider = NSItemProvider(object: preview)
        return meta
    }
}

/// 把相册里的照片导出成临时文件，用于系统分享。
/// 只有拿到「真实照片文件」时，系统分享面板才会显示照片预览与完整的照片动作集。
enum ShareFileExporter {
    static func export(_ asset: PHAsset) -> URL? {
        let resources = PHAssetResource.assetResources(for: asset)
        // 优先取原始照片资源（编辑过的照片取全尺寸版本）
        let resource = resources.first(where: { $0.type == .fullSizePhoto })
            ?? resources.first(where: { $0.type == .photo })
            ?? resources.first
        guard let resource else { return nil }

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("TimeAlbumShare", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        // 用原始文件名，分享面板头部才不会显示成通用文档/App 图标
        let url = dir.appendingPathComponent(resource.originalFilename)
        try? FileManager.default.removeItem(at: url)

        let options = PHAssetResourceRequestOptions()
        options.isNetworkAccessAllowed = true

        let semaphore = DispatchSemaphore(value: 0)
        var success = false
        PHAssetResourceManager.default().writeData(for: resource, toFile: url, options: options) { error in
            success = (error == nil)
            semaphore.signal()
        }
        // 在后台队列调用；最多等 30 秒（iCloud 原图可能较慢）
        if semaphore.wait(timeout: .now() + 30) == .timedOut { return nil }
        return success ? url : nil
    }
}

/// 照片信息面板（对应系统照片底部的 ⓘ）
/// 结构照系统照片：上方照片 → 添加说明 → 信息卡片（日期 / 文件名 / 相机 / 镜头 / 尺寸）→ 添加位置
struct PhotoInfoSheet: View {
    let asset: PHAsset
    let placeName: String
    @Environment(\.dismiss) private var dismiss

    @State private var meta = PhotoMeta()
    @State private var note: String = ""

    private var dateLine: String {
        guard let d = asset.creationDate else { return "未记录日期" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy年M月d日 EEEE "
        let t = DateFormatter()
        t.locale = Locale(identifier: "zh_CN")
        t.timeStyle = .short
        return f.string(from: d) + t.string(from: d)
    }

    /// 镜头行：优先镜头型号，其次 EXIF 明细，都没有才显示「无镜头信息」
    private var lensLine: String {
        if !meta.lens.isEmpty { return meta.lens }
        if !meta.exifDetail.isEmpty { return meta.exifDetail }
        return "无镜头信息"
    }

    private var sizeLine: String {
        let mp = Double(asset.pixelWidth * asset.pixelHeight) / 1_000_000
        var parts: [String] = []
        if mp >= 0.95 { parts.append("\(Int(mp.rounded())) MP") }
        parts.append("\(asset.pixelWidth) × \(asset.pixelHeight)")
        if !meta.fileSize.isEmpty { parts.append(meta.fileSize) }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color(uiColor: .systemGroupedBackground).ignoresSafeArea()

            ScrollView {
                VStack(spacing: 0) {
                    // 顶部大图
                    PhotoInfoHeader(asset: asset)
                        .frame(height: 380)
                        .frame(maxWidth: .infinity)
                        .clipped()

                    VStack(spacing: 12) {
                        // 添加说明
                        TextField("添加说明", text: $note, axis: .vertical)
                            .font(.subheadline)
                            .lineLimit(1...4)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 13)
                            .background(Color(uiColor: .secondarySystemGroupedBackground),
                                        in: RoundedRectangle(cornerRadius: 14))

                        // 信息卡片
                        VStack(spacing: 0) {
                            infoRow {
                                HStack {
                                    Text(dateLine)
                                        .font(.subheadline)
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    Button("调整") { openInPhotos() }
                                        .font(.subheadline)
                                        .foregroundStyle(Color.accentColor)
                                }
                            }

                            divider

                            infoRow {
                                HStack(spacing: 6) {
                                    Image(systemName: "icloud")
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                    Text(meta.fileName.isEmpty ? "—" : meta.fileName)
                                        .font(.subheadline)
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Spacer()
                                }
                            }

                            divider

                            infoRow {
                                Text(meta.camera.isEmpty ? "无相机信息" : meta.camera)
                                    .font(.subheadline)
                                    .foregroundStyle(.primary)
                            }

                            divider

                            infoRow {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(lensLine)
                                        .font(.subheadline)
                                        .foregroundStyle(.primary)
                                    Text(sizeLine)
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .background(Color(uiColor: .secondarySystemGroupedBackground),
                                    in: RoundedRectangle(cornerRadius: 14))

                        // 添加位置
                        Button {
                            openInPhotos()
                        } label: {
                            HStack(spacing: 8) {
                                if placeName == "未记录位置" {
                                    Text("添加位置...")
                                        .font(.subheadline)
                                        .foregroundStyle(Color.accentColor)
                                } else {
                                    Image(systemName: "location.fill")
                                        .font(.footnote)
                                        .foregroundStyle(Color.accentColor)
                                    Text(placeName)
                                        .font(.subheadline)
                                        .foregroundStyle(Color.accentColor)
                                    Spacer()
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 13)
                            .background(Color(uiColor: .secondarySystemGroupedBackground),
                                        in: RoundedRectangle(cornerRadius: 14))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
                    .padding(.bottom, 40)
                }
            }
            .ignoresSafeArea(edges: .top)

            // 关闭按钮浮在照片上
            HStack {
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.primary)
                        .frame(width: 32, height: 32)
                        .liquidGlass(Circle(), interactive: true)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.top, 60)
        }
        .task(id: asset.localIdentifier) { loadMeta() }
    }

    private var divider: some View {
        Rectangle()
            .fill(Color(uiColor: .separator).opacity(0.45))
            .frame(height: 0.5)
            .padding(.leading, 14)
    }

    @ViewBuilder
    private func infoRow<C: View>(@ViewBuilder content: () -> C) -> some View {
        HStack {
            content()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
    }

    /// 「调整」/「添加位置」都只是把用户带到系统照片继续处理：
    /// iOS 没有开放「编辑某张照片的时间/位置」的接口
    private func openInPhotos() {
        // 不用 canOpenURL 预判：它对 photos:// 常常返回 false，
        // 上轮「在系统照片中编辑」报错就是这么来的
        guard let url = URL(string: "photos-redirect://") else { return }
        UIApplication.shared.open(url, options: [:]) { ok in
            if !ok, let fallback = URL(string: "photos://") {
                UIApplication.shared.open(fallback)
            }
        }
    }

    private func loadMeta() {
        var base = PhotoMeta()
        base.pixelWidth = asset.pixelWidth
        base.pixelHeight = asset.pixelHeight
        if let r = PHAssetResource.assetResources(for: asset).first {
            base.fileName = r.originalFilename
        }
        meta = base

        let opts = PHImageRequestOptions()
        opts.isNetworkAccessAllowed = true
        opts.deliveryMode = .highQualityFormat
        PHImageManager.default().requestImageDataAndOrientation(for: asset, options: opts) { data, _, _, _ in
            guard let data else { return }
            DispatchQueue.global(qos: .userInitiated).async {
                var parsed = base
                parsed.fileSize = ByteCountFormatter.string(
                    fromByteCount: Int64(data.count), countStyle: .file)

                // CGImageSource 返回 CFDictionary，桥成 [String: Any] 取值最稳
                if let src = CGImageSourceCreateWithData(data as CFData, nil),
                   let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any] {

                    if let exif = props[kCGImagePropertyExifDictionary as String] as? [String: Any] {
                        var parts: [String] = []
                        if let f = exif[kCGImagePropertyExifFNumber as String] as? Double {
                            parts.append("ƒ/\(String(format: "%.1f", f))")
                        }
                        if let e = exif[kCGImagePropertyExifExposureTime as String] as? Double, e > 0 {
                            parts.append(e < 1 ? "1/\(Int((1 / e).rounded())) s"
                                               : "\(String(format: "%.1f", e)) s")
                        }
                        if let iso = (exif[kCGImagePropertyExifISOSpeedRatings as String] as? [NSNumber])?.first {
                            parts.append("ISO \(iso.intValue)")
                        }
                        if let fl = exif[kCGImagePropertyExifFocalLength as String] as? Double {
                            parts.append("\(Int(fl.rounded())) mm")
                        }
                        parsed.exifDetail = parts.joined(separator: " · ")
                        if let lens = exif[kCGImagePropertyExifLensModel as String] as? String,
                           !lens.isEmpty {
                            parsed.lens = lens
                        }
                    }

                    if let tiff = props[kCGImagePropertyTIFFDictionary as String] as? [String: Any] {
                        // Make 通常是 "Apple"，Model 才是 "iPhone 15 Pro"
                        let make = tiff[kCGImagePropertyTIFFMake as String] as? String ?? ""
                        let model = tiff[kCGImagePropertyTIFFModel as String] as? String ?? ""
                        parsed.camera = model.isEmpty ? make : model
                        if !make.isEmpty, !model.isEmpty, !model.lowercased().contains(make.lowercased()) {
                            parsed.camera = "\(make) \(model)"
                        }
                    }
                }
                DispatchQueue.main.async { meta = parsed }
            }
        }
    }
}

/// 信息面板顶部的照片
struct PhotoInfoHeader: View {
    let asset: PHAsset
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Rectangle().fill(Color(uiColor: .tertiarySystemFill))
            }
        }
        .clipped()
        .task(id: asset.localIdentifier) {
            let opts = PHImageRequestOptions()
            opts.isNetworkAccessAllowed = true
            opts.deliveryMode = .highQualityFormat
            PHImageManager.default().requestImage(
                for: asset, targetSize: CGSize(width: 1200, height: 1200),
                contentMode: .aspectFill, options: opts
            ) { img, info in
                if let degraded = info?[PHImageResultIsDegradedKey] as? Bool, degraded { return }
                guard let img else { return }
                DispatchQueue.main.async { image = img }
            }
        }
    }
}

/// 信息面板要展示的元数据
struct PhotoMeta {
    var fileName: String = ""
    var pixelWidth: Int = 0
    var pixelHeight: Int = 0
    var fileSize: String = ""
    var camera: String = ""
    var lens: String = ""
    var exifDetail: String = ""
}

/// 缩略图胶片条单元
struct FilmThumb: View {
    let asset: PHAsset
    let isCurrent: Bool
    @State private var image: UIImage?
    var body: some View {
        Group {
            if let image { Image(uiImage: image).resizable().scaledToFill() }
            else { Rectangle().fill(Color.secondary.opacity(0.15)) }
        }
        .frame(width: isCurrent ? 46 : 38, height: isCurrent ? 46 : 38)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8)
            .stroke(isCurrent ? Color.accentColor : Color.clear, lineWidth: 2.5))
        .task(id: asset.localIdentifier) {
            let options = PHImageRequestOptions()
            options.deliveryMode = .fastFormat
            options.isNetworkAccessAllowed = true
            // 直接回调式加载：requestImage 可能多次回调（先低清后高清），
            // 用 withCheckedContinuation 会因重复 resume 崩溃
            PHImageManager.default().requestImage(
                for: asset, targetSize: CGSize(width: 160, height: 160),
                contentMode: .aspectFill, options: options
            ) { img, _ in
                guard let img else { return }
                DispatchQueue.main.async { image = img }
            }
        }
    }
}

/// 原生 UIPageViewController 分页器。
/// SwiftUI TabView 与 VisionKit 的手势竞争会导致滑动不跟手；原生分页由 UIScrollView 驱动，
/// 手指位置与页面位移一一对应，也能自然连续翻越日期分组。
struct PhotoPagerView: UIViewControllerRepresentable {
    let assets: [PHAsset]
    @Binding var currentIndex: Int
    /// 单击图片：切换沉浸模式（藏 / 显顶栏与工具栏）
    var onTap: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIViewController(context: Context) -> UIPageViewController {
        let page = UIPageViewController(
            transitionStyle: .scroll,
            navigationOrientation: .horizontal,
            options: nil
        )
        page.dataSource = context.coordinator
        page.delegate = context.coordinator
        // 沉浸模式下背景要变黑，翻页容器自己的白底必须先透明，否则照片上下会露出白条。
        // UIPageViewController 内部还套着一层 UIScrollView，它也是白的，得一起清掉
        page.view.backgroundColor = .clear
        Self.clearBackgrounds(in: page.view)
        let index = max(0, min(currentIndex, assets.count - 1))
        context.coordinator.displayedIndex = index
        if let controller = context.coordinator.controller(at: index, parent: self) {
            page.setViewControllers([controller], direction: .forward, animated: false)
        }
        return page
    }

    /// 把容器的白色底一层层清掉（UIPageViewController → UIScrollView → 子视图）
    static func clearBackgrounds(in view: UIView) {
        view.backgroundColor = .clear
        for sub in view.subviews {
            clearBackgrounds(in: sub)
        }
    }

    func updateUIViewController(_ page: UIPageViewController, context: Context) {
        // 内层 UIScrollView 是翻页时才创建的，make 阶段还没它，这里每次更新都再清一遍
        Self.clearBackgrounds(in: page.view)
        context.coordinator.controllers.values.forEach { Self.clearBackgrounds(in: $0.view) }
        let coordinator = context.coordinator
        coordinator.parent = self
        let ids = assets.map { $0.localIdentifier }
        if coordinator.assetIDs != ids {
            coordinator.assetIDs = ids
            coordinator.controllers.removeAll()
            let index = max(0, min(currentIndex, assets.count - 1))
            coordinator.displayedIndex = index
            if let controller = coordinator.controller(at: index, parent: self) {
                page.setViewControllers([controller], direction: .forward, animated: false)
            }
            return
        }
        guard currentIndex != coordinator.displayedIndex,
              let controller = coordinator.controller(at: currentIndex, parent: self) else { return }
        let direction: UIPageViewController.NavigationDirection =
            currentIndex >= coordinator.displayedIndex ? .forward : .reverse
        page.setViewControllers([controller], direction: direction, animated: true)
    }

    final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
        var parent: PhotoPagerView
        var assetIDs: [String] = []
        var controllers: [Int: UIViewController] = [:]
        var displayedIndex = 0

        init(parent: PhotoPagerView) {
            self.parent = parent
            super.init()
            assetIDs = parent.assets.map { $0.localIdentifier }
        }

        func controller(at index: Int, parent: PhotoPagerView) -> UIViewController? {
            guard parent.assets.indices.contains(index) else { return nil }
            if let cached = controllers[index] { return cached }
            let hosting = UIHostingController(
                rootView: PhotoPageView(asset: parent.assets[index], onTap: parent.onTap)
            )
            hosting.view.backgroundColor = .clear
            hosting.view.backgroundColor = .systemBackground
            hosting.view.tag = index
            controllers[index] = hosting
            return hosting
        }

        func pageViewController(_ pageViewController: UIPageViewController,
                                viewControllerBefore viewController: UIViewController) -> UIViewController? {
            controller(at: viewController.view.tag - 1, parent: parent)
        }

        func pageViewController(_ pageViewController: UIPageViewController,
                                viewControllerAfter viewController: UIViewController) -> UIViewController? {
            controller(at: viewController.view.tag + 1, parent: parent)
        }

        func pageViewController(_ pageViewController: UIPageViewController,
                                didFinishAnimating finished: Bool,
                                previousViewControllers: [UIViewController],
                                transitionCompleted completed: Bool) {
            guard completed, let current = pageViewController.viewControllers?.first else { return }
            displayedIndex = current.view.tag
            parent.currentIndex = displayedIndex
        }
    }
}

/// 大图内存缓存。
///
/// 转场第一帧和左右翻页都靠它：以前 push 之后才发 requestImage，
/// 缩放动画里看到的是一块白底加一个转圈，动画结束图才「啪」地出现，
/// 所以主观上就是「卡」。现在点开的瞬间先给缓存图（没有大图就给网格里
/// 已经解码好的缩略图）兜底，动画全程都有画面，清晰图随后无感替换。
enum LargeImageCache {
    static let shared: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        // 一张 2200px 的大图解码后约 19MB。3 张 + 64MB 上限，
        // 给「上一张 / 当前 / 下一张」留够余量，又不会把进程内存顶到被系统杀掉。
        cache.countLimit = 3
        cache.totalCostLimit = 64 * 1024 * 1024
        return cache
    }()

    /// 首帧：优先清晰大图，其次缩略图（保证绝不白屏）
    static func firstFrame(for asset: PHAsset) -> UIImage? {
        let key = asset.localIdentifier as NSString
        if let big = shared.object(forKey: key) { return big }
        return ThumbnailCache.shared.object(forKey: key)
    }

    static func cached(_ id: String) -> UIImage? {
        shared.object(forKey: id as NSString)
    }

    static func store(_ image: UIImage, for id: String) {
        let cost = Int(image.size.width * image.size.height * 4)
        shared.setObject(image, forKey: id as NSString, cost: cost)
    }

    /// 预热相邻照片。只读本地，不在后台偷偷下载 iCloud 原图跑流量。
    static func prefetch(_ assets: [PHAsset]) {
        for asset in assets {
            let key = asset.localIdentifier as NSString
            if shared.object(forKey: key) != nil { continue }
            let options = PHImageRequestOptions()
            options.isNetworkAccessAllowed = false
            options.deliveryMode = .opportunistic
            options.resizeMode = .fast
            PHImageManager.default().requestImage(
                for: asset, targetSize: CGSize(width: 2200, height: 2200),
                contentMode: .aspectFit, options: options
            ) { img, info in
                guard let img else { return }
                if let degraded = info?[PHImageResultIsDegradedKey] as? Bool, degraded { return }
                store(img, for: asset.localIdentifier)
            }
        }
    }
}

/// 分页中的一页：照片走原来的缩放 / 实况文本视图，视频走系统播放器。
/// @ViewBuilder 只能标注函数/计算属性，不能标注 struct；body 本身自带 ViewBuilder。
struct PhotoPageView: View {
    let asset: PHAsset
    var onTap: () -> Void = {}

    var body: some View {
        if asset.mediaType == .video {
            VideoPlayerContainer(asset: asset)
        } else {
            ZoomablePhotoView(asset: asset, onSingleTap: onTap)
        }
    }
}

/// 视频页：直接用系统 AVPlayerViewController，保留系统播放控件、投屏和音量手势。
struct VideoPlayerContainer: UIViewControllerRepresentable {
    let asset: PHAsset

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.videoGravity = .resizeAspect
        controller.showsPlaybackControls = true
        context.coordinator.load(asset, into: controller)
        return controller
    }

    func updateUIViewController(_ uiViewController: AVPlayerViewController, context: Context) {}

    static func dismantleUIViewController(_ uiViewController: AVPlayerViewController,
                                          coordinator: Coordinator) {
        coordinator.player?.pause()
        coordinator.player = nil
    }

    final class Coordinator {
        var player: AVPlayer?

        func load(_ asset: PHAsset, into controller: AVPlayerViewController) {
            let options = PHVideoRequestOptions()
            options.isNetworkAccessAllowed = true
            PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { [weak self] avAsset, _, _ in
                guard let avAsset else { return }
                DispatchQueue.main.async {
                    let player = AVPlayer(playerItem: AVPlayerItem(asset: avAsset))
                    self?.player = player
                    controller.player = player
                    player.play()
                }
            }
        }
    }
}

/// 大图：系统「实况文本」+ 捏合/双击缩放
///
/// 长按图片里的文字时，由 VisionKit 的 `ImageAnalysisInteraction` 接管：
/// 文字会被系统自己框成蓝色高亮，底下弹出「拷贝 / 全选 / 查询 / 翻译 ›」——
/// 这就是系统照片 App 的那一套，不是我们画的。之前是自建一个「识别到的文字」列表，
/// 交互完全不对。
struct ZoomablePhotoView: View {
    let asset: PHAsset
    var onSingleTap: () -> Void = {}
    @State private var image: UIImage?
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1

    init(asset: PHAsset, onSingleTap: @escaping () -> Void = {}) {
        self.asset = asset
        self.onSingleTap = onSingleTap
        // 同步取首帧：转场一开始就要有画面，不能先白屏再转圈
        _image = State(initialValue: LargeImageCache.firstFrame(for: asset))
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if let image {
                    LiveTextImageView(
                        image: image,
                        // 放大状态下关掉字框，避免字框不跟随 scaleEffect 而错位
                        interactionsEnabled: scale <= 1.01
                    )
                    .frame(width: geo.size.width, height: geo.size.height)
                    .scaleEffect(scale)
                } else {
                    ProgressView()
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .simultaneousGesture(
                MagnificationGesture()
                    .onChanged { v in scale = min(6, max(0.7, lastScale * v)) }
                    .onEnded { _ in
                        lastScale = min(6, max(1, scale))
                        withAnimation(.interactiveSpring(response: 0.3, dampingFraction: 0.85)) {
                            scale = lastScale
                        }
                    }
            )
            // 双击放大；单击（未放大时）交给外层切换沉浸模式。
            // 双击写在前面，单击才不会被双击吃掉
            .onTapGesture(count: 2) {
                withAnimation(.interactiveSpring(response: 0.3, dampingFraction: 0.85)) {
                    scale = scale > 1 ? 1 : 2.5
                }
                lastScale = scale
            }
            .onTapGesture(count: 1) {
                // 放大状态点一下先缩回原尺寸，再点才藏工具栏
                if scale > 1.01 {
                    withAnimation(.interactiveSpring(response: 0.3, dampingFraction: 0.85)) {
                        scale = 1
                    }
                    lastScale = 1
                } else {
                    onSingleTap()
                }
            }
        }
        .task(id: asset.localIdentifier) {
            // 缓存里已经有高清版就直接用，省掉一次解码
            if let cached = LargeImageCache.cached(asset.localIdentifier), cached.size.width >= 1200 {
                image = cached
                return
            }
            let options = PHImageRequestOptions()
            options.isNetworkAccessAllowed = true
            options.deliveryMode = .highQualityFormat
            options.resizeMode = .fast
            // 大图不必取原始全尺寸：iPhone 17 Pro 屏宽才 1206px，
            // 2200px 已经能撑到放大 2 倍看细节，比 2600px 少 30% 解码内存。
            let target = CGSize(width: 2200, height: 2200)
            PHImageManager.default().requestImage(
                for: asset, targetSize: target,
                contentMode: .aspectFit, options: options
            ) { img, info in
                guard let img else { return }
                let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                // 低清先到就先上屏，清晰版到了再替换 —— 不要死等高清那一帧
                if !degraded { LargeImageCache.store(img, for: asset.localIdentifier) }
                DispatchQueue.main.async { image = img }
            }
        }
    }
}

/// 把 UIImage 交给 VisionKit 的实况文本交互。
///
/// iOS 上使用 `ImageAnalysisInteraction`（iOS 16+），通过
/// `imageView.addInteraction(_:)` 挂到图片上；`ImageAnalysisOverlayView`
/// 是 macOS 13+ 的对应类，iOS SDK 里不存在，不能混用。
/// 设置 `analysis` 之后，长按图片里的文字会出现系统的蓝色选中框与
/// 「拷贝 / 全选 / 查询 / 翻译」菜单，并支持拖选、点按选词。
final class LiveTextContainer: UIView {
    private let imageView = UIImageView()
    private let interaction = ImageAnalysisInteraction()
    private var analyzedImage: ObjectIdentifier?
    private var task: Task<Void, Never>?
    private var analysisWorkItem: DispatchWorkItem?

    override init(frame: CGRect) {
        super.init(frame: frame)
        clipsToBounds = true

        imageView.contentMode = .scaleAspectFit
        imageView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(imageView)

        interaction.preferredInteractionTypes = .automatic
        imageView.addInteraction(interaction)

        NSLayoutConstraint.activate([
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: trailingAnchor),
            imageView.topAnchor.constraint(equalTo: topAnchor),
            imageView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setImage(_ image: UIImage, interactionsEnabled: Bool) {
        imageView.isUserInteractionEnabled = interactionsEnabled
        interaction.preferredInteractionTypes = interactionsEnabled ? .automatic : []

        guard interactionsEnabled else {
            // 缩放/翻页时不分析；恢复 1 倍后按需重新启动。
            if analyzedImage != nil {
                analyzedImage = nil
                cancelAnalysis()
            }
            imageView.image = image
            return
        }

        let id = ObjectIdentifier(image)
        guard analyzedImage != id else { return }
        analyzedImage = id

        imageView.image = image
        interaction.analysis = nil
        task?.cancel()
        analysisWorkItem?.cancel()

        // 不在出现图片的当帧启动识别：翻照片时连续全分辨率 OCR 会明显发热。
        // 停留 450ms 后才分析；期间退出页面/换图会取消尚未开始的任务。
        let work = DispatchWorkItem { [weak self] in
            guard let self, let cg = self.downsampledCGImage(from: image) else { return }
            self.task = Task { @MainActor [weak self] in
                let configuration = ImageAnalyzer.Configuration([.text])
                let analyzer = ImageAnalyzer()
                guard let result = try? await analyzer.analyze(
                    cg, orientation: .up, configuration: configuration
                ) else { return }
                guard !Task.isCancelled, let self else { return }
                self.interaction.analysis = result
            }
        }
        analysisWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work)
    }

    /// 识别只需要文字可读，不需要 2600px 原图。长边限制到 1400px，
    /// 避免 VisionKit 为大图分配多块中间缓冲区。
    private func downsampledCGImage(from image: UIImage) -> CGImage? {
        guard let cg = image.cgImage else { return nil }
        let longest = max(cg.width, cg.height)
        guard longest > 1400 else { return cg }
        let scale = 1400.0 / Double(longest)
        let size = CGSize(width: CGFloat(cg.width) * scale, height: CGFloat(cg.height) * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            image.draw(in: CGRect(origin: .zero, size: size))
        }.cgImage
    }

    func cancelAnalysis() {
        analysisWorkItem?.cancel()
        analysisWorkItem = nil
        task?.cancel()
        task = nil
        interaction.analysis = nil
    }
}

struct LiveTextImageView: UIViewRepresentable {
    let image: UIImage
    var interactionsEnabled: Bool = true

    func makeUIView(context: Context) -> LiveTextContainer {
        LiveTextContainer()
    }

    func updateUIView(_ uiView: LiveTextContainer, context: Context) {
        uiView.setImage(image, interactionsEnabled: interactionsEnabled)
    }

    static func dismantleUIView(_ uiView: LiveTextContainer, coordinator: ()) {
        uiView.cancelAnalysis()
    }
}

// MARK: - 收藏持久化

/// 收藏列表持久化。
/// 说明：@AppStorage 仅支持 Bool/Int/Double/String/URL/Data 及 RawRepresentable，
/// 直接存 [String] 或 Set<String> 会编译失败，所以这里用 UserDefaults 手动读写。
enum FavoritesStore {
    private static let key = "favoritePhotos"

    static func load() -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
    }

    static func save(_ ids: Set<String>) {
        UserDefaults.standard.set(Array(ids), forKey: key)
    }
}
