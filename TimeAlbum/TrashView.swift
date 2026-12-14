import SwiftUI
import Photos

/// 回收站：最近删除的照片，可恢复 / 彻底删除
/// 两种视图可切：一行一条的横排列表（默认，看得清删除时间和剩余天数）/ 三列网格（看得快）
/// 点开大图和相册里的大图一样：顶上返回 + 日期胶囊，底下缩略条，左右滑动切照片
struct TrashView: View {
    @ObservedObject var photoManager: PhotoManager
    @State private var errorMessage: String?
    /// 单条「彻底删除」用：先弹系统确认，再彻底删这一张
    @State private var pendingDeleteItem: TrashedPhoto?

    // 多选
    @State private var selectMode = false
    @State private var selectedIDs: Set<String> = []
    // 每行的体积文案：读 fileSize 是同步 PhotoKit 调用，不能在 body 里每帧算
    @State private var sizeTexts: [String: String] = [:]

    // 大图查看器：把当前的回收站列表整份带进去，滑动就能一直看
    /// 大图用 item 方式弹出：过去用 isPresented + 独立数组，cover 会在数组还没写进去时
    /// 先建一次视图，结果打开是纯黑一片（没有图、没有缩略条、标题退回「最近删除」）。
    @State private var viewerPayload: ViewerPayload?
    /// 和主页同一套缩放转场的命名空间
    @Namespace private var viewerNamespace

    /// 网格的列数跟主页共用同一个设置（设置 › 网格 › 列数）
    @AppStorage(TAKeys.columns) private var gridColumnsSetting = 5
    /// 网格可用宽度：先按屏幕估一个，拿到真实宽度再修正
    @State private var gridWidth: CGFloat = UIScreen.main.bounds.width - 6

    private enum Layout: String { case list, grid }
    @AppStorage("ta.trash.layout") private var layoutRaw = Layout.list.rawValue
    private var layout: Layout { Layout(rawValue: layoutRaw) ?? .list }

