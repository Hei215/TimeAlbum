import SwiftUI
import Photos

/// 相簿页：展示系统相册里的所有相簿，与「照片」App 同步
struct AlbumsView: View {
    @ObservedObject var photoManager: PhotoManager
    @ObservedObject private var prefs = AlbumPrefs.shared
    @State private var openAlbum: AlbumModel?
    @State private var showNewAlbum = false
    @State private var newAlbumName = ""
    @State private var creatingAlbum = false
    @State private var renamingAlbum: AlbumModel?
    @State private var renameText = ""
    @State private var coverAlbum: AlbumModel?

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 14), count: 3)

    /// 置顶的排前面，其余按张数
    private var shownAlbums: [AlbumModel] {
        // 「收藏」永远排第一，且系统相簿列表里已经不会再出现一遍
        let rest = prefs.sort(photoManager.albums)
        if let fav = photoManager.favoritesAlbum {
            return [fav] + rest.filter { $0.id != fav.id }
        }
        return rest
    }

    var body: some View {
        Group {
            if shownAlbums.isEmpty {
                VStack(spacing: 14) {
                    Image(systemName: "square.stack.3d.up").font(.system(size: 48)).foregroundStyle(.secondary)
                    Text("没有相簿").font(.title3.weight(.semibold))
                    Text("系统相册里还没有相簿").font(.subheadline).foregroundStyle(.secondary)
                }
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 20) {
                        ForEach(shownAlbums) { album in
                            albumCard(album)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 6)
                    .padding(.bottom, 110)
                }
            }
        }
        // 系统「相簿」是从右侧推入、可以左滑返回的。这里原来用 fullScreenCover：
        // 那是 modal，会从底往上弹、而且天生没有「返回」这个概念（没有可交互的 pop 手势），
        // 观感和系统不一致。改成挂在同一个 NavigationStack 上的 push，进入方向和左滑返回都回来了。
        .navigationDestination(item: $openAlbum) { album in
            AlbumDetailView(album: album, photoManager: photoManager)
                .navigationBarBackButtonHidden(true)
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    newAlbumName = ""
                    showNewAlbum = true
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("新建相簿")
            }
        }
        .alert("新建相簿", isPresented: $showNewAlbum) {
            TextField("相簿名称", text: $newAlbumName)
            Button("创建") { createAlbum(named: newAlbumName) }
            Button("取消", role: .cancel) {}
        } message: {
            Text("会在系统「照片」里新建一个相簿，两边同步。")
        }
        // 长按菜单里的「设为封面」：从该相簿里挑一张
        .sheet(item: $coverAlbum) { album in
            AlbumCoverPickerView(album: album) { assetID in
                prefs.setCover(album.id, assetID: assetID)
            }
        }
        .alert("重命名相簿", isPresented: Binding(
            get: { renamingAlbum != nil },
            set: { if !$0 { renamingAlbum = nil } }
        )) {
            TextField("相簿名称", text: $renameText)
            Button("保存") {
                if let album = renamingAlbum {
                    prefs.rename(album.id, to: renameText)
                }
                renamingAlbum = nil
            }
            Button("取消", role: .cancel) { renamingAlbum = nil }
        } message: {
            Text("只在本 App 内显示，不会修改系统相簿。")
        }
        .taBackdrop()
        #if DEBUG
        .onAppear {
            if ProcessInfo.processInfo.environment["TA_OPEN_ALBUM"] == "1",
               let first = shownAlbums.first {
                openAlbum = first
            }
        }
        #endif
    }

    /// 新建相簿：直接写到系统照片库，成功后重新拉一遍相簿列表
    private func createAlbum(named rawName: String) {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !creatingAlbum else { return }
        creatingAlbum = true
        PHPhotoLibrary.shared().performChanges {
            PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: name)
        } completionHandler: { success, _ in
            Task { @MainActor in
                creatingAlbum = false
                if success { await photoManager.loadAlbums() }
            }
        }
    }

    private func albumCard(_ album: AlbumModel) -> some View {
        let title = prefs.title(for: album.id, fallback: album.title)
        let cover = prefs.coverAsset(for: album.id) ?? album.coverAsset
        let pinned = prefs.isPinned(album.id)

        return Button { openAlbum = album } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .bottomTrailing) {
                    // 用 Color.clear 先撑出一个正方形格子。
                    // 之前是把 scaledToFill 的图片直接挂 .aspectRatio(1, contentMode: .fill)，
                    // 图片的原始宽高比会把格子顶开，封面就撑满整屏、整个网格错位。
                    Color.clear
                        .aspectRatio(1, contentMode: .fit)
                        .overlay {
                            if let cover {
                                AlbumCoverView(asset: cover)
                            } else {
                                Color.gray.opacity(0.2)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: AppStyle.Radius.medium))

                    // 智能相簿角标（收藏 / 视频 / 截屏…）
                    if album.id == photoManager.favoritesAlbum?.id {
                        Image(systemName: "heart.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.red.opacity(0.92))
                            .shadow(color: .black.opacity(0.35), radius: 2)
                            .padding(9)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    } else if album.isSmart {
                        Text("智能")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2.5)
                            .background(Capsule().fill(.black.opacity(0.38)))
                            .padding(8)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                    if pinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.4), radius: 2)
                            .padding(10)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    }
                }

                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text("\(album.count) 张")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                prefs.togglePin(album.id)
            } label: {
                Label(pinned ? "取消置顶" : "置顶", systemImage: pinned ? "pin.slash" : "pin")
            }
            Button {
                renameText = title
                renamingAlbum = album
            } label: {
                Label("重命名", systemImage: "character.cursor.ibeam")
            }
            Button {
                coverAlbum = album
            } label: {
                Label("设为封面", systemImage: "photo")
            }
            if prefs.covers[album.id] != nil {
                Button(role: .destructive) {
                    prefs.resetCover(album.id)
                } label: {
                    Label("恢复默认封面", systemImage: "arrow.uturn.backward")
                }
            }
        }
    }
}

