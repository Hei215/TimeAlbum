import SwiftUI
import Photos

struct ContentView: View {
    @StateObject private var photoManager = PhotoManager()
    @State private var photoRoute: PhotoRoute?
    @Namespace private var photoNamespace
    @State private var startIndex = 0

    /// 看图页路由（用 NavigationStack push，配合 iOS 18 原生缩放转场）
    struct PhotoRoute: Hashable {
        let groupID: String
        let index: Int
        let assetIDs: [String]
        let sourceID: String
        static func == (a: Self, b: Self) -> Bool { a.groupID == b.groupID && a.index == b.index }
        func hash(into h: inout Hasher) { h.combine(groupID); h.combine(index) }
    }

    // 底部标签：0 = 相册, 1 = 相簿, 2 = 回收站（系统 TabView，标签栏原生液态玻璃）
    @State private var selectedTab: Int = 0

    // 多选状态
    @State private var selectMode = false
    @State private var selectedIDs: Set<String> = []
    @State private var showMultiShare = false
    @State private var showSearch = false
    @State private var multiShareItems: [Any] = []
    @State private var showMultiDeleteConfirm = false
    @State private var errorMessage: String?
    @State private var infoRequest: PhotoInfoRequest?
    @State private var isPreparingShare = false

    // 滑动多选：记录拖动起点状态和已经经过的格子，避免来回滑动反复切换。
    @State private var selectionDragActive = false
    @State private var selectionDragVisited = Set<String>()
    @State private var selectionDragShouldSelect = true
    @State private var selectionAnchorOffset: CGPoint = .zero
    @State private var gridCellFrames: [String: CGRect] = [:]

    // 捏合缩放缩略图：列数 2~8
    // gridColumns 是「已确认」的列数，pinchDelta 是手势进行中的实时倍数。
    // 手势过程中用两者相除得到实时列数，松手才把结果写回 gridColumns，
    // 这样连续捏合不会累加漂移。
    @State private var gridColumns: Int = 4
    @GestureState private var pinchDelta: CGFloat = 1

    /// 实时显示的列数（手势进行中会变，松手后回到 gridColumns）
    private var displayColumns: Int {
        let raw = Double(gridColumns) / Double(max(0.2, pinchDelta))
        return max(2, min(8, Int(raw.rounded())))
    }

    // 分类栏（对应录屏底部「2026 11 23 日记 分组 紧密」那一栏）
    enum GroupMode: String, CaseIterable, Identifiable {
        case year = "年"
        case month = "月"
        case day = "日"
        case all = "全部"
        var id: String { rawValue }
    }
    @State private var groupMode: GroupMode = .day
    @State private var groupedPhotos: [PhotoDayGroup] = []

    @State private var visibleGroupID: String?