    var body: some View {
        Group {
            if photoManager.trashedPhotos.isEmpty {
                emptyState
            } else {
                content
            }
        }
        .task {
            #if DEBUG
            // 调试：直接打开第一张的大图（点按坐标不稳定，截图验证用）
            guard ProcessInfo.processInfo.environment["TA_OPEN_TRASH"] == "1", viewerPayload == nil else { return }
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            for _ in 0..<20 {
                if let first = photoManager.trashedPhotos.first { openViewer(first); return }
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
            #endif
        }
        .navigationTitle(selectMode ? "已选 \(selectedIDs.count) 项" : "最近删除")
        .navigationBarTitleDisplayMode(.inline)
        // 多选时把底部「相册 / 相簿 / 回收站」收掉，位置让给还原 / 删除
        // 进大图时也要收底栏（子视图上的 toolbar 隐藏会被这层覆盖，只能在这里一起判断）
        .toolbar(selectMode || viewerPayload != nil ? .hidden : .visible, for: .tabBar)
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
                    HStack(spacing: 16) {
                        // 切换视图：横排一条条 ⇄ 三列网格，选过就记住
                        Button {
                            withAnimation(.snappy(duration: 0.24)) {
                                layoutRaw = (layout == .grid ? Layout.list : Layout.grid).rawValue
                            }
                        } label: {
                            Image(systemName: layout == .grid ? "list.bullet" : "square.grid.2x2")
                                .font(.system(size: 16, weight: .medium))
                        }
                        // 不再直接「清空」：清空是批量彻底删除，风险太大。
                        // 这里只负责进多选，选完再决定还原还是彻底删除
                        Button("多选") { enterSelectMode() }
                    }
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
        // 和主页一样走导航推入 + 系统 zoom 转场：从点中的格子放大进来、退出缩回去。
        // 之前用 fullScreenCover，默认是从屏幕底部往上推，而且自绘返回键在玻璃上点不动。
        .navigationDestination(item: $viewerPayload) { payload in
            TrashViewer(
                items: payload.items,
                startIndex: payload.start,
                namespace: viewerNamespace,
                onRestore: { item in await restoreAndSync(item) },
                onDelete: { item in await deleteAndSync(item) }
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
            VStack(spacing: 10) {
                headerCard
                    .padding(.horizontal, layout == .grid ? 11 : 0)

                if layout == .grid {
                    // 和主页时间线完全同一套：列数共用设置、间距 1.5、格子边长精确算、
                    // 圆角 3、多选描蓝边、多选勾在右上角
                    let cols = max(3, min(8, gridColumnsSetting))
                    let spacing: CGFloat = 1.5
                    let cell = max(1, (gridWidth - spacing * CGFloat(cols - 1)) / CGFloat(cols))
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(cell), spacing: spacing), count: cols),
                              spacing: spacing) {
                        ForEach(photoManager.trashedPhotos) { item in
                            gridCell(item, size: cell)
                        }
                    }
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(photoManager.trashedPhotos) { item in
                            row(item)
                        }
                    }
                }
            }
            .padding(.horizontal, layout == .grid ? 3 : 14)
            .padding(.top, 8)
            .padding(.bottom, 110)
        }
        // 宽度量 ScrollView 本身（整屏宽），不能在网格自身上量：
        // 网格用固定边长，会按自身内容回收宽度，量出来越量越窄，格子就越缩越小。
        .background(
            GeometryReader { g in
                Color.clear.onAppear { updateGridWidth(g.size.width) }
                    .onChange(of: g.size.width) { _, w in updateGridWidth(w) }
            }
        )
        .animation(.snappy(duration: 0.24), value: layoutRaw)
    }

    private func updateGridWidth(_ w: CGFloat) {
        let usable = max(1, w - 6)   // 与主页一致：两侧各留 3pt
        if abs(gridWidth - usable) > 0.5 { gridWidth = usable }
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
                // 还原：不用进多选，点一下就把这一张放回相册
                Button {
                    Task {
                        let ok = await photoManager.restoreFromTrash(item)
                        if !ok { errorMessage = "还原失败" }
                    }
                } label: {
                    Text("还原")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 6)
                        .frame(minWidth: 40, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                // 彻底删除：同样不用进多选，确认后就删
                Button {
                    pendingDeleteItem = item
                } label: {
                    Text("删除")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.red)
                        .padding(.horizontal, 6)
                        .frame(minWidth: 40, minHeight: 44)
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
                openViewer(item)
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
                    if !ok { errorMessage = "还原失败" }
                }
            } label: {
                Label("还原", systemImage: "arrow.uturn.backward")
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

    // MARK: - 网格

    private func gridCell(_ item: TrashedPhoto, size: CGFloat) -> some View {
        let isSelected = selectedIDs.contains(item.id)
        let days = daysLeft(item.deletedAt)
        let isVideo = item.asset.mediaType == .video

        // 和主页时间线的格子一一对应：整块固定边长、圆角 3、
        // 视频角标在左下、剩余天数当「时长」角标压在右下、多选勾在右上
        return ZStack {
            PhotoThumbnailView(asset: item.asset, pixelTarget: size * 3)
                .frame(width: size, height: size)
                .clipped()

            if isVideo {
                Image(systemName: "video.fill")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(4)
                    .background(Circle().fill(.black.opacity(0.46)))
                    .padding(4)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }

            // 剩余天数：和视频时长同一个位置、同一种胶囊
            Text("\(days) 天")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.35), radius: 1, y: 0.5)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Capsule().fill(days <= 3 ? Color.red.opacity(0.75) : Color.black.opacity(0.45)))
                .padding(4)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)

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
        .contentShape(Rectangle())
        .matchedTransitionSource(id: item.id, in: viewerNamespace) { source in
            source.clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
        }
        .onTapGesture {
            if selectMode { toggleSelection(item) } else { openViewer(item) }
        }
        .onLongPressGesture(minimumDuration: 0.35, maximumDistance: 16) {
            if !selectMode {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                    selectMode = true
                    selectedIDs.insert(item.id)
                }
            }
        }
        .contextMenu {
            Button {
                Task {
                    let ok = await photoManager.restoreFromTrash(item)
                    if !ok { errorMessage = "还原失败" }
                }
            } label: {
                Label("还原", systemImage: "arrow.uturn.backward")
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
    }

    // MARK: - 多选操作条

    private var actionBar: some View {
        HStack(spacing: 0) {
            // 左：还原（蓝）
            Button { restoreSelected() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.uturn.backward").font(.system(size: 17, weight: .medium))
                    Text("还原").font(.system(size: 15, weight: .medium))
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
            if failed > 0 { errorMessage = "\(failed) 张还原失败" }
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

    // MARK: - 大图

    private func openViewer(_ item: TrashedPhoto) {
        let list = photoManager.trashedPhotos
        let start = list.firstIndex(where: { $0.id == item.id }) ?? 0
        viewerPayload = ViewerPayload(items: list, start: start)
    }

    /// 大图里还原 / 删除：查看器自己把这张摘掉，父层只管数据
    private func restoreAndSync(_ item: TrashedPhoto) async -> Bool {
        await photoManager.restoreFromTrash(item)
    }

    private func deleteAndSync(_ item: TrashedPhoto) async -> Bool {
        await photoManager.deletePermanently(item)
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
}

/// 大图打开时带过去的一份快照
struct ViewerPayload: Identifiable, Hashable {
    let id = UUID()
    var items: [TrashedPhoto]
    var start: Int

    // navigationDestination(item:) 要求 Hashable；照片本身不可哈希，
    // 这里只用一次性 UUID 区分「哪一次打开」，内容不参与比较。
    static func == (lhs: ViewerPayload, rhs: ViewerPayload) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

// MARK: - 大图查看器

/// 回收站大图：和相册大图同一套语言 —— 顶上返回 + 日期胶囊，底下缩略条，
/// 左右滑动一路看下去；左下「删除」、右下「还原」，静置几秒界面自动收起。
struct TrashViewer: View {
    @State private var items: [TrashedPhoto]
    @State private var index: Int
    let namespace: Namespace.ID
    let onRestore: (TrashedPhoto) async -> Bool
    let onDelete: (TrashedPhoto) async -> Bool

    @Environment(\.dismiss) private var dismiss
    /// 缩放转场的源 id：从哪一格放大进来，退出就缩回哪一格（翻页后跟着换）
    @State private var zoomID: String

    init(items: [TrashedPhoto], startIndex: Int, namespace: Namespace.ID,
         onRestore: @escaping (TrashedPhoto) async -> Bool,
         onDelete: @escaping (TrashedPhoto) async -> Bool) {
        _items = State(initialValue: items)
        let start = min(max(0, startIndex), max(0, items.count - 1))
        _index = State(initialValue: start)
        _zoomID = State(initialValue: items.indices.contains(start) ? items[start].id : "")
        self.namespace = namespace
        self.onRestore = onRestore
        self.onDelete = onDelete
    }

    @State private var chromeVisible = true
    @State private var interaction = 0
    @State private var confirmDelete = false
    @State private var toast: String?
    @State private var busy = false

    private var current: TrashedPhoto? {
        guard items.indices.contains(index) else { return nil }
        return items[index]
    }

    /// ScrollView 分页的落点绑定：读写都直接落到 index 上
    private var pageBinding: Binding<Int?> {
        Binding(get: { index }, set: { if let v = $0 { index = v } })
    }

    private func toggleChrome() {
        #if DEBUG
        if ProcessInfo.processInfo.environment["TA_KEEP_CHROME"] == "1" { return }
        #endif
        withAnimation(.easeInOut(duration: 0.22)) { chromeVisible.toggle() }
        interaction += 1
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // 分页器：不再用 TabView(.page) —— 它底层是 UIPageViewController，
            // 图片异步到货/控件显隐把它重排时，偶尔会停在一半（左右两页各露一半、怎么划都不回去）。
            // 换成系统的分页 ScrollView：每页宽度写死成屏幕宽，落点由 paging 行为吸附，不会再卡中间。
            GeometryReader { geo in
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 0) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                            TrashFullImageView(asset: item.asset)
                                .frame(width: geo.size.width, height: geo.size.height)
                                .contentShape(Rectangle())
                                // 点一下收 / 开界面；横向拖动交给 ScrollView，不会被吃掉
                                .simultaneousGesture(TapGesture().onEnded { toggleChrome() })
                                .id(i)
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                .scrollIndicators(.hidden)
                .scrollPosition(id: pageBinding)
                .allowsHitTesting(ProcessInfo.processInfo.environment["TA_NO_HITS"] != "1")
            }
            .ignoresSafeArea()

            chrome
                .opacity(chromeVisible ? 1 : 0)
                .allowsHitTesting(chromeVisible)

            if let toast {
                VStack {
                    Spacer()
                    Text(toast)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16).padding(.vertical, 9)
                        .background(Capsule().fill(.black.opacity(0.55)))
                        .padding(.bottom, 150)
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
        .statusBarHidden(!chromeVisible)
        .persistentSystemOverlays(chromeVisible ? .automatic : .hidden)
        // 静置 3.5 秒自动收起：只剩照片，状态栏一起收
        .task(id: interaction) {
            #if DEBUG
            if ProcessInfo.processInfo.environment["TA_KEEP_CHROME"] == "1" { return }
            #endif
            guard chromeVisible else { return }
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            guard !Task.isCancelled, chromeVisible else { return }
            withAnimation(.easeInOut(duration: 0.28)) { chromeVisible = false }
        }
        .onAppear { interaction += 1 }
        .onChange(of: index) { _, newValue in
            interaction += 1
            if items.indices.contains(newValue) { zoomID = items[newValue].id }
        }
        // 系统缩放转场：从点中的格子放大进来、退回时缩回格子（和主页照片一致）
        .navigationTransition(.zoom(sourceID: zoomID, in: namespace))
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .alert("彻底删除这一张？", isPresented: $confirmDelete) {
            Button("彻底删除", role: .destructive) {
                guard let item = current else { return }
                Task {
                    busy = true
                    let ok = await onDelete(item)
                    busy = false
                    if ok { remove(item) } 
                    show(ok ? "已彻底删除" : "删除失败")
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("删除后无法恢复。")
        }
    }

    // MARK: - 覆盖层

    private var chrome: some View {
        ZStack {
            // 顶栏固定贴顶、底栏固定贴底，中间整体留空（不参与命中，点画面就是收/开控件）
            VStack(spacing: 0) {
                topBar
                Spacer(minLength: 0)
            }
            .frame(maxHeight: .infinity, alignment: .top)

            VStack(spacing: 10) {
                filmstrip
                bottomBar
            }
            .padding(.bottom, 18)
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .animation(.easeInOut(duration: 0.22), value: chromeVisible)
    }

    private var topBar: some View {
        ZStack {
            VStack(spacing: 2) {
                Text(dateTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                Text(timeSubtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.7))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .padding(.horizontal, 10)
            .liquidGlass(Capsule(), tint: Color.black.opacity(0.3), interactive: false)
            .allowsHitTesting(false)
            .padding(.horizontal, 62)

            HStack(spacing: 12) {
                roundButton(system: "chevron.left") { dismiss() }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private var filmstrip: some View {
        GeometryReader { geo in
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 5) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                            TrashThumbView(asset: item.asset)
                                .frame(width: 54, height: 54)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .strokeBorder(i == index ? Color.white : Color.white.opacity(0.12),
                                                      lineWidth: i == index ? 2 : 1)
                                )
                                .onTapGesture {
                                    withAnimation(.easeInOut(duration: 0.2)) { index = i }
                                }
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .frame(width: geo.size.width)
                .onChange(of: index) { _, newValue in
                    withAnimation(.easeInOut(duration: 0.2)) {
                        proxy.scrollTo(items.indices.contains(newValue) ? newValue : 0, anchor: .center)
                    }
                }
                .task {
                    try? await Task.sleep(nanoseconds: 80_000_000)
                    proxy.scrollTo(index, anchor: .center)
                }
            }
        }
        .frame(height: 54)
        .padding(.bottom, 10)
    }

    private var bottomBar: some View {
        HStack(spacing: 12) {
            roundButton(system: "trash.fill", tint: .red, size: 52) { confirmDelete = true }
            Spacer(minLength: 0)
            // 视觉（玻璃 + 文字）只画不接点击；命中层用 overlay 贴着胶囊本身，
            // 不能用 ZStack + Color.clear —— 那个 Color 是弹性的，会把整块往左顶，
            // 表现就是「还原」不在最右边。
            HStack(spacing: 7) {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 15, weight: .semibold))
                Text("还原")
                    .font(.system(size: 15, weight: .semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 20)
            .frame(height: 52)
            .glassButtonBackground()
            .allowsHitTesting(false)
            .overlay {
                Capsule()
                    .fill(Color.clear)
                    .contentShape(Capsule())
                    .onTapGesture { restoreCurrent() }
            }
        }
        .padding(.horizontal, 20)
    }

    /// 大图里还原当前这张
    private func restoreCurrent() {
        guard let item = current, !busy else { return }
        Task {
            busy = true
            let ok = await onRestore(item)
            busy = false
            if ok { remove(item) }
            show(ok ? "已还原到相册" : "还原失败")
        }
    }

    private func roundButton(system: String, tint: Color = .white, size: CGFloat = 44,
                             action: @escaping () -> Void) -> some View {
        // 图标 + 玻璃都只做视觉、不参与命中；最上面盖一层透明的 Color.clear 专门接点击。
        // 这样即使系统玻璃层（UIView）把触摸吞了，点击也一定落在这层命中层上。
        ZStack {
            Group {
                if #available(iOS 26.0, *) {
                    Circle()
                        .fill(.clear)
                        .glassEffect(.regular.tint(Color.black.opacity(0.28)), in: Circle())
                } else {
                    Circle().fill(.ultraThinMaterial)
                }
                Image(systemName: system)
                    .font(.system(size: size >= 50 ? 20 : 17, weight: .medium))
                    .foregroundStyle(tint)
            }
            .allowsHitTesting(false)

            Color.clear
                .contentShape(Circle())
                .onTapGesture { action() }
        }
        .frame(width: size, height: size)
    }

    private func remove(_ item: TrashedPhoto) {
        guard let at = items.firstIndex(where: { $0.id == item.id }) else { return }
        withAnimation(.easeInOut(duration: 0.2)) {
            items.remove(at: at)
            index = min(index, max(0, items.count - 1))
        }
        if items.isEmpty { dismiss() }
    }

    private func show(_ text: String) {
        withAnimation(.easeInOut(duration: 0.18)) { toast = text }
        Task {
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            withAnimation(.easeInOut(duration: 0.2)) { toast = nil }
        }
    }

    // MARK: - 文案

    private var dateTitle: String {
        guard let date = current?.asset.creationDate else { return "最近删除" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日"
        return f.string(from: date)
    }

    private var timeSubtitle: String {
        guard let date = current?.asset.creationDate else { return "" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.timeStyle = .short
        return f.string(from: date)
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
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: asset.localIdentifier) {
            image = await PhotoImageLoader.loadFull(asset)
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
            image = await PhotoImageLoader.load(asset, target: CGSize(width: 240, height: 240))
        }
    }
}

// MARK: - 胶囊玻璃背景
extension View {
    /// 胶囊玻璃底色：画在内容后面，不参与命中判定，避免玻璃层吃掉按钮的点击。
    @ViewBuilder
    func glassButtonBackground() -> some View {
        if #available(iOS 26.0, *) {
            self.background {
                Capsule()
                    .fill(.clear)
                    .glassEffect(.regular.tint(Color.black.opacity(0.28)), in: Capsule())
                    .allowsHitTesting(false)
            }
        } else {
            self.background { Capsule().fill(.ultraThinMaterial) }
        }
    }
}
