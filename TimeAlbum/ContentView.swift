import SwiftUI
import Photos
import UIKit
import Combine
import Foundation

struct ContentView: View {
    @StateObject private var photoManager = PhotoManager()
    @State private var navPath: [PhotoRoute] = []
    @Namespace private var photoNamespace

    /// 看图页路由（用 NavigationStack push，配合 iOS 18 原生缩放转场）
    ///
    /// 路由值里**不再携带 assetIDs 数组**。以前每次点击都要把全库
    /// （几千到几万条）照片 ID 拼进路由值，NavigationStack 会对路由做哈希比较，
    /// 结果就是「点一下要等一拍」、转场起手发涩。现在只带位置信息，
    /// 列表从 PhotoManager 的缓存里取。
    struct PhotoRoute: Hashable {
        let groupID: String
        let index: Int
        let sourceID: String
        /// 每次点击都生成新的标识。
        /// 之前用 groupID + index 自定义 Equatable，同一张照片第二次点击时
        /// 新旧路由值相等，SwiftUI 认为「没有变化」就不会再 push，
        /// 表现就是退出大图后、或切过标签再回来，点图片毫无反应。
        /// 加上 nonce 后每次点击都是新值，必定重新进入。
        let nonce = UUID()
    }

    // 底部标签：0 = 相册, 1 = 相簿, 2 = 回收站（系统 TabView，标签栏原生液态玻璃）
    @State private var selectedTab: Int = 0

    // 多选状态
    @State private var selectMode = false
    @State private var selectedIDs: Set<String> = []
    @State private var showAddToAlbum = false
    @State private var showMultiShare = false
    @State private var showSearch = false
    @State private var multiShareItems: [Any] = []
    @State private var showMultiDeleteConfirm = false
    @State private var errorMessage: String?
    @State private var infoRequest: PhotoInfoRequest?
    @State private var isPreparingShare = false
    @State private var pendingDeleteGroupID: String?

    // 收藏角标：大图里收藏/取消后通过通知刷新，不用退出重进才更新
    @State private var favoriteIDs: Set<String> = FavoritesStore.load()

    // 首次启动的四屏引导
    @AppStorage(TAKeys.welcomeSeen) private var welcomeSeen = false
    @State private var showWelcome = false

    // 分组总大小缓存：按需异步计算，避免读取照片库时同步遍历所有资源
    @State private var groupSizes: [String: Int64] = [:]

    // 滑动多选：记录拖动起点状态和已经经过的格子，避免来回滑动反复切换。
    @State private var selectionDragActive = false
    @State private var selectionAnchorID: String?
    @State private var selectionBaseline = Set<String>()
    @State private var selectionDragShouldSelect = true
    @State private var selectionDragPoint: CGPoint?
    @State private var selectionDragStart: CGPoint?
    @State private var selectionAnchorIndex: Int?
    @State private var gridCellFrames: [String: CGRect] = [:]

    // 捏合缩放缩略图：列数 3~8
    // gridColumns 是「已确认」的列数，pinchDelta 是手势进行中的实时倍数。
    // 手势过程中用两者相除得到实时列数，松手才把结果写回 gridColumns，
    // 这样连续捏合不会累加漂移。
    @State private var gridColumns: Int = 5
    @GestureState private var pinchDelta: CGFloat = 1