/// 自定义相簿封面：从该相簿里挑一张
struct AlbumCoverPickerView: View {
    let album: AlbumModel
    var onPick: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var assets: [PHAsset] = []

    private let columns = Array(repeating: GridItem(.fixed(1), spacing: 2), count: 4)

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                let cols = 4
                let spacing: CGFloat = 2
                let cell = max(1, (geo.size.width - spacing * CGFloat(cols - 1) - 4) / CGFloat(cols))
                ScrollView {
                    LazyVGrid(
                        columns: Array(repeating: GridItem(.fixed(cell), spacing: spacing), count: cols),
                        spacing: spacing
                    ) {
                        ForEach(assets, id: \.localIdentifier) { asset in
                            PhotoThumbnailView(asset: asset)
                                .frame(width: cell, height: cell)
                                .clipped()
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    onPick(asset.localIdentifier)
                                    dismiss()
                                }
                        }
                    }
                    .padding(.horizontal, 2)
                }
            }
            .navigationTitle("选择封面")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
            }
        }
        .task {
            let options = PHFetchOptions()
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            options.fetchLimit = 300
            let result = PHAsset.fetchAssets(in: album.collection, options: options)
            var arr: [PHAsset] = []
            result.enumerateObjects { asset, _, _ in arr.append(asset) }
            assets = arr
        }
    }
}

/// 相簿封面缩略图
struct AlbumCoverView: View {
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
            // 同样不要 opportunistic：先到的降质帧不进 UI，封面才不会糊
            options.deliveryMode = .highQualityFormat
            options.resizeMode = .exact
            PHImageManager.default().requestImage(
                for: asset, targetSize: CGSize(width: 360, height: 360),
                contentMode: .aspectFill, options: options
            ) { img, info in
                if let degraded = info?[PHImageResultIsDegradedKey] as? Bool, degraded { return }
                if let img { image = img }
            }
        }
    }
}

/// 相簿详情：进去之后的时间线，和主页面完全一套排版——
/// 按天分组、日期标题 + 张数/体积 + 更多菜单、5 列正方缩略图、点开就是主相册的大图页
/// （分享 / 收藏 / 信息 / 调整编辑 / 删除都在里面）。
struct AlbumDetailView: View {
    let album: AlbumModel
    @ObservedObject var photoManager: PhotoManager
    @Environment(\.dismiss) private var dismiss

    @State private var flat: [PHAsset] = []
    @State private var groups: [PhotoDayGroup] = []
    @State private var isLoading = true
    @State private var route: AlbumRoute?
    @State private var infoRequest: PhotoInfoRequest?
    @State private var visibleGroupID: String?
    @State private var groupSizes: [String: Int64] = [:]
    @Namespace private var albumNamespace

    // 多选（长按进入，和主页面一套交互）
    @State private var selectMode = false
    @State private var selectedIDs: Set<String> = []
    @State private var showBatchDeleteConfirm = false
    @State private var isPreparingShare = false

    // 拖选（和主页面同一套：逐格命中、不限方向）
    @State private var gridCellFrames: [String: CGRect] = [:]
    @State private var selectionDragActive = false
    @State private var selectionBaseline = Set<String>()
    @State private var selectionDragShouldSelect = true
    @State private var selectionDragPoint: CGPoint?
    @State private var selectionDragStart: CGPoint?
    @State private var selectionAnchorIndex: Int?

