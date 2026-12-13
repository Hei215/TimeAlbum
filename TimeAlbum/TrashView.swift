import SwiftUI
import Photos

/// 回收站：最近删除的照片，可恢复 / 彻底删除 / 清空
/// 布局从「3 列方块网格」改成「一行一条」的横排列表，并支持长按多选批量恢复 / 彻底删除
struct TrashView: View {
    @ObservedObject var photoManager: PhotoManager
    @State private var errorMessage: String?
    @State private var previewAsset: IdentifiableAsset?
    /// 单条「删除」用：先弹系统确认，再彻底删这一张
    @State private var pendingDeleteItem: TrashedPhoto?

    // 多选
    @State private var selectMode = false
    @State private var selectedIDs: Set<String> = []
    // 每行的体积文案：读 fileSize 是同步 PhotoKit 调用，不能在 body 里每帧算
    @State private var sizeTexts: [String: String] = [:]

    var body: some View {
        Group {
            if photoManager.trashedPhotos.isEmpty {
                emptyState
            } else {
                content
            }
        }
        .navigationTitle(selectMode ? "已选 \(selectedIDs.count) 项" : "最近删除")
        .navigationBarTitleDisplayMode(.inline)
        // 多选时把底部「相册 / 相簿 / 回收站」收掉，位置让给恢复 / 删除
        .toolbar(selectMode ? .hidden : .visible, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                if selectMode {
                    Button("取消") { exitSelectMode() }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                if selectMode {
                    Button(allSelected ? "取消全选" : "全选") { toggleSelectAll() }
                } else if !photoManager.trashedPhotos.isEmpty {
                    // 不再直接「清空」：清空是批量彻底删除，风险太大。
                    // 右上角只负责进多选，选完再决定恢复还是彻底删除
                    Button("多选") { enterSelectMode() }
                }
            }
        }
        .overlay(alignment: .bottom) {
            if selectMode {
                actionBar
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.24), value: selectMode)
        // 单张彻底删除：系统 alert（居中弹窗，自带弹簧转场）
        .alert("彻底删除这一张？", isPresented: Binding(
            get: { pendingDeleteItem != nil },
            set: { if !$0 { pendingDeleteItem = nil } }
        )) {
            Button("彻底删除", role: .destructive) {
                if let item = pendingDeleteItem {
                    pendingDeleteItem = nil
                    Task {
                        let ok = await photoManager.deletePermanently(item)
                        if !ok { errorMessage = "删除失败" }
                    }
                }
            }
            Button("取消", role: .cancel) { pendingDeleteItem = nil }
        } message: {
            Text("删除后无法恢复。")
        }
        .alert("彻底删除这 \(selectedIDs.count) 项？", isPresented: $showBatchDeleteConfirm) {
            Button("彻底删除", role: .destructive) { deleteSelected() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("删除后无法恢复。")
        }
        .alert("操作失败", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("好", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .fullScreenCover(item: $previewAsset) { wrapper in
            TrashPreviewView(
                asset: wrapper.asset,
                onClose: { previewAsset = nil },
                onRestore: { restoreAll(wrapper.asset) },
                onDelete: { deleteAll(wrapper.asset) }
            )
        }
        .onChange(of: photoManager.trashedPhotos.count) { _, _ in
            // 批量操作后清掉已经不存在的选中项，避免「已选 3 项」但只剩 1 张
            let alive = Set(photoManager.trashedPhotos.map(\.id))
            selectedIDs = selectedIDs.intersection(alive)
            if photoManager.trashedPhotos.isEmpty { exitSelectMode() }
        }
        .taBackdrop()
    }

    @State private var showBatchDeleteConfirm = false

    // MARK: - 空状态

    private var emptyState: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(Color.secondary.opacity(0.10))
                    .frame(width: 96, height: 96)
                Image(systemName: "trash.slash")
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(.secondary)
            }
            Text("最近删除是空的")
                .font(.title3.weight(.semibold))
            Text("删除的照片会保留 30 天，期间可以在这里恢复。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 48)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 列表

    private var content: some View {
        ScrollView {
            LazyVStack(spacing: 10) {
                headerCard

                ForEach(photoManager.trashedPhotos) { item in
                    row(item)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)
            .padding(.bottom, 110)
        }
    }

    /// 顶部说明卡：剩余张数 + 保留规则
    private var headerCard: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(Color.red.opacity(0.12))
                    .frame(width: 38, height: 38)
                Image(systemName: "trash")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.red)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text("\(photoManager.trashedPhotos.count) 张待清理")
                    .font(.subheadline.weight(.semibold))
                Text("删除后保留 30 天，之后自动清除")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlass(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.bottom, 4)
    }

    // MARK: - 一行一条

    private func row(_ item: TrashedPhoto) -> some View {
        let isSelected = selectedIDs.contains(item.id)
        let days = daysLeft(item.deletedAt)

        return HStack(spacing: 12) {
            TrashThumbView(asset: item.asset)
                .frame(width: 58, height: 58)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                Text(item.asset.mediaType == .video ? "视频" : "照片")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)

                Text("删除于 \(deletedDateText(item.deletedAt)) · \(sizeTexts[item.id] ?? "…")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            Text(daysLeftText(item.deletedAt))
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(days <= 3 ? .red : .secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    Capsule().fill(days <= 3 ? Color.red.opacity(0.12) : Color.secondary.opacity(0.12))
                )

            if selectMode {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20))
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary.opacity(0.5))
                    .padding(.leading, 2)
            } else {
                // 单条删除：不用进多选，直接在这一行处理
                Button {
                    pendingDeleteItem = item
                } label: {
                    Text("删除")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.red)
                        .padding(.horizontal, 10)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.10) : Color.secondary.opacity(0.07))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(isSelected ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.05), lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onTapGesture {
            if selectMode {
                toggleSelection(item)
            } else {
                previewAsset = IdentifiableAsset(item.asset)
            }
        }
        .onLongPressGesture(minimumDuration: 0.35, maximumDistance: 16) {
            if !selectMode {
                withAnimation(.snappy(duration: 0.2)) { selectMode = true }
                selectedIDs.insert(item.id)
            }
        }
        .contextMenu {
            Button {
                Task {
                    let ok = await photoManager.restoreFromTrash(item)
                    if !ok { errorMessage = "恢复失败" }
                }
            } label: {
                Label("恢复", systemImage: "arrow.uturn.backward")
            }
            Button(role: .destructive) {
                Task {
                    let ok = await photoManager.deletePermanently(item)
                    if !ok { errorMessage = "删除失败" }
                }
            } label: {
                Label("彻底删除", systemImage: "trash.fill")
            }
        }
        .animation(.snappy(duration: 0.2), value: isSelected)
        .task(id: item.id) {
            guard sizeTexts[item.id] == nil else { return }
            let bytes = await PhotoSizeCache.shared.size(
                key: "trash-\(item.id)",
                assets: [item.asset]
            )
            sizeTexts[item.id] = bytes > 0
                ? ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
                : "—"
        }
    }

    // MARK: - 多选操作条

    private var actionBar: some View {
        HStack(spacing: 0) {
            // 左：恢复（蓝）
            Button { restoreSelected() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.uturn.backward").font(.system(size: 17, weight: .medium))
                    Text("恢复").font(.system(size: 15, weight: .medium))
                }
                .foregroundStyle(selectedIDs.isEmpty ? Color.secondary : Color.blue)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(selectedIDs.isEmpty)

            // 中：已选 N 项
            Text("已选 \(selectedIDs.count) 项")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()

            // 右：彻底删除（红）
            Button { showBatchDeleteConfirm = true } label: {
                HStack(spacing: 6) {
                    Image(systemName: "trash.fill").font(.system(size: 16, weight: .medium))
                    Text("彻底删除").font(.system(size: 15, weight: .medium))
                }
                .foregroundStyle(selectedIDs.isEmpty ? Color.secondary : Color.red)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(selectedIDs.isEmpty)
        }
        .frame(height: 66)
        .padding(.horizontal, 10)
        .liquidGlass(Capsule(), interactive: true)
    }

    private func enterSelectMode() {
        withAnimation(.snappy(duration: 0.2)) { selectMode = true }
        selectedIDs.removeAll()
    }

    // MARK: - 多选逻辑

    private var allSelected: Bool {
        !photoManager.trashedPhotos.isEmpty && selectedIDs.count == photoManager.trashedPhotos.count
    }

    private func toggleSelection(_ item: TrashedPhoto) {
        if selectedIDs.contains(item.id) {
            selectedIDs.remove(item.id)
        } else {
            selectedIDs.insert(item.id)
        }
    }

    private func toggleSelectAll() {
        if allSelected {
            selectedIDs.removeAll()
        } else {
            selectedIDs = Set(photoManager.trashedPhotos.map(\.id))
        }
    }

    private func exitSelectMode() {
        withAnimation(.snappy(duration: 0.2)) {
            selectMode = false
            selectedIDs.removeAll()
        }
    }

    private func restoreSelected() {
        let items = photoManager.trashedPhotos.filter { selectedIDs.contains($0.id) }
        guard !items.isEmpty else { return }
        Task {
            var failed = 0
            for item in items {
                let ok = await photoManager.restoreFromTrash(item)
                if !ok { failed += 1 }
            }
            exitSelectMode()
            if failed > 0 { errorMessage = "\(failed) 张恢复失败" }
        }
    }

    private func deleteSelected() {
        let items = photoManager.trashedPhotos.filter { selectedIDs.contains($0.id) }
        guard !items.isEmpty else { return }
        Task {
            var failed = 0
            for item in items {
                let ok = await photoManager.deletePermanently(item)
                if !ok { failed += 1 }
            }
            exitSelectMode()
            if failed > 0 { errorMessage = "\(failed) 张删除失败" }
        }
    }

    // MARK: - 文案

    private func daysLeftText(_ deletedAt: Date) -> String {
        let days = daysLeft(deletedAt)
        return days > 0 ? "剩 \(days) 天" : "即将清除"
    }

    private func daysLeft(_ deletedAt: Date) -> Int {
        let elapsed = Calendar.current.dateComponents([.day], from: deletedAt, to: Date()).day ?? 0
        return max(0, 30 - elapsed)
    }

    private func deletedDateText(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日"
        return f.string(from: date)
    }

    // MARK: - 大图里的恢复 / 删除

    private func restoreAll(_ asset: PHAsset) {
        guard let item = photoManager.trashedPhotos.first(where: { $0.id == asset.localIdentifier }) else { return }
        Task {
            let ok = await photoManager.restoreFromTrash(item)
            if ok { previewAsset = nil } else { errorMessage = "恢复失败" }
        }
    }

    private func deleteAll(_ asset: PHAsset) {
        guard let item = photoManager.trashedPhotos.first(where: { $0.id == asset.localIdentifier }) else { return }
        Task {
            let ok = await photoManager.deletePermanently(item)
            if ok { previewAsset = nil } else { errorMessage = "删除失败" }
        }
    }
}

