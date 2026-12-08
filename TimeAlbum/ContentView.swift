import SwiftUI
import Photos

struct ContentView: View {
    @StateObject private var photoManager = PhotoManager()
    @State private var photoRoute: PhotoRoute?
    @Namespace private var photoNamespace
    /// 底部标签栏的玻璃命名空间：选中胶囊在这个空间里做「融合/分裂」过渡
    @Namespace private var glassNamespace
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
    // 底部标签：0 = 相册, 1 = 相簿, 2 = 回收站（原地切换，不 push 新页面）
    @State private var selectedTab: Int = 0

    // 多选状态
    @State private var selectMode = false
    @State private var selectedIDs: Set<String> = []
    @State private var showMultiShare = false
    @State private var showSearch = false
    @State private var multiShareItems: [Any] = []
    @State private var showMultiDeleteConfirm = false
    @State private var errorMessage: String?

    // 捏合缩放缩略图：列数 2~8（系统相册同款手感）
    @State private var gridColumns: Int = 4
    @State private var pinchBaseColumns: Int = 4

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 2), count: gridColumns)
    }

    var body: some View {
        NavigationStack {
            Group {
                switch photoManager.authorizationStatus {
                case .authorized, .limited:
                    // 按 tab 原地切换内容，底部标签栏始终固定
                    tabContent
                case .notDetermined:
                    requestView
                default:
                    deniedView
                }
            }
            .navigationDestination(item: $photoRoute) { route in
                let assets = route.assetIDs.compactMap { id in
                    photoManager.groups.flatMap { $0.assets }.first { $0.localIdentifier == id }
                }
                PhotoDetailView(
                    assets: assets, startIndex: route.index,
                    transitionID: route.sourceID, namespace: photoNamespace,
                    onPhotosChanged: { Task { await photoManager.loadPhotos() } },
                    onMoveToTrash: { assets in await photoManager.moveToTrash(assets) }
                )
                .navigationBarBackButtonHidden(true)
            }
            .navigationTitle(navTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if selectMode && selectedTab == 0 {
                        Button("取消") { exitSelectMode() }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if selectMode && selectedTab == 0 {
                        Button("全选") {
                            selectedIDs = Set(photoManager.groups.flatMap { $0.assets.map { $0.localIdentifier } })
                        }
                    } else if selectedTab == 0 &&
                                (photoManager.authorizationStatus == .authorized ||
                                 photoManager.authorizationStatus == .limited) {
                        HStack(spacing: 16) {
                            Button { showSearch = true } label: {
                                Image(systemName: "magnifyingglass")
                            }
                            Button {
                                Task { await photoManager.loadPhotos(); await photoManager.loadTrash(); await photoManager.loadAlbums() }
                            } label: { Image(systemName: "arrow.clockwise") }
                        }
                    }
                }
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
        .overlay(alignment: .bottom) {
            // photoRoute != nil 表示正在看大图（已 push），此时不能盖标签栏
            if photoRoute != nil {
                EmptyView()
            } else if selectMode && selectedTab == 0 {
                multiSelectBar
                    .padding(.horizontal, 16)
                    .padding(.bottom, 20)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if photoManager.authorizationStatus == .authorized ||
                        photoManager.authorizationStatus == .limited {
                liquidTabBar
                    .padding(.horizontal, 24)
                    .padding(.bottom, 20)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.3), value: selectMode)
        .animation(.snappy(duration: 0.28), value: selectedTab)
        .animation(.easeInOut(duration: 0.2), value: photoRoute)
    }

    private var navTitle: String {
        if selectedTab == 1 { return "全部相簿" }
        if selectedTab == 2 { return "最近删除" }
        return selectMode ? "已选择 \(selectedIDs.count) 张" : "时光相册"
    }

    // MARK: - 按 tab 原地切换内容
    @ViewBuilder
    private var tabContent: some View {
        if selectedTab == 0 {
            photoGrid
        } else if selectedTab == 1 {
            AlbumsView(photoManager: photoManager)
        } else {
            TrashView(photoManager: photoManager)
        }
    }

    // MARK: - 底部标签栏（系统原生 Liquid Glass）
    //
    // 用 GlassEffectContainer + glassEffect 拿到的是系统那套真玻璃：
    // 背景会有真实折射和边缘高光，按下时玻璃鼓起，切换标签时选中胶囊和底栏玻璃
    // 会像液滴一样融合再分开 —— 就是 iOS 26/27 控制中心那种手感。
    private var liquidTabBar: some View {
        LiquidGlassGroup(spacing: 10) {
            HStack(spacing: 2) {
                tabButton(icon: "photo.stack", title: "相册", tab: 0)
                tabButton(icon: "square.stack.3d.up", title: "相簿", tab: 1)
                tabButton(icon: "trash", title: "回收站", tab: 2,
                          badge: photoManager.trashedPhotos.count)
            }
            .padding(.horizontal, 8)
            .frame(height: 64)
            .liquidGlass(Capsule(), interactive: true)
        }
    }

    private func tabButton(icon: String, title: String, tab: Int, badge: Int = 0) -> some View {
        let isOn = selectedTab == tab
        return Button {
            if selectMode { exitSelectMode() }
            withAnimation(.snappy(duration: 0.28)) { selectedTab = tab }
        } label: {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 19, weight: isOn ? .semibold : .regular))
                    .overlay(alignment: .topTrailing) {
                        if badge > 0 {
                            Text("\(badge)")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(3)
                                .background(Color.red, in: Circle())
                                .offset(x: 10, y: -8)
                        }
                    }
                Text(title)
                    .font(.system(size: 10, weight: isOn ? .semibold : .regular))
            }
            .foregroundStyle(isOn ? Color.accentColor : Color.primary.opacity(0.7))
            .frame(minWidth: 76, maxWidth: .infinity)
            .frame(height: 52)
            .background {
                // 选中态是一块独立的小玻璃，和底栏同处一个容器，
                // 切换标签时就靠 glassEffectID 换来那一下液态流动。
                if isOn {
                    Capsule()
                        .fill(Color.accentColor.opacity(0.10))
                        .padding(.vertical, 2)
                        .liquidGlass(Capsule(), interactive: true)
                        .liquidGlassID("tab-\(tab)", in: glassNamespace)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: - 多选底部药丸栏（液态玻璃）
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
                    Image(systemName: "square.and.arrow.up").font(.title3)
                    Text("分享").font(.caption2)
                }
            }
            .disabled(selectedIDs.isEmpty)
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
                ScrollView {
                    LazyVStack(spacing: 26) {
                        ForEach(photoManager.groups) { group in
                            daySection(group)
                        }
                    }
                    .padding(.horizontal, 2)
                    .padding(.top, 10)
                    .padding(.bottom, 110)
                }
                // 双指捏合缩放缩略图：捏开放大（列数减少）、捏拢缩小（列数增多）
                .gesture(
                    MagnificationGesture()
                        .onChanged { value in
                            let target = Int(round(Double(pinchBaseColumns) / value))
                            gridColumns = max(2, min(8, target))
                        }
                        .onEnded { _ in
                            // 以本次捏合结束时的列数为下一次的基准，避免连续捏合跳变
                            pinchBaseColumns = gridColumns
                        }
                )
            }
        }
    }

    private func daySection(_ group: PhotoDayGroup) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(group.title).font(.title3.weight(.semibold))
                Text(group.weekday).font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Text("\(group.assets.count) 张").font(.caption).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)

            LazyVGrid(columns: columns, spacing: 2) {
                ForEach(Array(group.assets.enumerated()), id: \.offset) { index, asset in
                    thumbnailView(asset: asset, group: group, index: index)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .padding(.horizontal, 2)
        }
    }

    /// 单个缩略图：单击看大图 / 长按进入多选（勾选框只在多选模式才显示）
    @ViewBuilder
    private func thumbnailView(asset: PHAsset, group: PhotoDayGroup, index: Int) -> some View {
        let isSelected = selectedIDs.contains(asset.localIdentifier)
        ZStack(alignment: .topTrailing) {
            Button {
                if selectMode {
                    toggleSelection(asset.localIdentifier)
                } else {
                    startIndex = index
                    photoRoute = PhotoRoute(
                        groupID: group.id, index: index,
                        assetIDs: group.assets.map { $0.localIdentifier },
                        sourceID: asset.localIdentifier
                    )
                }
            } label: {
                PhotoThumbnailView(asset: asset)
                    .aspectRatio(1, contentMode: .fill)
                    .clipped()
            }
            .buttonStyle(.plain)
            .matchedTransitionSource(id: asset.localIdentifier, in: photoNamespace)
            .overlay(
                RoundedRectangle(cornerRadius: 3)
                    .stroke(isSelected ? Color.blue : Color.clear, lineWidth: 3)
            )

            if selectMode {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? Color.blue : Color.white)
                    .shadow(radius: 2)
                    .padding(6)
            }
        }
        // 长按 0.5 秒才进入多选 —— 在此之前勾选框不会出现
        .onLongPressGesture(minimumDuration: 0.5) {
            if !selectMode { enterSelectMode(with: asset.localIdentifier) }
        }
    }

    private func enterSelectMode(with id: String) {
        selectMode = true
        selectedIDs.insert(id)
    }
    private func exitSelectMode() {
        selectMode = false
        selectedIDs.removeAll()
    }
    private func toggleSelection(_ id: String) {
        if selectedIDs.contains(id) { selectedIDs.remove(id) } else { selectedIDs.insert(id) }
    }

    private func shareSelected() {
        guard !selectedIDs.isEmpty else { return }
        let ids = Array(selectedIDs)
        let result = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        var images: [UIImage] = []
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .fastFormat
        let group = DispatchGroup()
        result.enumerateObjects { asset, _, _ in
            group.enter()
            PHImageManager.default().requestImage(
                for: asset, targetSize: CGSize(width: 600, height: 600),
                contentMode: .aspectFit, options: options
            ) { img, _ in
                if let img { images.append(img) }
                group.leave()
            }
        }
        group.wait()
        multiShareItems = images
        showMultiShare = true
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