    struct AlbumRoute: Hashable {
        let index: Int
        // 同一张照片连点两次也要能重新 push，不能靠 index 判等
        let nonce = UUID()
    }

    /// 和主页面一致的列数
    private let cols = 5

    var body: some View {
        Group {
            if isLoading {
                ProgressView("正在读取相簿…")
            } else if groups.isEmpty {
                VStack(spacing: 14) {
                    Image(systemName: "photo").font(.system(size: 48)).foregroundStyle(.secondary)
                    Text("相簿是空的").font(.title3.weight(.semibold))
                }
            } else {
                timeline
            }
        }
        .toolbar(.hidden, for: .navigationBar)
        // 多选时把底部「相册 / 相簿 / 回收站」收掉，位置让给取消 / 分享 / 删除
        .toolbar(selectMode ? .hidden : .visible, for: .tabBar)
        // 导航栏（以及返回按钮）是藏起来的，系统会顺手把左滑返回也关掉，这里手动放开
        .enableSwipeBack(enabled: !selectMode)
        .navigationDestination(item: $route) { item in
            PhotoDetailView(
                assets: flat,
                startIndex: item.index,
                transitionID: flat.indices.contains(item.index) ? flat[item.index].localIdentifier : "",
                namespace: albumNamespace,
                onPhotosChanged: { Task { await reload() } },
                onMoveToTrash: { list in await photoManager.moveToTrash(list) },
                infoRequest: $infoRequest
            )
            .navigationBarBackButtonHidden(true)
        }
        .task { await reload() }
        .overlay(alignment: .bottom) {
            if selectMode {
                batchBar
                    .padding(.horizontal, 14)
                    .padding(.bottom, 10)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy(duration: 0.24), value: selectMode)
        .confirmationDialog("移到最近删除？", isPresented: $showBatchDeleteConfirm, titleVisibility: .visible) {
            Button("删除 \(selectedIDs.count) 张", role: .destructive) { deleteSelected() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("照片会移到「最近删除」，可在回收站恢复。")
        }
        .sheet(item: $infoRequest) { request in
            PhotoInfoSheet(asset: request.asset, placeName: request.placeName)
                .presentationDetents([.large])
                .presentationDragIndicator(.hidden)
                .presentationCornerRadius(20)
        }
        .taBackdrop()
    }

    // MARK: - 时间线（和 ContentView.photoGrid 同一套结构）

    private var timeline: some View {
        GeometryReader { geo in
            let usableWidth = max(1, geo.size.width - 4)
            ScrollView {
                LazyVStack(spacing: 26) {
                    ForEach(groups) { group in
                        daySection(group, totalWidth: usableWidth)
                            .background {
                                GeometryReader { proxy in
                                    Color.clear.preference(
                                        key: AlbumSectionOffsetKey.self,
                                        value: [group.id: proxy.frame(in: .named("albumDetailScroll")).minY]
                                    )
                                }
                            }
                    }
                }
                .padding(.horizontal, 2)
                .padding(.top, 6)
                .padding(.bottom, 40)
            }
            .coordinateSpace(name: "albumDetailScroll")
            // 拖选用独立的坐标系：它只看「格子在哪、手指在哪」，不参与滚动偏移换算
            .coordinateSpace(name: "albumDetailGrid")
            .onPreferenceChange(GridCellFramesKey.self) { gridCellFrames = $0 }
            .onPreferenceChange(AlbumSectionOffsetKey.self) { offsets in
                guard !groups.isEmpty else { return }
                var candidate = groups[0].id
                for group in groups {
                    guard let y = offsets[group.id] else { continue }
                    if y <= 12 { candidate = group.id }
                }
                if candidate != visibleGroupID { visibleGroupID = candidate }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                topBar
                    .padding(.top, 4)
                    .background(alignment: .top) {
                        LinearGradient(
                            stops: [
                                .init(color: Color(uiColor: .systemBackground), location: 0),
                                .init(color: Color(uiColor: .systemBackground).opacity(0.88), location: 0.6),
                                .init(color: Color(uiColor: .systemBackground).opacity(0), location: 1)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 96)
                        .allowsHitTesting(false)
                        .ignoresSafeArea(edges: .top)
                    }
            }
        }
    }

    /// 顶部工具条：返回 + 当前日期胶囊（和主页面同款）+ 完成；多选时换成取消 / 已选 N 张 / 全选
    private var topBar: some View {
        Group {
            if selectMode {
                selectTopBar
            } else {
                navigationTopBar
            }
        }
    }

    private var selectTopBar: some View {
        HStack(spacing: 8) {
            Button { exitSelectMode() } label: {
                Text("取消")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 16)
                    .frame(height: 44)
                    .liquidGlass(Capsule(), interactive: true)
                    .overlay { Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.6) }
                    .shadow(color: .black.opacity(AppStyle.Shadow.raisedOpacity), radius: AppStyle.Shadow.raisedRadius, y: AppStyle.Shadow.raisedY)
            }
            .buttonStyle(.plain)

            Text("已选 \(selectedIDs.count) 张")
                .font(.system(size: 16, weight: .semibold))
                .lineLimit(1)
                .frame(maxWidth: .infinity)

            Button { toggleSelectAll() } label: {
                Text(allSelected ? "取消全选" : "全选")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 16)
                    .frame(height: 44)
                    .liquidGlass(Capsule(), interactive: true)
                    .overlay { Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.6) }
                    .shadow(color: .black.opacity(AppStyle.Shadow.raisedOpacity), radius: AppStyle.Shadow.raisedRadius, y: AppStyle.Shadow.raisedY)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.top, 2)
        .padding(.bottom, 8)
        .background(Color.clear.contentShape(Rectangle()))
        .contentShape(Rectangle())
    }