    var body: some View {
        Group {
            switch photoManager.authorizationStatus {
            case .authorized, .limited:
                mainTabView
            case .notDetermined:
                requestView
            default:
                deniedView
            }
        }
        .task {
            if photoManager.authorizationStatus == .notDetermined {
                await photoManager.requestAuthorization()
            } else if photoManager.authorizationStatus == .authorized ||
                        photoManager.authorizationStatus == .limited {
                await photoManager.loadPhotos()
                await photoManager.loadTrash()
                await photoManager.loadAlbums()
            }
        }
        .sheet(isPresented: $showMultiShare) { ShareSheet(activityItems: multiShareItems) }
        .sheet(isPresented: $showSearch) {
            SearchView(photoManager: photoManager)
        }
        // 信息面板挂在 ContentView 根部，不继承 PhotoDetailView 的 zoom 转场。
        .sheet(item: $infoRequest) { request in
            PhotoInfoSheet(asset: request.asset, placeName: request.placeName)
                .presentationDetents([.large])
                .presentationDragIndicator(.hidden)
                .presentationCornerRadius(20)
        }
        .confirmationDialog("移到最近删除？", isPresented: $showMultiDeleteConfirm, titleVisibility: .visible) {
            Button("删除 \(selectedIDs.count) 张", role: .destructive) { deleteSelected() }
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
        .animation(.spring(response: 0.3), value: selectMode)
        // 切换标签时退出多选，避免多选状态残留到别的 tab
        .onChange(of: selectedTab) { _, newValue in
            if newValue != 0 && selectMode { exitSelectMode() }
        }
    }

    // MARK: - 系统原生 TabView
    //
    // 之前是自绘的 HStack + Capsule + glassEffect —— 虽然调的是系统玻璃材质 API，
    // 但形态、高亮、滚动行为都是自己写的，所以看起来「不像官方的」。
    // 换成系统 TabView 后：底栏由系统绘制（真液态玻璃、选中项系统高亮），
    // 滚动时按 iOS 26 的 tabBarMinimizeBehavior 自动收起，和「照片」App 一致。
    private var mainTabView: some View {
        TabView(selection: $selectedTab) {
            NavigationStack {
                albumPage
                    .navigationDestination(item: $photoRoute) { route in
                        let assetMap = Dictionary(uniqueKeysWithValues:
                            photoManager.groups.flatMap { $0.assets }.map { ($0.localIdentifier, $0) })
                        let assets = route.assetIDs.compactMap { assetMap[$0] }
                        PhotoDetailView(
                            assets: assets, startIndex: route.index,
                            transitionID: route.sourceID, namespace: photoNamespace,
                            onPhotosChanged: { Task { await photoManager.loadPhotos() } },
                            onMoveToTrash: { assets in await photoManager.moveToTrash(assets) },
                            infoRequest: $infoRequest
                        )
                        .navigationBarBackButtonHidden(true)
                    }
                    .toolbar(.hidden, for: .navigationBar)
            }
            .toolbar((selectMode || photoRoute != nil) ? .hidden : .automatic, for: .tabBar)
            .tabItem { Label("相册", systemImage: "photo.stack") }
            .tag(0)

            NavigationStack {
                AlbumsView(photoManager: photoManager)
                    .navigationTitle("全部相簿")
                    .navigationBarTitleDisplayMode(.inline)
            }
            .tabItem { Label("相簿", systemImage: "square.stack.3d.up") }
            .tag(1)

            NavigationStack {
                TrashView(photoManager: photoManager)
                    .navigationTitle("最近删除")
                    .navigationBarTitleDisplayMode(.inline)
            }
            .tabItem { Label("回收站", systemImage: "trash") }
            .badge(photoManager.trashedPhotos.count)
            .tag(2)
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        .task {
            // 首屏兜底：权限已存在但根节点 .task 错过时机时，也要主动读取一次。
            if photoManager.groups.isEmpty {
                await photoManager.loadPhotos()
            }
        }
        .onAppear { rebuildDisplayGroups() }
        .onChange(of: groupMode) { _, _ in rebuildDisplayGroups() }
        .onChange(of: photoManager.groupsVersion) { _, _ in rebuildDisplayGroups() }
    }

    // MARK: - 相册 tab 内容
    @ViewBuilder
    private var albumPage: some View {
        photoGrid
            .overlay(alignment: .bottom) {
                if selectMode {
                    multiSelectBar
                        .padding(.horizontal, 16)
                        .padding(.bottom, 20)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else if !photoManager.groups.isEmpty {
                    categoryBar
                        .padding(.bottom, 84)
                        .transition(.opacity)
                }
            }
    }

    /// 按分类栏的粒度把「按天分组」重新聚合：
    /// 日 = 原样；月 / 年 = 合并成一个月 / 一年；全部 = 合成一组
    private func rebuildDisplayGroups() {
        let days = photoManager.groups
        guard groupMode != .day, !days.isEmpty else {
            groupedPhotos = days
            return
        }

        if groupMode == .all {
            let allAssets = days.flatMap { $0.assets }
            guard !allAssets.isEmpty else { groupedPhotos = []; return }
            groupedPhotos = [PhotoDayGroup(id: "all", date: days[0].date, assets: allAssets)]
            return
        }

        var buckets: [String: [PHAsset]] = [:]
        var dates: [String: Date] = [:]
        let cal = Calendar.current
        for group in days {
            let comps = cal.dateComponents([.year, .month], from: group.date)
            let year = comps.year ?? 1970
            let month = comps.month ?? 1
            let key = groupMode == .year ? "\(year)" : "\(year)-\(month)"
            buckets[key, default: []].append(contentsOf: group.assets)
            if dates[key] == nil { dates[key] = group.date }
        }
        groupedPhotos = buckets.keys
            .sorted { (dates[$0] ?? .distantPast) > (dates[$1] ?? .distantPast) }
            .map { PhotoDayGroup(id: $0, date: dates[$0] ?? Date(), assets: buckets[$0] ?? []) }
    }

    /// 分组标题：跟分类栏的粒度保持一致（年 / 月 / 日）
    private func sectionTitle(for group: PhotoDayGroup) -> String {
        let cal = Calendar.current
        let comps = cal.dateComponents([.year, .month], from: group.date)
        switch groupMode {
        case .year:
            return "\(comps.year ?? 1970)年"
        case .month:
            return "\(comps.year ?? 1970)年\(comps.month ?? 1)月"
        case .all:
            return "全部照片"
        case .day:
            return group.title
        }
    }

    // MARK: - 多选底部药丸栏（系统玻璃材质）
    private var multiSelectBar: some View {
        HStack(spacing: 0) {
            Button { exitSelectMode() } label: {
                VStack(spacing: 4) {
                    Image(systemName: "xmark").font(.title3)
                    Text("取消").font(.caption2)
                }
            }
            Spacer()
            Button { shareSelected() } label: {
                VStack(spacing: 4) {
                    if isPreparingShare {
                        ProgressView().font(.title3)
                    } else {
                        Image(systemName: "square.and.arrow.up").font(.title3)
                    }
                    Text(isPreparingShare ? "准备中" : "分享").font(.caption2)
                }
            }
            .disabled(selectedIDs.isEmpty || isPreparingShare)
            Spacer()
            Button { showMultiDeleteConfirm = true } label: {
                VStack(spacing: 4) {
                    Image(systemName: "trash").font(.title3)
                    Text("删除").font(.caption2)
                }
                .foregroundStyle(.red)
            }
            .disabled(selectedIDs.isEmpty)
        }
        .frame(height: 64)
        .padding(.horizontal, 24)
        .liquidGlass(Capsule(), interactive: true)
    }

    // MARK: - 照片网格（按天分段）
    private var photoGrid: some View {
        Group {
            if photoManager.isLoading && photoManager.groups.isEmpty {
                ProgressView("正在读取照片…")
            } else if photoManager.groups.isEmpty {
                VStack(spacing: 14) {
                    Image(systemName: "photo.stack").font(.system(size: 48)).foregroundStyle(.secondary)
                    Text("没有照片").font(.title3.weight(.semibold))
                    Text("相册里还没有照片").font(.subheadline).foregroundStyle(.secondary)
                }
            } else {
                // 用 GeometryReader 拿到准确宽度，自己算每格边长。
                // 这样不管列数怎么变，每张图都是精确正方形，不会被拉伸。
                GeometryReader { geo in
                    let usableWidth = max(1, geo.size.width - 4)
                    VStack(spacing: 0) {
                        // 日期始终置顶；内容滚动时由分组位置计算当前日期。
                        dateHeader
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background {
                                Rectangle()
                                    .fill(.ultraThinMaterial)
                                    .mask(LinearGradient(
                                        stops: [
                                            .init(color: .black, location: 0),
                                            .init(color: .black, location: 0.62),
                                            .init(color: .clear, location: 1)
                                        ],
                                        startPoint: .top, endPoint: .bottom
                                    ))
                            }

                        albumToolbar

                        ScrollView {
                            LazyVStack(spacing: 26) {
                                ForEach(groupedPhotos) { group in
                                    daySection(group, totalWidth: usableWidth)
                                        .background {
                                            GeometryReader { proxy in
                                                Color.clear.preference(
                                                    key: AlbumSectionOffsetKey.self,
                                                    value: [group.id: proxy.frame(in: .named("albumScroll")).minY]
                                                )
                                            }
                                        }
                                }
                            }
                            .padding(.horizontal, 2)
                            .padding(.top, 8)
                            .padding(.bottom, 170)
                        }
                        .coordinateSpace(name: "albumScroll")
                        .coordinateSpace(name: "albumGrid")
                        .onPreferenceChange(GridCellFramesKey.self) { gridCellFrames = $0 }
                        .simultaneousGesture(pinchGesture)
                        .onPreferenceChange(AlbumSectionOffsetKey.self) { offsets in
                            updateVisibleSection(offsets)
                        }
                    }
                }
            }
        }
    }

    /// 双指捏合：捏开 = 图变大（列变少），捏拢 = 图变小（列变多）
    /// 手势进行中只更新 @GestureState，松手才把列数吸附到整数并存回 @State
    private var pinchGesture: some Gesture {
        MagnificationGesture()
            .updating($pinchDelta) { value, state, _ in
                state = value
            }
            .onEnded { value in
                let target = Int((Double(gridColumns) / Double(max(0.2, value))).rounded())
                gridColumns = max(2, min(8, target))
            }
    }

    // MARK: - 顶部日期大标题 + 渐变模糊 + 底部分类栏

    /// 日期下方的操作栏：和日期一起固定在内容最顶部，不再占系统导航栏。
    private var albumToolbar: some View {
        HStack(spacing: 18) {
            if selectMode {
                Button("取消") { exitSelectMode() }
                Spacer()
                Text("已选择 \(selectedIDs.count) 张")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button("全选") {
                    selectedIDs = Set(photoManager.groups.flatMap { $0.assets.map { $0.localIdentifier } })
                }
            } else {
                Spacer()
                Button { showSearch = true } label: {
                    Image(systemName: "magnifyingglass")
                }
                Button {
                    Task {
                        await photoManager.loadPhotos()
                        await photoManager.loadTrash()
                        await photoManager.loadAlbums()
                    }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                Button("选择") { enterSelectMode(with: nil) }
                    .font(.subheadline)
            }
        }
        .font(.subheadline)
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
    }

    /// 当前滚动到顶部的日期分组；尚未测量时回退到最新一组。
    private var visibleGroup: PhotoDayGroup? {
        groupedPhotos.first { $0.id == visibleGroupID } ?? groupedPhotos.first
    }

    private func updateVisibleSection(_ offsets: [String: CGFloat]) {
        guard !groupedPhotos.isEmpty else { return }
        var candidate = groupedPhotos[0].id
        for group in groupedPhotos {
            guard let y = offsets[group.id] else { continue }
            if y <= 12 { candidate = group.id }
        }
        if candidate != visibleGroupID { visibleGroupID = candidate }
    }

    /// 置顶日期：始终显示当前分组，不再固定显示最新日期。
    private var dateHeader: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(visibleGroup.map { sectionTitle(for: $0) } ?? "")
                .font(.system(size: 26, weight: .bold))
            Text(visibleGroup?.weekday ?? "")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Text("共 \(totalPhotoCount) 张")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
    }

    private var totalPhotoCount: Int {
        photoManager.groups.reduce(0) { $0 + $1.assets.count }
    }

    /// 底部分类栏（对应录屏里「2026 11 23 日记 分组 紧密」那条）
    private var categoryBar: some View {
        HStack(spacing: 2) {
            ForEach(GroupMode.allCases) { mode in
                Button {
                    withAnimation(.snappy(duration: 0.22)) { groupMode = mode }
                } label: {
                    Text(mode.rawValue)
                        .font(.system(size: 13, weight: groupMode == mode ? .semibold : .regular))
                        .foregroundStyle(groupMode == mode ? Color.white : Color.primary.opacity(0.72))
                        .frame(minWidth: 38)
                        .frame(height: 30)
                        .padding(.horizontal, 6)
                        .background {
                            if groupMode == mode {
                                Capsule().fill(Color.blue)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .liquidGlass(Capsule(), interactive: true)
        .shadow(color: .black.opacity(0.10), radius: 12, y: 4)
    }

    private func daySection(_ group: PhotoDayGroup, totalWidth: CGFloat) -> some View {
        let cols = displayColumns
        let spacing: CGFloat = 2
        // 精确格子边长：总宽减去列间距后均分
        let cellSize = max(1, (totalWidth - spacing * CGFloat(cols - 1)) / CGFloat(cols))

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(sectionTitle(for: group)).font(.title3.weight(.semibold))
                // 只有按天分组时才显示星期，年 / 月 / 全部显示没意义
                if groupMode == .day {
                    Text(group.weekday).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                if selectMode {
                    let ids = Set(group.assets.map { $0.localIdentifier })
                    let allSelected = ids.isSubset(of: selectedIDs)
                    Button {
                        if allSelected {
                            selectedIDs.subtract(ids)
                        } else {
                            selectedIDs.formUnion(ids)
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: allSelected ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(allSelected ? Color.blue : Color.secondary)
                            Text(allSelected ? "取消全选" : "全选")
                                .font(.subheadline)
                        }
                    }
                    .buttonStyle(.plain)
                }
                Text("\(group.assets.count) 张").font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)

            // GridItem(.fixed) + 显式 frame：cell 尺寸固定，
            // 列数变化时不会像 .flexible 那样复用错乱、把图拉成竖条
            LazyVGrid(
                columns: Array(repeating: GridItem(.fixed(cellSize), spacing: spacing), count: cols),
                spacing: spacing
            ) {
                ForEach(group.assets, id: \.localIdentifier) { asset in
                    thumbnailView(asset: asset, group: group, size: cellSize)
                }
            }
            // 数据刷新也重建网格，删除后不保留旧 cell 的画面。
            .id("\(group.id)-\(cols)-\(photoManager.groupsVersion)")
        }
    }

    /// 单个缩略图：普通模式只保留点击，不挂任何拖拽手势，避免干扰列表滚动。
    @ViewBuilder
    private func thumbnailView(asset: PHAsset, group: PhotoDayGroup, size: CGFloat) -> some View {
        let face = thumbnailFace(asset: asset, size: size)
        if selectMode {
            face
                .contentShape(Rectangle())
                .onTapGesture { toggleSelection(asset.localIdentifier) }
                .background {
                    GeometryReader { proxy in
                        Color.clear.preference(
                            key: GridCellFramesKey.self,
                            value: [asset.localIdentifier: proxy.frame(in: .global)]
                        )
                    }
                }
                // 多选时使用独占拖拽：拖动不会被按钮/滚动误判成一次点击。
                .gesture(selectionDragGesture(for: asset))
        } else {
            Button {
                openPhoto(asset, in: group)
            } label: {
                face
            }
            .buttonStyle(.plain)
            .matchedTransitionSource(id: asset.localIdentifier, in: photoNamespace)
        }
    }

    private func thumbnailFace(asset: PHAsset, size: CGFloat) -> some View {
        let isSelected = selectedIDs.contains(asset.localIdentifier)
        return ZStack(alignment: .topTrailing) {
            PhotoThumbnailView(asset: asset)
                .frame(width: size, height: size)
                .clipped()
            RoundedRectangle(cornerRadius: 3)
                .stroke(isSelected ? Color.blue : Color.clear, lineWidth: 3)
            if selectMode {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? Color.blue : Color.white)
                    .shadow(radius: 2)
                    .padding(6)
            }
        }
        .frame(width: size, height: size)
    }

    private func selectionDragGesture(for asset: PHAsset) -> some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .onChanged { value in
                if !selectionDragActive {
                    beginSelectionDrag(at: asset.localIdentifier, location: value.location)
                }
                updateSelectionDrag(at: value.location)
            }
            .onEnded { _ in
                selectionDragActive = false
                selectionDragVisited.removeAll()
            }
    }

    private func openPhoto(_ asset: PHAsset, in group: PhotoDayGroup) {
        let allAssets = photoManager.groups.flatMap { $0.assets }
        guard let globalIndex = allAssets.firstIndex(where: { $0.localIdentifier == asset.localIdentifier }) else { return }
        startIndex = globalIndex
        photoRoute = PhotoRoute(
            groupID: group.id, index: globalIndex,
            assetIDs: allAssets.map { $0.localIdentifier },
            sourceID: asset.localIdentifier
        )
    }

    private func beginSelectionDrag(at id: String, location: CGPoint) {
        selectionDragActive = true
        selectionDragShouldSelect = !selectedIDs.contains(id)
        selectionDragVisited = [id]
        // 用手指落点与起点格子中心的差值校准整次拖动，消除坐标系/内边距偏移。
        if let frame = gridCellFrames[id] {
            selectionAnchorOffset = CGPoint(x: frame.midX - location.x, y: frame.midY - location.y)
        } else {
            selectionAnchorOffset = .zero
        }
        if selectionDragShouldSelect {
            selectedIDs.insert(id)
        } else {
            selectedIDs.remove(id)
        }
    }

    private func updateSelectionDrag(at point: CGPoint) {
        let calibrated = CGPoint(x: point.x + selectionAnchorOffset.x,
                                 y: point.y + selectionAnchorOffset.y)
        guard selectionDragActive,
              let id = gridCellFrames.first(where: { $0.value.contains(calibrated) })?.key,
              !selectionDragVisited.contains(id) else { return }
        selectionDragVisited.insert(id)
        if selectionDragShouldSelect {
            selectedIDs.insert(id)
        } else {
            selectedIDs.remove(id)
        }
    }

    /// 进入多选：由导航栏「选择」按钮调用，`with` 为空时不预选任何一张
    private func enterSelectMode(with id: String?) {
        selectMode = true
        if let id { selectedIDs.insert(id) }
    }
    private func exitSelectMode() {
        selectMode = false
        selectedIDs.removeAll()
        selectionDragActive = false
        selectionDragVisited.removeAll()
    }
    private func toggleSelection(_ id: String) {
        if selectedIDs.contains(id) { selectedIDs.remove(id) } else { selectedIDs.insert(id) }
    }

    private func shareSelected() {
        guard !selectedIDs.isEmpty, !isPreparingShare else { return }
        isPreparingShare = true
        let ids = Array(selectedIDs)
        let result = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        var assets: [PHAsset] = []
        result.enumerateObjects { asset, _, _ in assets.append(asset) }

        Task {
            // 后台最多并发 4 张，避免同时解码几十张大图；绝不阻塞主线程。
            let images = await withTaskGroup(of: UIImage?.self) { group in
                var iterator = assets.makeIterator()
                for _ in 0..<min(4, assets.count) {
                    if let asset = iterator.next() {
                        group.addTask { await Self.loadShareImage(asset) }
                    }
                }
                var loaded: [UIImage] = []
                for await image in group {
                    if let image { loaded.append(image) }
                    if let asset = iterator.next() {
                        group.addTask { await Self.loadShareImage(asset) }
                    }
                }
                return loaded
            }
            isPreparingShare = false
            guard !images.isEmpty else {
                errorMessage = "无法读取所选照片，请重试"
                return
            }
            multiShareItems = images
            showMultiShare = true
        }
    }

    private nonisolated static func loadShareImage(_ asset: PHAsset) async -> UIImage? {
        await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.isNetworkAccessAllowed = true
            options.deliveryMode = .highQualityFormat
            options.resizeMode = .fast
            PHImageManager.default().requestImage(
                for: asset, targetSize: CGSize(width: 600, height: 600),
                contentMode: .aspectFit, options: options
            ) { image, info in
                if let degraded = info?[PHImageResultIsDegradedKey] as? Bool, degraded { return }
                continuation.resume(returning: image)
            }
        }
    }

    private func deleteSelected() {
        let ids = selectedIDs
        let allAssets = photoManager.groups.flatMap { $0.assets }
        let assets = allAssets.filter { ids.contains($0.localIdentifier) }
        Task {
            let ok = await photoManager.moveToTrash(assets)
            if ok {
                exitSelectMode()
                await photoManager.loadPhotos()
                await photoManager.loadTrash()
            } else {
                errorMessage = "删除失败，请检查照片访问权限"
            }
        }
    }

    // MARK: - 权限视图
    private var requestView: some View {
        VStack(spacing: 20) {
            Image(systemName: "photo.stack").font(.system(size: 64)).foregroundStyle(.blue)
            Text("按时间整理你的照片").font(.title2.weight(.bold))
            Text("需要访问照片，才能按拍摄日期把照片分组展示。照片只在本机处理，不会上传。")
                .font(.body).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).padding(.horizontal, 32)
            Button { Task { await photoManager.requestAuthorization() } } label: {
                Text("允许访问照片").fontWeight(.semibold)
            }
            .buttonStyle(.borderedProminent).controlSize(.large)
        }
    }

    private var deniedView: some View {
        VStack(spacing: 16) {
            Image(systemName: "lock.shield").font(.system(size: 56)).foregroundStyle(.orange)
            Text("无法访问照片").font(.title2.weight(.bold))
            Text("请到 设置 → 隐私与安全性 → 照片 中，把「时光相册」设为允许访问全部照片。")
                .font(.body).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).padding(.horizontal, 32)
        }
    }
}

/// 从看图页传给根视图的信息面板请求，脱离大图的缩放转场独立呈现。
struct PhotoInfoRequest: Identifiable {
    let id: String
    let asset: PHAsset
    let placeName: String

    init(asset: PHAsset, placeName: String) {
        self.id = asset.localIdentifier
        self.asset = asset
        self.placeName = placeName
    }
}

/// 记录各日期分组相对滚动视口顶部的位置，用于计算置顶日期。
struct AlbumSectionOffsetKey: PreferenceKey {
    static let defaultValue: [String: CGFloat] = [:]
    static func reduce(value: inout [String: CGFloat], nextValue: () -> [String: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

/// 滑动多选时用于把触点映射到具体照片格子。
struct GridCellFramesKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}
