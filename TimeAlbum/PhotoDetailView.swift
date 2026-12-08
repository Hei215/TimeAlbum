import SwiftUI
import Photos

/// 大图查看器：左右滑动翻页，双击/捏合缩放，底部可分享/删除
struct PhotoDetailView: View {
    @State private var assets: [PHAsset]
    @State private var currentIndex: Int
    @State private var showShare = false
    @State private var shareItems: [Any] = []
    @State private var showDeleteConfirm = false
    @State private var errorMessage: String?
    let onPhotosChanged: () -> Void
    @Environment(\.dismiss) private var dismiss

    init(assets: [PHAsset], startIndex: Int, onPhotosChanged: @escaping () -> Void) {
        _assets = State(initialValue: assets)
        _currentIndex = State(initialValue: startIndex)
        self.onPhotosChanged = onPhotosChanged
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if assets.isEmpty {
                VStack(spacing: 16) {
                    Image(systemName: "photo.stack")
                        .font(.system(size: 50))
                        .foregroundStyle(.gray)
                    Text("没有照片了")
                        .foregroundStyle(.white)
                }
            } else {
                TabView(selection: $currentIndex) {
                    ForEach(Array(assets.enumerated()), id: \.offset) { index, asset in
                        ZoomablePhotoView(asset: asset)
                            .tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .automatic))

                VStack {
                    HStack {
                        Button { dismiss() } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.title)
                                .foregroundStyle(.white.opacity(0.85))
                        }
                        Spacer()
                        Text("\(currentIndex + 1) / \(assets.count)")
                            .foregroundStyle(.white)
                            .font(.subheadline)
                        Spacer()
                        Image(systemName: "xmark.circle.fill").opacity(0)
                    }
                    .padding()

                    Spacer()

                    // 底部工具栏：分享 / 删除
                    HStack(spacing: 64) {
                        Button { shareCurrent() } label: {
                            VStack(spacing: 5) {
                                Image(systemName: "square.and.arrow.up")
                                    .font(.title2)
                                Text("分享").font(.caption)
                            }
                        }
                        Button { showDeleteConfirm = true } label: {
                            VStack(spacing: 5) {
                                Image(systemName: "trash")
                                    .font(.title2)
                                Text("删除").font(.caption)
                            }
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(.bottom, 28)
                }
            }
        }
        .sheet(isPresented: $showShare) {
            ShareSheet(activityItems: shareItems)
        }
        .confirmationDialog("删除这张照片？", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
            Button("删除照片", role: .destructive) { deleteCurrent() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("照片会移到「最近删除」，30 天后才会彻底删除。")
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

    /// 加载当前高清图并弹出系统分享面板
    private func shareCurrent() {
        guard currentIndex < assets.count else { return }
        let asset = assets[currentIndex]
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .highQualityFormat
        PHImageManager.default().requestImage(
            for: asset, targetSize: PHImageManagerMaximumSize,
            contentMode: .aspectFit, options: options
        ) { img, _ in
            DispatchQueue.main.async {
                guard let img else {
                    errorMessage = "无法读取这张照片"
                    return
                }
                shareItems = [img]
                showShare = true
            }
        }
    }

    /// 删除当前照片：本地立即移除，后台刷新列表
    private func deleteCurrent() {
        guard currentIndex < assets.count else { return }
        let asset = assets[currentIndex]
        PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.deleteAssets([asset] as NSArray)
        } completionHandler: { success, error in
            DispatchQueue.main.async {
                guard success else {
                    errorMessage = error?.localizedDescription ?? "删除失败，请检查照片访问权限"
                    return
                }
                withAnimation {
                    assets.remove(at: currentIndex)
                    if currentIndex >= assets.count {
                        currentIndex = max(0, assets.count - 1)
                    }
                }
                onPhotosChanged()
                if assets.isEmpty { dismiss() }
            }
        }
    }
}

/// 系统分享面板（UIKit 桥接）
struct ShareSheet: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

/// 支持捏合缩放的单个大图
struct ZoomablePhotoView: View {
    let asset: PHAsset
    @State private var image: UIImage?
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1

    var body: some View {
        Group {
            if let image = image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(scale)
                    .gesture(
                        MagnificationGesture()
                            .onChanged { value in
                                scale = lastScale * value
                            }
                            .onEnded { _ in
                                lastScale = max(1, min(scale, 5))
                                withAnimation { scale = lastScale }
                            }
                    )
                    .onTapGesture(count: 2) {
                        withAnimation {
                            scale = scale > 1 ? 1 : 2.5
                            lastScale = scale
                        }
                    }
            } else {
                ProgressView().tint(.white)
            }
        }
        .task(id: asset.localIdentifier) {
            let options = PHImageRequestOptions()
            options.isNetworkAccessAllowed = true
            options.deliveryMode = .highQualityFormat
            _ = await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                PHImageManager.default().requestImage(
                    for: asset, targetSize: PHImageManagerMaximumSize,
                    contentMode: .aspectFit, options: options
                ) { img, _ in
                    if let img { image = img }
                    cont.resume()
                }
            }
        }
    }
}