    /// 实时显示的列数（手势进行中会变，松手后回到 gridColumns）
    private var displayColumns: Int {
        let raw = Double(gridColumns) / Double(max(0.2, pinchDelta))
        return max(3, min(8, Int(raw.rounded())))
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

    // 设置项
    @AppStorage(TAKeys.columns) private var settingColumns = 5
    @AppStorage(TAKeys.showDuration) private var showDuration = true
    @AppStorage(TAKeys.splashSource) private var splashSource = 0
    @AppStorage(TAKeys.splashAssetID) private var splashAssetID = ""
    @AppStorage(TAKeys.splashEnabled) private var splashEnabled = true
    @AppStorage(TAKeys.mainBlur) private var mainBlur = true
    @AppStorage(TAKeys.mainSource) private var mainSource = 0
    @AppStorage(TAKeys.mainAssetID) private var mainAssetID = ""

    // 启动遮罩
    @State private var showSplash = true

    // 时间索引条拖动状态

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
        .sheet(isPresented: $showAddToAlbum) {
            AddToAlbumSheet(assets: selectedAssets)
        }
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
        // 用系统 alert：从中心弹出、有原生弹簧转场，按钮也是系统红色 destructive
        .alert("移到最近删除？", isPresented: $showMultiDeleteConfirm) {
            Button("删除 \(selectedIDs.count) 张", role: .destructive) { deleteSelected() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("照片会移到「最近删除」，可在回收站恢复。")
        }
        .alert("删除这一组？", isPresented: Binding(
            get: { pendingDeleteGroupID != nil },
            set: { if !$0 { pendingDeleteGroupID = nil } }
        )) {
            Button("移到最近删除", role: .destructive) { deletePendingGroup() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("整组照片会移到「最近删除」，可在回收站恢复。")
        }
        // 首次启动：等启动遮罩退场后再淡入四屏引导。
        // 用整屏 overlay 而不是 fullScreenCover：cover 会被单独塞进一个
        // presentation 容器，宽度偶尔不是屏幕宽度，导致左右切边；overlay 直接吃父视图尺寸。
        .overlay {
            if showWelcome {
                WelcomeView(photoManager: photoManager) {
                    welcomeSeen = true
                    withAnimation(.easeInOut(duration: 0.3)) { showWelcome = false }
                }
                .transition(.opacity)
                .zIndex(40)
            }
        }
        .onChange(of: showSplash) { _, value in
            guard !value, !welcomeSeen else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { showWelcome = true }
        }
        .onReceive(NotificationCenter.default.publisher(for: .taShowWelcome)) { _ in
            showWelcome = true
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
        .onAppear {
            favoriteIDs = FavoritesStore.load()
            gridColumns = settingColumns
            if !splashEnabled { showSplash = false }
            // 老版本存在本地的收藏，一次性写进系统相册
            photoManager.migrateLocalFavoritesToSystemIfNeeded()
            // 启动遮罩关掉的情况，onChange 不会触发，这里补一次
            if !showSplash && !welcomeSeen {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { showWelcome = true }
            }
        }
        .onChange(of: settingColumns) { _, newValue in
            withAnimation(.snappy(duration: 0.22)) { gridColumns = newValue }
        }
        // 启动遮罩：照片读完就淡出，最少停留 0.9 秒、最多 2 秒
        .overlay {
            if showSplash && splashEnabled {
                SplashView(asset: splashBackdropAsset)
                    .transition(.opacity)
                    .zIndex(20)
            }
        }
        .task {
            try? await Task.sleep(nanoseconds: 900_000_000)
            var ticks = 0
            while showSplash && ticks < 11 {
                if !photoManager.groups.isEmpty { break }
                try? await Task.sleep(nanoseconds: 100_000_000)
                ticks += 1
            }
            try? await Task.sleep(nanoseconds: 120_000_000)
            hideSplash()
        }
        .onReceive(NotificationCenter.default.publisher(for: .favoritesChanged)) { _ in
            favoriteIDs = FavoritesStore.load()
        }
        // 切换标签时退出多选，避免多选状态残留到别的 tab
        .onChange(of: selectedTab) { _, newValue in
            if newValue != 0 {
                if selectMode { exitSelectMode() }
                // 离开相册标签时清空导航栈，避免残留路由挡住下一次进入
                navPath.removeAll()
            }
        }
    }

    /// 主界面背景底图：设置里选了「自定义图片」就用那张，否则用最近一张照片
    private var mainBackdropAsset: PHAsset? {
        if mainSource == 1, !mainAssetID.isEmpty,
           let custom = PHAsset.fetchAssets(withLocalIdentifiers: [mainAssetID], options: nil).firstObject {
            return custom
        }
        return photoManager.allAssets.first
    }

    /// 多选里的照片（按选中顺序无所谓，PhotoKit 只认 asset）
    private var selectedAssets: [PHAsset] {
        guard !selectedIDs.isEmpty else { return [] }
        var result: [PHAsset] = []
        for group in photoManager.groups {
            for asset in group.assets where selectedIDs.contains(asset.localIdentifier) {
                result.append(asset)
            }
        }
        return result
    }

    /// 启动遮罩的底图：设置里选了「自定义图片」就用那张，否则用最近一张照片
    private var splashBackdropAsset: PHAsset? {
        if splashSource == 1, !splashAssetID.isEmpty,
           let custom = PHAsset.fetchAssets(withLocalIdentifiers: [splashAssetID], options: nil).firstObject {
            return custom
        }
        return photoManager.allAssets.first
    }

    private func hideSplash() {
        guard showSplash else { return }
        withAnimation(.easeOut(duration: 0.52)) { showSplash = false }
    }

    /// 大图页的数据源：优先用缓存的扁平列表；后台刷新时缓存可能刚好为空，
    /// 再兜底 fetch 一次，避免 push 出「没有照片了」的空页。
    private func resolvedDetailAssets() -> [PHAsset] {
        let cached = photoManager.allAssets
        if !cached.isEmpty { return cached }
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.predicate = NSPredicate(
            format: "(mediaType == %d OR mediaType == %d)",
            PHAssetMediaType.image.rawValue,
            PHAssetMediaType.video.rawValue
        )
        let fetched = PHAsset.fetchAssets(with: options)
        var arr: [PHAsset] = []
        fetched.enumerateObjects { item, _, _ in arr.append(item) }
        let excluded = Set(photoManager.trashedPhotos.map { $0.id })
        return arr.filter { !excluded.contains($0.localIdentifier) }
    }

    // MARK: - 系统原生 TabView
    //
    // 之前是自绘的 HStack + Capsule + glassEffect —— 虽然调的是系统玻璃材质 API，
    // 但形态、高亮、滚动行为都是自己写的，所以看起来「不像官方的」。
    // 换成系统 TabView 后：底栏由系统绘制（真液态玻璃、选中项系统高亮），
    // 滚动时按 iOS 26 的 tabBarMinimizeBehavior 自动收起，和「照片」App 一致。
    private var mainTabView: some View {
        TabView(selection: $selectedTab) {
            NavigationStack(path: $navPath) {
                albumPage
                    .navigationDestination(for: PhotoRoute.self) { route in
                        // 直接取缓存的扁平列表（O(1)），不再现场遍历分组。
                        // 兜底 fetch 移到了 resolvedDetailAssets()：ViewBuilder 闭包里
                        // 不允许 var / 赋值等命令式语句（编译错误 type '()' cannot conform to 'View'）。
                        PhotoDetailView(
                            assets: resolvedDetailAssets(), startIndex: route.index,
                            transitionID: route.sourceID, namespace: photoNamespace,
                            onPhotosChanged: { Task { await photoManager.loadPhotos() } },
                            onMoveToTrash: { assets in await photoManager.moveToTrash(assets) },
                            infoRequest: $infoRequest
                        )
                        .navigationBarBackButtonHidden(true)
                    }
                    .toolbar(.hidden, for: .navigationBar)
            }
            // 底栏（系统 TabView）常态显示，只有进入大图时由 PhotoDetailView 自行隐藏。
            // 这里以前写了「多选或看图时 hidden」的条件，条件恢复时会卡在 hidden，
            // 导致相册页底栏整块消失。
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
                // 标题由 TrashView 自己管（多选时要变成「已选 N 项」）
                TrashView(photoManager: photoManager)
            }
            .tabItem { Label("回收站", systemImage: "trash") }
            .badge(photoManager.trashedPhotos.count)
            .tag(2)

            NavigationStack {
                SettingsView()
            }
            .tabItem { Label("设置", systemImage: "gearshape") }
            .tag(3)
        }
        // 系统一旦判定下滑就立刻收，没有灵敏度阈值可调；
        // 干脆常驻，避免「刚滑一下就没了」。
        .tabBarMinimizeBehavior(.never)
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
        // 模糊背景必须放在这一页的内部 ZStack 最底层：
        // TabView 每页自带不透明的 systemBackground，挂在外层 .background 上会被整层盖掉。
        ZStack(alignment: .bottom) {
            MainBlurBackground(asset: mainBackdropAsset)
                .ignoresSafeArea()
            photoGrid
                .overlay(alignment: .bottom) {
                    if selectMode {
                        multiSelectBar
                            .padding(.horizontal, 14)
                            // 多选时底部标签栏会收起，这条工具条就是最底下的东西，
                            // 只需留一点安全区呼吸，不再让 88pt 的 TabView 高度把它顶上去。
                            .padding(.bottom, 10)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
        }
            // 多选时、或者已经进到全屏大图时，把「相册 / 相簿 / 回收站」整条底栏收掉。
            // 这里用 navPath 判断而不是只靠 PhotoDetailView 里的 .toolbar(.hidden)，
            // 因为 iOS 26 的 TabView 在 zoom 转场期间会把手势里的隐藏丢掉，底栏会闪回来。
            .toolbar(selectMode || !navPath.isEmpty ? .hidden : .visible, for: .tabBar)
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
        // 每个按钮的 label 都撑满整条药丸的高度和四分之一宽度，并显式给 contentShape，
        // 这样点在图标旁边、图标上方、按钮之间的空白都能命中，也不会穿透到底下的照片格子。
        // 之前 label 只有一个 VStack（图标+文字那么大），能点的区域约 30×40pt，必须"精准点"。
        HStack(spacing: 0) {
            Button { exitSelectMode() } label: {
                VStack(spacing: 4) {
                    Image(systemName: "xmark").font(.title3)
                    Text("取消").font(.caption2)
                }
                .multiSelectHitArea()
            }
            .buttonStyle(.plain)

            Button { shareSelected() } label: {
                VStack(spacing: 4) {
                    if isPreparingShare {
                        ProgressView().font(.title3)
                    } else {
                        Image(systemName: "square.and.arrow.up").font(.title3)
                    }
                    Text(isPreparingShare ? "准备中" : "分享").font(.caption2)
                }
                .multiSelectHitArea()
            }
            .buttonStyle(.plain)
            .disabled(selectedIDs.isEmpty || isPreparingShare)

            Button { showAddToAlbum = true } label: {
                VStack(spacing: 4) {
                    Image(systemName: "folder.badge.plus").font(.title3)
                    Text("加入相簿").font(.caption2)
                }
                .multiSelectHitArea()
            }
            .buttonStyle(.plain)
            .disabled(selectedIDs.isEmpty)

            Button { showMultiDeleteConfirm = true } label: {
                VStack(spacing: 4) {
                    Image(systemName: "trash").font(.title3)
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
        .padding(.horizontal, 12)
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
                    ScrollViewReader { scrollProxy in
                    ScrollView {
                        LazyVStack(spacing: 26) {
                            ForEach(groupedPhotos) { group in
                                daySection(group, totalWidth: usableWidth)
                                    .id(group.id)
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
                        .padding(.top, 6)
                        .padding(.bottom, 170)
                    }
                    .coordinateSpace(name: "albumScroll")
                    // 右侧只留系统自带那根滚动滑块
                    .scrollIndicators(.visible)
                    // 拖选时格子和手指都用这一套坐标系，滚动时两边同步位移，
                    // 不会再出现「点在上半屏、选中下半屏」的错位。
                    .coordinateSpace(name: "albumGrid")
                    .refreshable {
                        // 和系统照片一致：在相册顶部往下拉即可刷新
                        await photoManager.loadPhotos()
                        await photoManager.loadTrash()
                        await photoManager.loadAlbums()
                    }
                    .onPreferenceChange(GridCellFramesKey.self) { gridCellFrames = $0 }
                    .onPreferenceChange(AlbumSectionOffsetKey.self) { offsets in
                        updateVisibleSection(offsets)
                    }
                    .simultaneousGesture(pinchGesture)
                    // 顶栏用 safeAreaInset 挂到滚动视图上：
                    // ① 它自己落在状态栏下方，不会压住时间、信号、灵动岛；
                    // ② 滚动内容自动让出这段高度，而不是被一条硬边切断；
                    // ③ 内容从玻璃胶囊底下穿过去滚动，和系统「照片」一致。
                    .safeAreaInset(edge: .top, spacing: 0) {
                        albumTopBar
                            .padding(.top, 4)
                            .background(alignment: .top) {
                                // 渐隐背景往上铺到状态栏底下，状态栏和顶栏是同一块底色
                                topBarFade.ignoresSafeArea(edges: .top)
                            }
                    }
                    }   // ScrollViewReader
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
                gridColumns = max(3, min(8, target))
            }
    }

    // MARK: - 顶部浮动工具条 + 底部分类栏

    /// 顶部工具条：日期与右侧按钮统一为同一种圆形/胶囊玻璃，带细轮廓与淡投影。
    private var albumTopBar: some View {
        HStack(spacing: 8) {
            if selectMode {
                // 多选态：不再是一整条大胶囊，改成左右两颗独立的液态玻璃按钮，
                // 中间只留「已选 N 张」这行字，跟系统照片的多选态观感更接近。
                HStack(spacing: 10) {
                    Button { exitSelectMode() } label: {
                        Text("取消")
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal, 18)
                            .frame(height: 44)
                        .liquidGlass(Capsule(), interactive: true)
                        .overlay {
                            Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.6)
                        }
                        .shadow(color: .black.opacity(0.10), radius: 6, y: 2)
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)

                    Spacer(minLength: 4)

                    Text("已选 \(selectedIDs.count) 张")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)

                    Spacer(minLength: 4)

                    Button { toggleSelectAll() } label: {
                        Text(allIdsSelected ? "取消全选" : "全选")
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal, 16)
                            .frame(height: 44)
                            .liquidGlass(Capsule(), interactive: true)
                            .overlay {
                                Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.6)
                            }
                            .shadow(color: .black.opacity(0.10), radius: 6, y: 2)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            } else {
                // 时间：与右侧按钮同一套材质、同一高度
                // 点一下循环切换 日 → 月 → 年 → 全部（替代原来底部那排「年 月 日 全部」）
                Button { cycleGroupMode() } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(groupMode.rawValue)
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2.5)
                            .background(Capsule().fill(Color.accentColor))
                            .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 2 }
                        Text(visibleGroup.map { sectionTitle(for: $0) } ?? "")
                            .font(.system(size: 20, weight: .bold))
                        if groupMode == .day {
                            Text(visibleGroup?.weekday ?? "")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.horizontal, 16)
                    .frame(height: 44)
                    .liquidGlass(Capsule(), interactive: true)
                    .overlay {
                        Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.6)
                    }
                    .shadow(color: .black.opacity(0.10), radius: 6, y: 2)
                }
                .buttonStyle(.plain)

                Spacer(minLength: 6)

                // 搜索 / 刷新 / 选择：统一圆形玻璃按钮
                // 三颗放进同一个 GlassEffectContainer：玻璃状态由系统统一管理，
                // 以前各自独立挂 interactive 玻璃，反复点几次后系统手势会残留，
                // 表现就是「点一会儿后右上角按钮点不动了」。
                LiquidGlassGroup(spacing: 8) {
                    HStack(spacing: 8) {
                        CircleGlassButton(system: "magnifyingglass", size: 44) {
                            showSearch = true
                        }
                        CircleGlassButton(system: "arrow.clockwise", size: 44) {
                            Task {
                                await photoManager.loadPhotos()
                                await photoManager.loadTrash()
                                await photoManager.loadAlbums()
                            }
                        }
                        CircleGlassButton(system: "checkmark.circle", size: 44) {
                            enterSelectMode(with: nil)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 2)
        .padding(.bottom, 8)
        // 整条工具条都要吃掉点击：以前按钮之间的空白没有命中区，
        // 点「搜索 / 选择」时手指稍偏就会穿透到底下的照片上（误进大图）
        .background(Color.clear.contentShape(Rectangle()))
        .contentShape(Rectangle())
    }

    /// 点日期胶囊：日 → 月 → 年 → 全部 → 日 循环
    private func cycleGroupMode() {
        let order: [GroupMode] = [.day, .month, .year, .all]
        guard let idx = order.firstIndex(of: groupMode) else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        withAnimation(.snappy(duration: 0.26)) {
            groupMode = order[(idx + 1) % order.count]
        }
    }

    /// 顶部渐隐：只负责让滚动内容自然淡出。
    /// 视觉主体交给玻璃胶囊，这里不再用 `.ultraThinMaterial`（那块灰白底就是廉价感来源）。
    private var topBarFade: some View {
        LinearGradient(
            stops: [
                .init(color: Color(uiColor: .systemBackground).opacity(0.62), location: 0),
                .init(color: Color(uiColor: .systemBackground).opacity(0.36), location: 0.55),
                .init(color: Color(uiColor: .systemBackground).opacity(0), location: 1)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .frame(height: 96)
        .allowsHitTesting(false)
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

    private func daySection(_ group: PhotoDayGroup, totalWidth: CGFloat) -> some View {
        let cols = displayColumns
        let spacing: CGFloat = 1.5
        // 精确格子边长：总宽减去列间距后均分
        let cellSize = max(1, (totalWidth - spacing * CGFloat(cols - 1)) / CGFloat(cols))

        return VStack(alignment: .leading, spacing: 10) {
            // 每组都保留标题行：除了日期/星期，还显示「N 张 / 总大小」和更多菜单。
            // 第一组不再隐藏，与系统照片一致（顶栏显示当前组，列表显示完整分组信息）。
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(sectionTitle(for: group)).font(.title3.weight(.semibold))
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
                Text(groupSizeText(group))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Menu {
                    Button {
                        let ids = Set(group.assets.map { $0.localIdentifier })
                        if ids.isSubset(of: selectedIDs) {
                            selectedIDs.subtract(ids)
                        } else {
                            selectedIDs.formUnion(ids)
                        }
                    } label: {
                        Label("全选 / 取消全选", systemImage: "checkmark.circle")
                    }
                    Button {
                        share(assets: group.assets)
                    } label: {
                        Label("分享这一组", systemImage: "square.and.arrow.up")
                    }
                    Button(role: .destructive) {
                        pendingDeleteGroupID = group.id
                    } label: {
                        Label("移到最近删除", systemImage: "trash")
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
        // 总大小按需算，且结果跨刷新复用（PhotoSizeCache 内部带缓存）。
        // 以前这里的 id 带着 groupsVersion，照片库一变就把每一组重新统计一遍，
        // 那是「划着划着突然卡一下」的主要来源之一。
        .task(id: "\(group.id)-\(group.assets.count)") {
            if let hit = groupSizes[group.id], hit > 0 { return }
            let bytes = await PhotoSizeCache.shared.size(
                key: "\(group.id)-\(group.assets.count)",
                assets: group.assets
            )
            groupSizes[group.id] = bytes
        }
    }

    private func groupSizeText(_ group: PhotoDayGroup) -> String {
        guard let bytes = groupSizes[group.id], bytes > 0 else {
            return "\(group.assets.count) 张"
        }
        return "\(group.assets.count) 张 / \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))"
    }

    /// PHAssetResource 的文件大小读取放到后台，避免主线程被大批量资源遍历卡住。
    private nonisolated static func computeGroupSize(_ assets: [PHAsset]) async -> Int64 {
        await Task.detached(priority: .utility) {
            var total: Int64 = 0
            for asset in assets {
                let resources = PHAssetResource.assetResources(for: asset)
                let resource = resources.first(where: {
                    $0.type == .fullSizePhoto || $0.type == .fullSizeVideo
                        || $0.type == .photo || $0.type == .video
                }) ?? resources.first
                // PHAssetResource 没有公开的 fileSize 属性，只能用 KVC 读取
                if let resource,
                   let size = resource.value(forKey: "fileSize") as? NSNumber {
                    total += size.int64Value
                }
            }
            return total
        }.value
    }

    /// 单个缩略图。
    /// 普通模式：轻点进大图，长按进入多选并选中这一张（和系统「照片」一致）。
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
                            // 和手势用同一个命名坐标系，滚动时两边一起位移
                            value: [asset.localIdentifier: proxy.frame(in: .named("albumGrid"))]
                        )
                    }
                }
                // 多选时用 simultaneousGesture：横着拖 → 选行；竖着拖 → 照常滚动列表，
                // 不会因为手指压在缩略图上就滚不动，也不会顺手误选一片。
                // 长按 0.18s 才进入框选；手指一移动超过 16pt 就判失败，
                // 所以单纯的上下滑动只会滚动列表、不会误选
                .simultaneousGesture(selectionDragGesture(for: asset))
                .simultaneousGesture(quickRowSelectionGesture(for: asset))
        } else {
            // 这里原来用 Button + onLongPressGesture：Button 自己的点击手势会吃掉长按，
            // 在 ScrollView / LazyVGrid 里尤其明显，所以「长按选中」一直不生效。
            // 改成纯手势：轻点进大图，长按进入多选（0.35s 起手，给一次触感）。
            face
                .contentShape(Rectangle())
                .onTapGesture {
                    guard !selectMode else { return }
                    openPhoto(asset, in: group)
                }
                .onLongPressGesture(minimumDuration: 0.35, maximumDistance: 16) {
                    guard !selectMode else { return }
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                        enterSelectMode(with: asset.localIdentifier)
                    }
                }
                // 转场源也声明成圆角，放大那一瞬间不会先出现一个方角再变圆
                .matchedTransitionSource(id: asset.localIdentifier, in: photoNamespace) { source in
                    source.clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                }
        }
    }

    private func thumbnailFace(asset: PHAsset, size: CGFloat) -> some View {
        let isSelected = selectedIDs.contains(asset.localIdentifier)
        let isLive = asset.mediaSubtypes.contains(.photoLive)
        // 直接用系统「照片」里的收藏状态，App 里收藏 = 系统里收藏
        let isFavorite = asset.isFavorite || favoriteIDs.contains(asset.localIdentifier)
        let isVideo = asset.mediaType == .video

        return ZStack {
            PhotoThumbnailView(asset: asset)
                .frame(width: size, height: size)
                .clipped()

            // 左上角：Live Photo / 收藏标记，和系统照片一样不挡画面主体
            VStack(alignment: .leading, spacing: 3) {
                if isLive {
                    Text("LIVE")
                        .font(.system(size: 8, weight: .heavy))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 3)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(.black.opacity(0.52)))
                }
                if isFavorite {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(3)
                        .background(Circle().fill(.black.opacity(0.46)))
                }
            }
            .padding(4)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            // 右下角：视频时长，例如 0:08 / 12:34
            // 缩略图里视频和照片长得一样，只能靠这个角标区分，所以做得比之前醒目：
            // 字号 9→11、白字加重、底下压一层半透明黑底，深色浅色照片上都看得清。
            if isVideo && showDuration {
                Text(formatDuration(asset.duration))
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.35), radius: 1, y: 0.5)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(.black.opacity(0.45)))
                    .padding(4)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }

            RoundedRectangle(cornerRadius: 3)
                .stroke(isSelected ? Color.blue : Color.clear, lineWidth: 3)

            if selectMode {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? Color.blue : Color.white)
                    .shadow(radius: 2)
                    .padding(6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }
        }
        .frame(width: size, height: size)
    }