    /// 多选底部条：取消 / 分享 / 删除（和主页面同款）
    private var batchBar: some View {
        HStack(spacing: 0) {
            Button { exitSelectMode() } label: {
                VStack(spacing: 4) {
                    Image(systemName: "xmark").font(.system(size: 20, weight: .medium))
                    Text("取消").font(.caption2)
                }
                .multiSelectHitArea()
            }
            .buttonStyle(.plain)

            Button { shareSelected() } label: {
                VStack(spacing: 4) {
                    if isPreparingShare {
                        ProgressView().frame(height: 24)
                    } else {
                        Image(systemName: "square.and.arrow.up").font(.system(size: 20, weight: .medium))
                    }
                    Text(isPreparingShare ? "准备中" : "分享").font(.caption2)
                }
                .multiSelectHitArea()
            }
            .buttonStyle(.plain)
            .disabled(selectedIDs.isEmpty || isPreparingShare)

            Button { showBatchDeleteConfirm = true } label: {
                VStack(spacing: 4) {
                    Image(systemName: "trash").font(.system(size: 20, weight: .medium))
                    Text("删除").font(.caption2)
                }
                .foregroundStyle(.red)
                .multiSelectHitArea()
            }
            .buttonStyle(.plain)
            .disabled(selectedIDs.isEmpty)
        }
        .frame(height: 64)
        .contentShape(Capsule())
        .padding(.horizontal, 8)
        .liquidGlass(Capsule(), interactive: true)
    }

    // MARK: - 多选逻辑

    private var allSelected: Bool {
        !flat.isEmpty && selectedIDs.count == flat.count
    }

    private func toggleSelection(_ asset: PHAsset) {
        let id = asset.localIdentifier
        if selectedIDs.contains(id) {
            selectedIDs.remove(id)
        } else {
            selectedIDs.insert(id)
        }
    }

    private func toggleSelectAll() {
        if allSelected {
            selectedIDs.removeAll()
        } else {
            selectedIDs = Set(flat.map(\.localIdentifier))
        }
    }

    private func exitSelectMode() {
        endSelectionDrag()
        withAnimation(.snappy(duration: 0.2)) {
            selectMode = false
            selectedIDs.removeAll()
        }
    }

    // MARK: - 拖选（和主页面同一套逐格命中）

