import SwiftUI
import Photos

/// 回收站：最近删除的照片，可恢复 / 彻底删除 / 清空
/// 作为 tab 内容嵌入，不再自带 NavigationStack / 完成按钮
struct TrashView: View {
    @ObservedObject var photoManager: PhotoManager
    @State private var showClearConfirm = false
    @State private var errorMessage: String?
    @State private var previewAsset: PHAsset?

    var body: some View {
        Group {
            if photoManager.trashedPhotos.isEmpty {
                VStack(spacing: 14) {
                    Image(systemName: "trash").font(.system(size: 52)).foregroundStyle(.secondary)
                    Text("最近删除是空的").font(.title3.weight(.semibold))
                    Text("删除的照片会保留 30 天，期间可在这里恢复。")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center).padding(.horizontal, 40)
                }
            } else {
                VStack(spacing: 0) {
                    // 顶部说明 + 清空（内联，非工具栏）
                    HStack {
                        Text("照片保留 30 天，之后自动清除")
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("清空") { showClearConfirm = true }
                            .font(.subheadline).foregroundStyle(.red)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)

                    List {
                        ForEach(photoManager.trashedPhotos) { item in
                            trashRow(item)
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
        }
        .padding(.bottom, 90) // 给底部液态玻璃标签栏留空间
        .confirmationDialog("清空最近删除？", isPresented: $showClearConfirm, titleVisibility: .visible) {
            Button("清空全部", role: .destructive) {
                Task {
                    let ok = await photoManager.emptyTrash()
                    if !ok { errorMessage = "清空失败" }
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("所有照片将被彻底删除，无法恢复。")
        }
        .alert("操作失败", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .fullScreenCover(item: $previewAsset) { asset in
            TrashPreviewView(asset: asset, onClose: { previewAsset = nil })
        }
    }

    private func trashRow(_ item: TrashedPhoto) -> some View {
        HStack(spacing: 12) {
            Button {
                previewAsset = item.asset
            } label: {
                TrashThumbView(asset: item.asset)
                    .frame(width: 56, height: 56)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("照片").font(.subheadline.weight(.medium))
                Text("删除于 \(formatDate(item.deletedAt))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button {
                Task {
                    let ok = await photoManager.restoreFromTrash(item)
                    if !ok { errorMessage = "恢复失败" }
                }
            } label: {
                Text("恢复").font(.subheadline).foregroundStyle(.blue)
            }
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 4)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                Task {
                    let ok = await photoManager.deletePermanently(item)
                    if !ok { errorMessage = "删除失败" }
                }
            } label: {
                Label("彻底删除", systemImage: "trash.fill")
            }
        }
    }

    private func formatDate(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日 HH:mm"
        return f.string(from: date)
    }
}

/// 回收站照片大图预览
struct TrashPreviewView: View {
    let asset: PHAsset
    let onClose: () -> Void

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                TrashFullImageView(asset: asset)
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { onClose() }
                }
            }
        }
    }
}

/// 回收站大图（高质量加载）
struct TrashFullImageView: View {
    let asset: PHAsset
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image = image {
                Image(uiImage: image).resizable().scaledToFit()
            } else {
                ProgressView().tint(.white)
            }
        }
        .task {
            let options = PHImageRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.isNetworkAccessAllowed = true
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

/// 回收站缩略图
struct TrashThumbView: View {
    let asset: PHAsset
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image = image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Rectangle().fill(Color.gray.opacity(0.25))
            }
        }
        .task(id: asset.localIdentifier) {
            let options = PHImageRequestOptions()
            options.deliveryMode = .opportunistic
            options.resizeMode = .fast
            _ = await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                PHImageManager.default().requestImage(
                    for: asset, targetSize: CGSize(width: 112, height: 112),
                    contentMode: .aspectFill, options: options
                ) { img, _ in
                    if let img { image = img }
                    cont.resume()
                }
            }
        }
    }
}