    private func formatDuration(_ duration: TimeInterval) -> String {
        let total = max(0, Int(duration.rounded()))
        let hour = total / 3600
        let minute = (total % 3600) / 60
        let second = total % 60
        if hour > 0 {
            return String(format: "%d:%02d:%02d", hour, minute, second)
        }
        return String(format: "%d:%02d", minute, second)
    }

    private func selectionDragGesture(for asset: PHAsset) -> some Gesture {
        // 坐标系必须和格子 frame 采集用的是同一个（albumGrid），
        // 这样滚动到任何位置，手指下方的格子和手指本身都在一起移动。
        //
        // 不再判断方向：以前 `abs(dx) >= abs(dy)` 才起手，竖着划永远选不中；
        // 现在横着竖着都算，手指扫过哪一格就选中哪一格。
        // 必须「先长按、再拖动」才算框选。
        // 原来是纯 DragGesture + simultaneousGesture：手指一上滑，
        // 它和 ScrollView 的滚动同时生效，从锚点格到手指位置整段被选中，
        // 就是「上滑变成误选一片」。长按 0.18s 起手后，单纯的滑动只剩滚动。
        LongPressGesture(minimumDuration: 0.18, maximumDistance: 16)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named("albumGrid")))
            .onChanged { value in
                guard case .second(true, let drag?) = value else { return }
                if !selectionDragActive || selectionDragStart != drag.startLocation {
                    beginSelectionDrag(at: asset.localIdentifier, point: drag.startLocation)
                }
                updateSelectionDrag(at: drag.location)
            }
            .onEnded { _ in endSelectionDrag() }
    }

    /// 横向快划选行：不用先长按，直接横着扫过网格就连续选中。
    /// 只认「横向」这一种：竖向滑动仍然交给 ScrollView 滚动，
    /// 所以多选状态下照样能上下翻页，不会因为手指压在缩略图上就卡住不动。
    private func quickRowSelectionGesture(for asset: PHAsset) -> some Gesture {
        DragGesture(minimumDistance: 18, coordinateSpace: .named("albumGrid"))
            .onChanged { value in
                let dx = abs(value.translation.width)
                let dy = abs(value.translation.height)
                // 竖向为主 → 放给滚动视图，不进入框选
                guard dx > dy * 1.15, dx > 18 else { return }
                if !selectionDragActive || selectionDragStart != value.startLocation {
                    beginSelectionDrag(at: asset.localIdentifier, point: value.startLocation)
                }
                updateSelectionDrag(at: value.location)
            }
            .onEnded { _ in
                endSelectionDrag()
            }
    }

    private func openPhoto(_ asset: PHAsset, in group: PhotoDayGroup) {
        // 直接取缓存的全量列表，不再每次点击都 flatMap 一遍所有分组。
        var allAssets = photoManager.allAssets

        // 后台刷新（照片库变化回调）会把列表整体替换，这一瞬间可能读到空数组。
        // 以前这里直接 return，用户看到的就是「点了没反应」。
        // 兜底直接从 PhotoKit 取一次，排序规则与 PhotoManager.loadPhotos 保持一致。
        if allAssets.isEmpty {
            let options = PHFetchOptions()
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            options.predicate = NSPredicate(
                format: "(mediaType == %d OR mediaType == %d)",
                PHAssetMediaType.image.rawValue,
                PHAssetMediaType.video.rawValue
            )
            let fetched = PHAsset.fetchAssets(with: options)
            var arr: [PHAsset] = []
            arr.reserveCapacity(fetched.count)
            fetched.enumerateObjects { item, _, _ in arr.append(item) }
            let excluded = Set(photoManager.trashedPhotos.map { $0.id })
            allAssets = arr.filter { !excluded.contains($0.localIdentifier) }
        }

        guard let globalIndex = allAssets.firstIndex(where: { $0.localIdentifier == asset.localIdentifier }) else { return }
        navPath.append(PhotoRoute(
            groupID: group.id, index: globalIndex,
            sourceID: asset.localIdentifier
        ))
    }

    /// 拖动时按「阅读顺序上的连续区间」选，和系统照片一致：
    /// 手指从哪一格划到哪一格，中间连续的格子一起选，换行也连着。
    /// 之前用矩形去框，斜着往下划会把整行都带进来（一行 5 张、划两行就是 10 张），
    /// 选中的数量永远比手指划过的多，这就是视频里「一下子 16 张」的来源。
    private var orderedGridIDs: [String] {
        groupedPhotos.flatMap { $0.assets.map { $0.localIdentifier } }
    }

    private func beginSelectionDrag(at id: String, point: CGPoint) {
        selectionDragActive = true
        selectionDragShouldSelect = !selectedIDs.contains(id)
        selectionAnchorID = id
        selectionDragStart = point
        selectionDragPoint = point
        selectionBaseline = selectedIDs
        selectionAnchorIndex = orderedGridIDs.firstIndex(of: id)
        applySelectionRange(to: point)
    }

    private func endSelectionDrag() {
        selectionDragActive = false
        selectionAnchorID = nil
        selectionDragPoint = nil
        selectionDragStart = nil
        selectionAnchorIndex = nil
        selectionBaseline.removeAll()
    }

    /// 手指当前位置最接近的那一格（用格子中心距离，落在间隙里也不会跳格）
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

    /// 进入多选：由导航栏「选择」按钮调用，`with` 为空时不预选任何一张
    private func enterSelectMode(with id: String?) {
        selectMode = true
        if let id { selectedIDs.insert(id) }
    }
    private func exitSelectMode() {
        selectMode = false
        selectedIDs.removeAll()
        endSelectionDrag()
    }
    private func toggleSelection(_ id: String) {
        if selectedIDs.contains(id) { selectedIDs.remove(id) } else { selectedIDs.insert(id) }
    }

    /// 顶部「全选 / 取消全选」用：当前是否已经把相册里所有照片都选上了
    private var allIdsSelected: Bool {
        let all = photoManager.groups.flatMap { $0.assets.map { $0.localIdentifier } }
        return !all.isEmpty && selectedIDs.count >= all.count
    }

    /// 全选与取消全选共用一个入口，按钮文案随状态切换
    private func toggleSelectAll() {
        if allIdsSelected {
            selectedIDs.removeAll()
        } else {
            selectedIDs = Set(photoManager.groups.flatMap { $0.assets.map { $0.localIdentifier } })
        }
    }

    private func shareSelected() {
        let ids = Array(selectedIDs)
        let result = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        var assets: [PHAsset] = []
        result.enumerateObjects { asset, _, _ in assets.append(asset) }
        share(assets: assets)
    }

    /// 多选和「分组更多 → 分享这一组」共用同一套导出逻辑。
    private func share(assets: [PHAsset]) {
        guard !assets.isEmpty, !isPreparingShare else { return }
        isPreparingShare = true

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

    private func deletePendingGroup() {
        guard let id = pendingDeleteGroupID,
              let group = groupedPhotos.first(where: { $0.id == id }) else {
            pendingDeleteGroupID = nil
            return
        }
        pendingDeleteGroupID = nil
        Task {
            let ok = await photoManager.moveToTrash(group.assets)
            if ok {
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

extension Notification.Name {
    /// 设置页里点「重新观看引导」
    static let taShowWelcome = Notification.Name("TimeAlbum.showWelcome")
    /// 大图里收藏/取消收藏后，通知相册网格刷新角标
    static let favoritesChanged = Notification.Name("TimeAlbum.favoritesChanged")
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