    private func selectionDragGesture(for asset: PHAsset) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named("albumDetailGrid"))
            .onChanged { value in
                guard selectMode else { return }
                if !selectionDragActive || selectionDragStart != value.startLocation {
                    beginSelectionDrag(at: asset.localIdentifier, point: value.startLocation)
                }
                updateSelectionDrag(at: value.location)
            }
            .onEnded { _ in endSelectionDrag() }
    }

    /// 按阅读顺序的连续区间选（系统照片就是这个手感），
    /// 不再用矩形去框，避免斜着划把整行都带进来。
    private var orderedGridIDs: [String] {
        flat.map { $0.localIdentifier }
    }

    private func beginSelectionDrag(at id: String, point: CGPoint) {
        selectionDragActive = true
        selectionDragShouldSelect = !selectedIDs.contains(id)
        selectionDragStart = point
        selectionDragPoint = point
        selectionBaseline = selectedIDs
        selectionAnchorIndex = orderedGridIDs.firstIndex(of: id)
        applySelectionRange(to: point)
    }

    private func endSelectionDrag() {
        selectionDragActive = false
        selectionDragPoint = nil
        selectionDragStart = nil
        selectionAnchorIndex = nil
        selectionBaseline.removeAll()
    }

    private func nearestGridIndex(to point: CGPoint) -> Int? {
        var bestIndex: Int?
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for (index, id) in orderedGridIDs.enumerated() {
            guard let frame = gridCellFrames[id] else { continue }
            let dx = max(frame.minX - point.x, 0, point.x - frame.maxX)
            let dy = max(frame.minY - point.y, 0, point.y - frame.maxY)
            let distance = dx * dx + dy * dy
            if distance < bestDistance {
                bestDistance = distance
                bestIndex = index
            }
        }
        return bestIndex
    }

    private func applySelectionRange(to point: CGPoint) {
        guard selectionDragActive, let anchor = selectionAnchorIndex,
              let current = nearestGridIndex(to: point) else { return }
        let ids = orderedGridIDs
        let lower = min(anchor, current)
        let upper = max(anchor, current)
        guard lower >= 0, upper < ids.count else { return }
        let hit = Set(ids[lower...upper])
        if selectionDragShouldSelect {
            selectedIDs = selectionBaseline.union(hit)
        } else {
            selectedIDs = selectionBaseline.subtracting(hit)
        }
    }

    private func updateSelectionDrag(at point: CGPoint) {
        guard selectionDragActive else { return }
        selectionDragPoint = point
        applySelectionRange(to: point)
    }

    private func shareSelected() {
        let picked = flat.filter { selectedIDs.contains($0.localIdentifier) }
        guard !picked.isEmpty else { return }
        isPreparingShare = true
        share(picked) { isPreparingShare = false }
    }

    private func deleteSelected() {
        let picked = flat.filter { selectedIDs.contains($0.localIdentifier) }
        guard !picked.isEmpty else { return }
        Task {
            _ = await photoManager.moveToTrash(picked)
            exitSelectMode()
            await reload()
        }
    }

    private var navigationTopBar: some View {
        HStack(spacing: 8) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 44, height: 44)
                    .liquidGlass(Circle(), interactive: true)
                    .overlay { Circle().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.6) }
                    .shadow(color: .black.opacity(AppStyle.Shadow.raisedOpacity), radius: AppStyle.Shadow.raisedRadius, y: AppStyle.Shadow.raisedY)
            }
            .buttonStyle(.plain)

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(visibleGroup?.title ?? album.title)
                    .font(.system(size: 18, weight: .bold))
                Text(visibleGroup?.weekday ?? "")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 16)
            .frame(height: 44)
            .liquidGlass(Capsule())
            .overlay { Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.6) }
            .shadow(color: .black.opacity(AppStyle.Shadow.raisedOpacity), radius: AppStyle.Shadow.raisedRadius, y: AppStyle.Shadow.raisedY)

            // 「完成」按钮已去掉：详情页本身就是 push 进来的，左滑 / 左上角返回即可
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.top, 2)
        .padding(.bottom, 8)
        .background(Color.clear.contentShape(Rectangle()))
        .contentShape(Rectangle())
    }

    private var visibleGroup: PhotoDayGroup? {
        groups.first { $0.id == visibleGroupID } ?? groups.first
    }

    private func daySection(_ group: PhotoDayGroup, totalWidth: CGFloat) -> some View {
        let spacing: CGFloat = 1.5
        let cellSize = max(1, (totalWidth - spacing * CGFloat(cols - 1)) / CGFloat(cols))

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(group.title).font(.title3.weight(.semibold))
                Text(group.weekday).font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Text(groupSizeText(group))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Menu {
                    Button {
                        share(group.assets)
                    } label: {
                        Label("分享这一组", systemImage: "square.and.arrow.up")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
            }
            .padding(.horizontal, 12)

            LazyVGrid(
                columns: Array(repeating: GridItem(.fixed(cellSize), spacing: spacing), count: cols),
                spacing: spacing
            ) {
                ForEach(group.assets, id: \.localIdentifier) { asset in
                    cell(asset: asset, size: cellSize)
                }
            }
        }
        .task(id: "\(group.id)-\(group.assets.count)") {
            if let hit = groupSizes[group.id], hit > 0 { return }
            groupSizes[group.id] = await PhotoSizeCache.shared.size(
                key: "\(group.id)-\(group.assets.count)",
                assets: group.assets
            )
        }
    }

    private func cell(asset: PHAsset, size: CGFloat) -> some View {
        let isSelected = selectedIDs.contains(asset.localIdentifier)
        return PhotoThumbnailView(asset: asset)
            .frame(width: size, height: size)
            .clipped()
            .overlay {
                if isSelected { Color.accentColor.opacity(0.22) }
            }
            // 右下角视频时长：相簿详情里视频和照片长得一样，靠这个区分
            .overlay(alignment: .bottomTrailing) {
                if !selectMode, asset.mediaType == .video {
                    Text(Self.durationText(asset.duration))
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.35), radius: 1, y: 0.5)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(.black.opacity(0.45)))
                        .padding(4)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if selectMode {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(isSelected ? Color.white : Color.white.opacity(0.85))
                        .shadow(color: .black.opacity(0.45), radius: 2)
                        .padding(3)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: selectMode ? 6 : 3, style: .continuous))
            .scaleEffect(isSelected ? 0.92 : 1)
            .animation(.snappy(duration: 0.18), value: isSelected)
            .contentShape(Rectangle())
            .onTapGesture {
                if selectMode {
                    toggleSelection(asset)
                } else {
                    guard let index = flat.firstIndex(where: { $0.localIdentifier == asset.localIdentifier }) else { return }
                    route = AlbumRoute(index: index)
                }
            }
            .onLongPressGesture(minimumDuration: 0.35, maximumDistance: 16) {
                guard !selectMode else { return }
                withAnimation(.snappy(duration: 0.2)) { selectMode = true }
                selectedIDs.insert(asset.localIdentifier)
            }
            // 多选时支持手指划过多选（横竖都行），坐标和格子 frame 都在 albumDetailGrid 里量
            .background {
                if selectMode {
                    GeometryReader { proxy in
                        Color.clear.preference(
                            key: GridCellFramesKey.self,
                            value: [asset.localIdentifier: proxy.frame(in: .named("albumDetailGrid"))]
                        )
                    }
                }
            }
            .simultaneousGesture(selectionDragGesture(for: asset))
            .matchedTransitionSource(id: asset.localIdentifier, in: albumNamespace) { source in
                source.clipShape(RoundedRectangle(cornerRadius: AppStyle.Radius.tag, style: .continuous))
            }
    }

    /// 视频时长文案：0:08 / 12:34 / 1:02:03
    private static func durationText(_ duration: TimeInterval) -> String {
        let total = max(0, Int(duration.rounded()))
        let hour = total / 3600
        let minute = (total % 3600) / 60
        let second = total % 60
        if hour > 0 { return String(format: "%d:%02d:%02d", hour, minute, second) }
        return String(format: "%d:%02d", minute, second)
    }

    private func groupSizeText(_ group: PhotoDayGroup) -> String {
        guard let bytes = groupSizes[group.id], bytes > 0 else { return "\(group.assets.count) 张" }
        return "\(group.assets.count) 张 / \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))"
    }

    private nonisolated static func groupSize(_ assets: [PHAsset]) async -> Int64 {
        await Task.detached(priority: .utility) {
            var total: Int64 = 0
            for asset in assets {
                let resources = PHAssetResource.assetResources(for: asset)
                let resource = resources.first(where: {
                    $0.type == .fullSizePhoto || $0.type == .fullSizeVideo
                        || $0.type == .photo || $0.type == .video
                }) ?? resources.first
                if let resource,
                   let size = resource.value(forKey: "fileSize") as? NSNumber {
                    total += size.int64Value
                }
            }
            return total
        }.value
    }

    // MARK: - 分享

    private func share(_ assets: [PHAsset], completion: (() -> Void)? = nil) {
        Task {
            var items: [Any] = []
            for asset in assets.prefix(20) {
                if let url = await Task.detached(priority: .userInitiated, operation: {
                    ShareFileExporter.export(asset)
                }).value {
                    items.append(PhotoShareItem(url: url))
                }
            }
            completion?()
            guard !items.isEmpty else { return }
            let controller = UIActivityViewController(activityItems: items, applicationActivities: nil)
            if let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
               let root = scene.keyWindow?.rootViewController {
                var top = root
                while let presented = top.presentedViewController { top = presented }
                top.present(controller, animated: true)
            }
        }
    }

    // MARK: - 读取

    private func reload() async {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.predicate = NSPredicate(
            format: "(mediaType == %d OR mediaType == %d)",
            PHAssetMediaType.image.rawValue,
            PHAssetMediaType.video.rawValue
        )
        let result = PHAsset.fetchAssets(in: album.collection, options: options)
        var arr: [PHAsset] = []
        arr.reserveCapacity(result.count)
        result.enumerateObjects { asset, _, _ in arr.append(asset) }

        // 和主页面一致：按天分组，最新的在前
        let calendar = Calendar.current
        var buckets: [String: [PHAsset]] = [:]
        var dateMap: [String: Date] = [:]
        for asset in arr {
            let date = asset.creationDate ?? .distantPast
            let key = calendar.startOfDay(for: date).description
            buckets[key, default: []].append(asset)
            if dateMap[key] == nil { dateMap[key] = date }
        }
        let sortedKeys = buckets.keys.sorted { (dateMap[$0] ?? .distantPast) > (dateMap[$1] ?? .distantPast) }
        let newGroups = sortedKeys.map {
            PhotoDayGroup(id: $0, date: dateMap[$0] ?? Date(), assets: buckets[$0] ?? [])
        }

        flat = arr
        groups = newGroups
        isLoading = false
    }
}