/// 回收站照片大图预览（可直接恢复 / 彻底删除）
struct TrashPreviewView: View {
    let asset: PHAsset
    let onClose: () -> Void
    let onRestore: () -> Void
    let onDelete: () -> Void

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                TrashFullImageView(asset: asset)

                VStack {
                    Spacer()
                    HStack(spacing: 16) {
                        Button(action: onRestore) {
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.uturn.backward")
                                Text("恢复")
                            }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 50)
                            .liquidGlass(Capsule(), interactive: true)
                        }
                        .buttonStyle(.plain)

                        Button(action: onDelete) {
                            HStack(spacing: 6) {
                                Image(systemName: "trash.fill")
                                Text("彻底删除")
                            }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.red)
                            .frame(maxWidth: .infinity)
                            .frame(height: 50)
                            .liquidGlass(Capsule(), tint: Color.red.opacity(0.12), interactive: true)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 24)
                }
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
            PHImageManager.default().requestImage(
                for: asset, targetSize: PHImageManagerMaximumSize,
                contentMode: .aspectFit, options: options
            ) { img, _ in
                if let img { image = img }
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
        .clipped()
        .task(id: asset.localIdentifier) {
            let options = PHImageRequestOptions()
            options.deliveryMode = .opportunistic
            options.resizeMode = .fast
            PHImageManager.default().requestImage(
                for: asset, targetSize: CGSize(width: 240, height: 240),
                contentMode: .aspectFill, options: options
            ) { img, _ in
                if let img { image = img }
            }
        }
    }
}