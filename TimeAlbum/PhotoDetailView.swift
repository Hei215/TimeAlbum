import SwiftUI
import UIKit
import Photos
import Vision
import CoreLocation

/// 大图查看器（iOS 27 液态玻璃简约风）
/// 顶部：圆形返回 + 胶囊地点/日期 + 圆形更多
/// 底部：圆形分享 + 胶囊三按钮（收藏/OCR/编辑）+ 圆形删除
/// 支持：从缩略图原生缩放转场进入/退出、左右翻页、双击/捏合缩放、长按识别文字、编辑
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
    @State private var ocrTexts: [String] = []
    @State private var showOcr = false
    /// 反地理编码得到的地名（对应截图里顶部胶囊的第一行）
    @State private var placeName: String = "未记录位置"

    // 收藏列表：@AppStorage 不支持 [String]/Set，改用 UserDefaults 手动持久化
    @State private var favoriteIDs: Set<String> = []
    let onPhotosChanged: () -> Void
    let onMoveToTrash: ([PHAsset]) async -> Bool
    @Environment(\.dismiss) private var dismiss

    init(assets: [PHAsset], startIndex: Int,
         transitionID: String, namespace: Namespace.ID,
         onPhotosChanged: @escaping () -> Void,
         onMoveToTrash: @escaping ([PHAsset]) async -> Bool) {
        _assets = State(initialValue: assets)
        _currentIndex = State(initialValue: startIndex)
        _zoomSourceID = State(initialValue: transitionID)
        self.namespace = namespace
        self.onPhotosChanged = onPhotosChanged
        self.onMoveToTrash = onMoveToTrash
    }

    var body: some View {
        ZStack {
            Color.white.ignoresSafeArea()

            if assets.isEmpty {
                VStack(spacing: 16) {
                    Image(systemName: "photo.stack").font(.system(size: 50)).foregroundStyle(.secondary)
                    Text("没有照片了").foregroundStyle(.secondary)
                }
            } else {
                VStack(spacing: 0) {
                    // 顶部
                    HStack(spacing: 12) {
                        roundButton(system: "chevron.left") { dismiss() }
                        VStack(spacing: 2) {
                            Text(locationTitle).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                            Text(dateSubtitle).font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .padding(.horizontal, 12)
                        .liquidGlass(Capsule(), interactive: true)
                        Menu {
                            Button("分享") { shareCurrent() }
                            Button("在系统照片中编辑") { openInPhotos() }
                            Button("删除", role: .destructive) { showDeleteConfirm = true }
                        } label: {
                            roundButton(system: "ellipsis") {}
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)

                    // 大图（翻页 + 缩放 + 长按识别）
                    TabView(selection: $currentIndex) {
                        ForEach(Array(assets.enumerated()), id: \.offset) { index, asset in
                            ZoomablePhotoView(asset: asset, onLongPress: {
                                recognizeText(in: asset)
                            })
                            .tag(index)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    .frame(maxHeight: .infinity)

                    // 缩略图胶片条
                    GeometryReader { geo in
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 5) {
                                ForEach(Array(assets.enumerated()), id: \.offset) { index, asset in
                                    FilmThumb(asset: asset, isCurrent: index == currentIndex)
                                        .onTapGesture { withAnimation { currentIndex = index } }
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                        .frame(width: geo.size.width)
                    }
                    .frame(height: 52)

                    // 底部工具栏
                    HStack(spacing: 16) {
                        roundButton(system: "square.and.arrow.up") { shareCurrent() }
                        HStack(spacing: 4) {
                            pillButton(system: isFavorite ? "heart.fill" : "heart",
                                       tint: isFavorite ? .orange : .primary) { toggleFavorite() }
                            pillButton(system: "info.circle") {
                                if let a = currentAsset { recognizeText(in: a) }
                            }
                            pillButton(system: "slider.horizontal.3") { showEditor = true }
                        }
                        .padding(.horizontal, 6)
                        .liquidGlass(Capsule(), interactive: true)
                        roundButton(system: "trash", tint: .red) { showDeleteConfirm = true }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .padding(.bottom, 12)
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
        // 必须挂在页面根视图上，挂到内部子视图（如 TabView）系统不会识别
        .navigationTransition(.zoom(sourceID: zoomSourceID, in: namespace))
        // 翻页后把转场目标切到当前这张，退出时缩回当前缩略图而非最初点的那张
        .onChange(of: currentIndex) { _, newValue in
            guard newValue >= 0, newValue < assets.count else { return }
            zoomSourceID = assets[newValue].localIdentifier
            updatePlaceName()
        }
        // 页面自带顶部栏，隐藏系统导航栏避免双层
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            favoriteIDs = FavoritesStore.load()
            updatePlaceName()
        }
        .sheet(isPresented: $showShare) { ShareSheet(activityItems: shareItems) }
        .fullScreenCover(isPresented: $showEditor) {
            if let asset = currentAsset {
                PhotoEditorView(asset: asset) { edited in
                    saveImageToPhotos(edited)
                }
            }
        }
        .sheet(isPresented: $showOcr) {
            OcrResultView(texts: ocrTexts)
                .presentationDetents([.medium, .large])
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

    private var isFavorite: Bool {
        guard let a = currentAsset else { return false }
        return favoriteIDs.contains(a.localIdentifier)
    }

    private var locationTitle: String {
        placeName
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
        guard let loc = currentAsset?.location else {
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

    private func roundButton(system: String, tint: Color = .primary,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: system).font(.system(size: 17, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 44, height: 44)
                .liquidGlass(Circle(), interactive: true)
        }
        .buttonStyle(.plain)
    }

    private func pillButton(system: String, tint: Color = .primary,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: system).font(.system(size: 19))
                .foregroundStyle(tint)
                .frame(width: 48, height: 40)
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
        requestFullImage(a) { img in
            guard let img else { errorMessage = "无法读取这张照片"; return }
            shareItems = [img]; showShare = true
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

    private func toggleFavorite() {
        guard let a = currentAsset else { return }
        let id = a.localIdentifier
        if favoriteIDs.contains(id) {
            favoriteIDs.remove(id); toast("已取消收藏")
        } else {
            favoriteIDs.insert(id); toast("已收藏")
        }
        FavoritesStore.save(favoriteIDs)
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
    private func openInPhotos() {
        guard let url = URL(string: "photos://") else { return }
        if UIApplication.shared.canOpenURL(url) {
            UIApplication.shared.open(url)
        } else {
            toast("无法打开系统照片")
        }
    }

    // MARK: - 长按识别文字（Vision OCR）
    private func recognizeText(in asset: PHAsset) {
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.isNetworkAccessAllowed = true
        options.resizeMode = .fast
        // 缩到长边 2200 足够 OCR，避免全分辨率解码卡顿
        PHImageManager.default().requestImage(
            for: asset, targetSize: CGSize(width: 2200, height: 2200),
            contentMode: .aspectFit, options: options
        ) { img, info in
            if let degraded = info?[PHImageResultIsDegradedKey] as? Bool, degraded { return }
            guard let cg = img?.cgImage else {
                DispatchQueue.main.async {
                    ocrTexts = []
                    showOcr = true
                }
                return
            }
            // OCR 是重计算，必须放后台队列，避免阻塞主线程
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.recognitionLanguages = ["zh-Hans", "en-US"]
                request.usesLanguageCorrection = true
                let handler = VNImageRequestHandler(cgImage: cg, options: [:])
                try? handler.perform([request])
                let texts = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
                DispatchQueue.main.async {
                    ocrTexts = texts
                    showOcr = true
                }
            }
        }
    }

    private func toast(_ text: String) {
        toastText = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { toastText = nil }
    }
}

/// 系统分享面板
struct ShareSheet: UIViewControllerRepresentable {
    let activityItems: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }
    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

/// OCR 结果面板
struct OcrResultView: View {
    let texts: [String]
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                if texts.isEmpty {
                    Text("这张照片里没有识别到文字").foregroundStyle(.secondary)
                } else {
                    Section("识别到的文字") {
                        ForEach(texts, id: \.self) { t in
                            HStack {
                                Text(t)
                                Spacer()
                                Button("复制") { UIPasteboard.general.string = t }
                            }
                        }
                    }
                }
            }
            .navigationTitle("识别文字")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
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

/// 支持捏合缩放 + 长按的大图
struct ZoomablePhotoView: View {
    let asset: PHAsset
    let onLongPress: () -> Void
    @State private var image: UIImage?
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable().scaledToFit()
                    .scaleEffect(scale)
                    .gesture(
                        MagnificationGesture()
                            .onChanged { scale = lastScale * $0 }
                            .onEnded { _ in
                                lastScale = max(1, min(scale, 5))
                                withAnimation { scale = lastScale }
                            }
                    )
                    .onTapGesture(count: 2) {
                        withAnimation { scale = scale > 1 ? 1 : 2.5; lastScale = scale }
                    }
                    .onLongPressGesture(minimumDuration: 0.5, perform: onLongPress)
            } else {
                ProgressView()
            }
        }
        .task(id: asset.localIdentifier) {
            let options = PHImageRequestOptions()
            options.isNetworkAccessAllowed = true
            options.deliveryMode = .highQualityFormat
            options.resizeMode = .fast
            // 大图不必取原始全尺寸：按屏幕 3 倍采样足够清晰，且不会撑爆内存
            let target = CGSize(width: 2600, height: 2600)
            PHImageManager.default().requestImage(
                for: asset, targetSize: target,
                contentMode: .aspectFit, options: options
            ) { img, info in
                if let degraded = info?[PHImageResultIsDegradedKey] as? Bool, degraded { return }
                guard let img else { return }
                DispatchQueue.main.async { image = img }
            }
        }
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