// MARK: - AlbumModel 可比较（navigationDestination(item:) 要求 Hashable）
// 只管 id，相簿的标题 / 封面变了不该触发一次重新 push。
extension AlbumModel: Hashable {
    static func == (lhs: AlbumModel, rhs: AlbumModel) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

// MARK: - 加入相簿
//
// 多选后（网格 / 大图）挑一个相簿把选中的照片塞进去。
// 写的是系统照片库，所以系统「照片」里立刻能看到。

struct AddToAlbumSheet: View {
    let assets: [PHAsset]

    @Environment(\.dismiss) private var dismiss
    @State private var albums: [PHAssetCollection] = []
    @State private var showNewAlbum = false
    @State private var newName = ""
    /// 只在真正写库的那一刻为真，用来防连点；不再拿它去 disable 整个列表，
    /// 否则新建完一遍列表就整片变灰，得取消重进才恢复。
    @State private var busy = false
    @State private var tip: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Button {
                        newName = ""
                        showNewAlbum = true
                    } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "folder.badge.plus")
                                .font(.system(size: 21, weight: .regular))
                                .foregroundStyle(Color.accentColor)
                                .frame(width: 26)
                            Text("新建相簿并加入")
                                .font(.system(size: 17))
                                .foregroundStyle(.primary)
                            Spacer()
                        }
                        .padding(.horizontal, 18)
                        .frame(height: 60)
                        .background(
                            RoundedRectangle(cornerRadius: AppStyle.Radius.large, style: .continuous)
                                .fill(Color(.secondarySystemGroupedBackground))
                        )
                    }
                    .buttonStyle(.plain)
                    .disabled(busy || assets.isEmpty)

                    VStack(alignment: .leading, spacing: 10) {
                        Text("相簿")
                            .font(.system(size: 15))
                            .foregroundStyle(.secondary)
                            .padding(.leading, 18)

                        if albums.isEmpty {
                            Text("还没有相簿")
                                .font(.system(size: 16))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 18).padding(.vertical, 22)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: AppStyle.Radius.large, style: .continuous)
                                        .fill(Color(.secondarySystemGroupedBackground))
                                )
                        } else {
                            VStack(spacing: 0) {
                                ForEach(Array(albums.enumerated()), id: \.element.localIdentifier) { index, album in
                                    Button {
                                        addAssets(assets, to: album, thenClose: true)
                                    } label: {
                                        AlbumPickRow(album: album)
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(busy)

                                    if index < albums.count - 1 {
                                        Rectangle()
                                            .fill(Color.primary.opacity(0.06))
                                            .frame(height: 0.5)
                                            .padding(.leading, 90)
                                    }
                                }
                            }
                            .background(
                                RoundedRectangle(cornerRadius: AppStyle.Radius.large, style: .continuous)
                                    .fill(Color(.secondarySystemGroupedBackground))
                            )
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.top, 6)
                .padding(.bottom, 40)
            }
            .background(Color(.systemGroupedBackground))
            .scrollIndicators(.hidden)
            .navigationTitle("加入相簿")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("取消") { dismiss() }
                }
            }
            .overlay {
                if let tip {
                    VStack {
                        Spacer()
                        Text(tip)
                            .font(.subheadline)
                            .padding(.horizontal, 18).padding(.vertical, 10)
                            .background(.ultraThinMaterial, in: Capsule())
                            .padding(.bottom, 40)
                    }
                }
            }
            .onAppear(perform: loadAlbums)
            .alert("新建相簿", isPresented: $showNewAlbum) {
                TextField("相簿名称", text: $newName)
                Button("创建并加入") { createAndAdd(newName) }
                Button("取消", role: .cancel) {}
            } message: {
                Text("会在系统「照片」里新建一个相簿，并把 \(assets.count) 张照片放进去。")
            }
        }
    }

    private func loadAlbums() {
        // 未授权阶段不碰 PhotoKit，避免在欢迎页之前被系统抢弹权限框
        guard PHPhotoLibrary.authorizationStatus(for: .readWrite) != .notDetermined else {
            albums = []
            return
        }
        var result: [PHAssetCollection] = []
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "localizedTitle", ascending: true)]
        let fetched = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: options)
        fetched.enumerateObjects { collection, _, _ in
            result.append(collection)
        }
        albums = result
    }

    /// 真正落库的那一步。和 `busy` 解耦：新建相簿的回调里直接调用这里，
    /// 不会再被 createAndAdd 自己置上的 busy 挡住（旧版就是卡在这一点，照片没加进去、
    /// 列表还一直灰着）。
    private func addAssets(_ assets: [PHAsset], to album: PHAssetCollection,
                           thenClose: Bool, onDone: (() -> Void)? = nil) {
        guard !assets.isEmpty else { return }
        let picked = assets
        busy = true
        PHPhotoLibrary.shared().performChanges {
            if let req = PHAssetCollectionChangeRequest(for: album) {
                req.addAssets(picked as NSArray)
            }
        } completionHandler: { success, _ in
            DispatchQueue.main.async {
                busy = false
                if success {
                    let name = album.localizedTitle ?? "相簿"
                    if thenClose {
                        tip = "已加入「\(name)」"
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { dismiss() }
                    } else {
                        tip = "已加入「\(name)」"
                    }
                    loadAlbums()
                } else {
                    tip = "加入失败，请检查照片权限"
                }
                onDone?()
            }
        }
    }

    private func createAndAdd(_ rawName: String) {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        let picked = assets
        guard !name.isEmpty, !picked.isEmpty, busy == false else { return }
        busy = true
        var placeholderID: String = ""
        PHPhotoLibrary.shared().performChanges {
            let req = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: name)
            placeholderID = req.placeholderForCreatedAssetCollection.localIdentifier
        } completionHandler: { success, _ in
            guard success else {
                DispatchQueue.main.async { busy = false; tip = "新建失败" }
                return
            }
            let created = PHAssetCollection.fetchAssetCollections(
                withLocalIdentifiers: [placeholderID], options: nil).firstObject
            guard let created else {
                DispatchQueue.main.async { busy = false; tip = "新建失败" }
                return
            }
            DispatchQueue.main.async {
                // 先把新相簿顶到列表最前面，用户马上就能看见它
                busy = false
                if !albums.contains(where: { $0.localIdentifier == created.localIdentifier }) {
                    albums.insert(created, at: 0)
                }
            }
            // 再把照片塞进去；成功后会再刷一遍列表把张数更新掉
            addAssets(picked, to: created, thenClose: false)
        }
    }
}

/// 加入相簿里的单行：左边封面（右下角张数），右边相簿名。
private struct AlbumPickRow: View {
    let album: PHAssetCollection
    @State private var cover: UIImage?

    var body: some View {
        HStack(spacing: 14) {
            ZStack(alignment: .bottomTrailing) {
                Group {
                    if let cover {
                        Image(uiImage: cover).resizable().scaledToFill()
                    } else {
                        Color(.tertiarySystemFill)
                            .overlay(
                                Image(systemName: "photo")
                                    .font(.system(size: 18))
                                    .foregroundStyle(.tertiary)
                            )
                    }
                }
                .frame(width: 60, height: 60)
                .clipShape(RoundedRectangle(cornerRadius: AppStyle.Radius.small, style: .continuous))

                if album.estimatedAssetCount > 0 {
                    Text("\(album.estimatedAssetCount)")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.45), radius: 2, y: 0.5)
                        .padding(.trailing, 5)
                        .padding(.bottom, 3)
                }
            }

            Text(album.localizedTitle ?? "未命名")
                .font(.system(size: 17))
                .foregroundStyle(.primary)
                .lineLimit(1)

            Spacer(minLength: 8)
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .task(id: album.localIdentifier) {
            let options = PHFetchOptions()
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            guard let asset = PHAsset.fetchAssets(in: album, options: options).firstObject else { return }
            let req = PHImageRequestOptions()
            req.deliveryMode = .highQualityFormat
            req.resizeMode = .exact
            req.isNetworkAccessAllowed = false
            PHImageManager.default().requestImage(
                for: asset, targetSize: CGSize(width: 180, height: 180),
                contentMode: .aspectFill, options: req
            ) { img, info in
                if let degraded = info?[PHImageResultIsDegradedKey] as? Bool, degraded { return }
                if let img { cover = img }
            }
        }
    }
}
