import Foundation
import Photos
import SwiftUI

/// 按「天」分组后的照片集合
struct PhotoDayGroup: Identifiable {
    let id: String
    let date: Date
    let assets: [PHAsset]

    private static let titleFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy年M月d日"
        return f
    }()

    private static let weekdayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "EEE"
        return f
    }()

    var title: String { Self.titleFormatter.string(from: date) }
    var weekday: String { Self.weekdayFormatter.string(from: date) }
}

/// PHAsset 不是 Identifiable，fullScreenCover(item:) / sheet(item:) 需要一个可识别的包装。
/// 用包装而不是给系统类型加 extension，避免 Swift 6 的 retroactive conformance 警告。
struct IdentifiableAsset: Identifiable {
    let id: String
    let asset: PHAsset
    init(_ asset: PHAsset) {
        self.id = asset.localIdentifier
        self.asset = asset
    }
}

/// 回收站里的照片（记录删除时间）
struct TrashedPhoto: Identifiable {
    let id: String
    let asset: PHAsset
    let deletedAt: Date
}

/// 系统相簿（与「照片」App 的相簿同步）
struct AlbumModel: Identifiable {
    let id: String
    let title: String
    let count: Int
    let coverAsset: PHAsset?      // 封面照片
    let collection: PHAssetCollection // 用于取该相簿内的照片
    /// 智能相簿（收藏 / 视频 / 截图…）会在卡片上带一个浅色小标签
    var isSmart: Bool = false
}

@MainActor
final class PhotoManager: NSObject, ObservableObject, PHPhotoLibraryChangeObserver {
    @Published var groups: [PhotoDayGroup] = []
    /// 时间线的扁平全量列表（已按创建时间倒序、已排除回收站）。
    /// 点开大图时要拿「第几张 / 总共有哪些」，以前每次点击都现场 flatMap 所有分组、
    /// 再拼一个几千上万的 ID 数组塞进路由值里，点击那一下就会卡一帧。
    /// 这里随 loadPhotos 一起缓存，点击时直接取用。
    @Published private(set) var allAssets: [PHAsset] = []
    /// 每次时间线数据真正刷新时递增，供界面重建聚合缓存（不能只比较数量）。
    @Published var groupsVersion = 0
    @Published var trashedPhotos: [TrashedPhoto] = []
    @Published var albums: [AlbumModel] = []
    /// 固定的「收藏」相簿：即使一张收藏都没有也始终存在（照片为空时用占位封面）
    @Published var favoritesAlbum: AlbumModel?
    /// 系统「照片」里的收藏集合（App 内角标、收藏相簿共用这一份，双向一致）
    @Published var favoriteIDs: Set<String> = []
    @Published var authorizationStatus: PHAuthorizationStatus = .notDetermined
    @Published var isLoading = false
    /// 至少完整读过一次照片库。首屏骨架屏靠它判断「是真没照片，还是还在读」，
    /// 这样冷启动第一帧就有灰块垫着，不会先白一片。
    @Published var hasLoadedOnce = false

    private let trashKey = "TimeAlbum.trash.v1"
    /// 加载进行中又收到刷新请求时先记下来，等这次跑完立刻补一次。
    /// 以前这里是 `guard !isLoading else { return }` —— 直接丢掉请求，
    /// 编辑保存那一刻如果正好在加载，新照片就再也不会出现，除非手动刷新。
    private var needsReload = false

    private var observing = false

    override init() {
        super.init()
        // 不在 init 里立刻注册照片库监听：notDetermined 阶段一注册就会触发系统权限弹窗，
        // 监听要等授权之后再挂，好把弹窗推迟到欢迎页最后一步。
        // 但要先同步一次当前授权状态：之前授权过的 App 冷启动时若默认停在
        // notDetermined，根视图会先搭一遍欢迎占位、再翻成主标签页，多一帧白/灰闪。
        authorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    }

    /// 授权后再挂照片库变化监听；重复调用幂等。
    func startObserving() {
        guard !observing else { return }
        observing = true
        PHPhotoLibrary.shared().register(self)
    }

    /// 是否已拿到可用的照片权限（未决定 / 拒绝 / 受限都不读库）
    private func hasAccess() -> Bool {
        authorizationStatus == .authorized || authorizationStatus == .limited
    }

    /// PhotoKit 会在任意线程回调；这里显式标为 nonisolated 满足协议要求，
    /// 再跳回主线程刷新界面，避免 Swift 6 的跨 actor 并发警告。
    nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) {
        // 外部新增/删除照片后自动刷新，不必手动点右上角刷新。
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.loadPhotos()
            await self.loadTrash()
            await self.loadAlbums()
        }
    }

    private func trashRecord() -> [String: TimeInterval] {
        UserDefaults.standard.dictionary(forKey: trashKey) as? [String: TimeInterval] ?? [:]
    }
    private func saveTrash(_ rec: [String: TimeInterval]) {
        UserDefaults.standard.set(rec, forKey: trashKey)
    }

    func requestAuthorization() async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        authorizationStatus = status
        if status == .authorized || status == .limited {
            startObserving()
            await loadPhotos()
            await loadTrash()
            await loadAlbums()
        }
    }

    /// 读取系统相册里的所有相簿（用户相簿 + 智能相簿），与「照片」App 同步
    ///
    /// 智能相簿只挑常用那几类（收藏 / 视频 / 截图 / 自拍 / 实况），
    /// 按固定顺序排在自建相簿前面——和系统「照片」的分区一致。
    /// 全景、长曝光这类不常翻的智能相簿不收，避免列表被塞满。
    func loadAlbums() async {
        guard hasAccess() else { return }
        var smart: [AlbumModel] = []
        var user: [AlbumModel] = []

        let excluded = Set(trashRecord().keys)

        func makeModel(_ collection: PHAssetCollection, isSmart: Bool) -> AlbumModel? {
            let assets = PHAsset.fetchAssets(in: collection, options: nil)
            let total = assets.count
            if total == 0 { return nil }

            // 封面取第一张，同时统计排除回收站后的照片数
            var count = 0
            var cover: PHAsset?
            assets.enumerateObjects { asset, _, _ in
                if !excluded.contains(asset.localIdentifier) {
                    count += 1
                    if cover == nil { cover = asset }
                }
            }
            if count == 0 { return nil }
            return AlbumModel(
                id: collection.localIdentifier,
                title: collection.localizedTitle ?? "未命名相簿",
                count: count,
                coverAsset: cover,
                collection: collection,
                isSmart: isSmart
            )
        }

        // 1. 智能相簿：固定顺序，缺哪类就跳过
        let smartOrder: [PHAssetCollectionSubtype] = [
            // 收藏不在这里，下面单独做成常驻卡片
            .smartAlbumVideos,        // 视频
            .smartAlbumScreenshots,   // 截屏
            .smartAlbumSelfPortraits, // 自拍
            .smartAlbumLivePhotos,    // 实况照片
            .smartAlbumPanoramas      // 全景
        ]
        for subtype in smartOrder {
            let fetch = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: subtype, options: nil)
            guard let collection = fetch.firstObject else { continue }
            if let model = makeModel(collection, isSmart: true) {
                smart.append(model)
            }
        }

        // 「收藏」单独做一张常驻卡片：标题固定中文「收藏」，
        // 不再走 makeModel（那张会因为 0 张直接返回 nil，卡片就消失了）。
        if let fav = PHAssetCollection.fetchAssetCollections(
            with: .smartAlbum, subtype: .smartAlbumFavorites, options: nil
        ).firstObject {
            let assets = PHAsset.fetchAssets(in: fav, options: nil)
            var count = 0
            var cover: PHAsset?
            var ids: Set<String> = []
            assets.enumerateObjects { asset, _, _ in
                if !excluded.contains(asset.localIdentifier) {
                    count += 1
                    ids.insert(asset.localIdentifier)
                    if cover == nil { cover = asset }
                }
            }
            favoriteIDs = ids
            favoritesAlbum = AlbumModel(
                id: fav.localIdentifier,
                title: "收藏",
                count: count,
                coverAsset: cover,
                collection: fav,
                isSmart: true
            )
        } else {
            favoriteIDs = []
            favoritesAlbum = nil
        }

        // 2. 用户自建相簿：照片多的排前面
        let userCollections = PHAssetCollection.fetchAssetCollections(
            with: .album, subtype: .any, options: nil
        )
        var rawUser: [PHAssetCollection] = []
        rawUser.reserveCapacity(userCollections.count)
        userCollections.enumerateObjects { c, _, _ in rawUser.append(c) }
        for collection in rawUser {
            if let model = makeModel(collection, isSmart: false) {
                user.append(model)
            }
        }
        user.sort { $0.count > $1.count }

        albums = smart + user
    }

    /// 老版本只把收藏存在本地 UserDefaults（key: favoritePhotos），
    /// 系统「照片」里其实没有收藏。这里做一次性迁移：
    /// 本地收藏过的照片全部写成系统收藏，完成后清掉本地 key。
    func migrateLocalFavoritesToSystemIfNeeded() {
        let key = "favoritePhotos"
        let ids = UserDefaults.standard.stringArray(forKey: key) ?? []
        guard !ids.isEmpty else { return }

        let fetched = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        var pending: [PHAsset] = []
        fetched.enumerateObjects { asset, _, _ in
            if !asset.isFavorite { pending.append(asset) }
        }
        guard !pending.isEmpty else {
            UserDefaults.standard.removeObject(forKey: key)
            return
        }
        PHPhotoLibrary.shared().performChanges {
            for asset in pending {
                PHAssetChangeRequest(for: asset).isFavorite = true
            }
        } completionHandler: { success, _ in
            guard success else { return }
            DispatchQueue.main.async {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
    }

    func loadPhotos() async {
        guard hasAccess() else { return }
        guard !isLoading else {
            needsReload = true
            return
        }
        isLoading = true
        defer {
            isLoading = false
            hasLoadedOnce = true
            if needsReload {
                needsReload = false
                Task { await loadPhotos() }
            }
        }

        let excluded = Set(trashRecord().keys)

        // 第一阶段：只读最近 200 张，先把首屏铺出来。
        // 以前要等「整库 fetch + 分桶」全跑完才有内容，几万张时首屏白一两秒，
        // 这就是「进软件相册会空白一会」的主因之一。
        if groups.isEmpty || allAssets.isEmpty {
            let quick = await Self.fetchSnapshot(excluded: excluded, limit: 200)
            if !quick.groups.isEmpty {
                allAssets = quick.assets
                groups = quick.groups
                groupsVersion += 1
            }
        }

        // 第二阶段：全量读取，读完后替换首屏那 200 张
        let snapshot = await Self.fetchSnapshot(excluded: excluded, limit: nil)

        let assets = snapshot.assets
        let newGroups = snapshot.groups

        // 只有内容真的变化才更新并递增版本。
        // 照片库变化回调、前后台切换都会触发这里，若无条件递增，
        // 网格会整体重建（.id 里含 groupsVersion），
        // 恰好落在重建瞬间的点击就会被吞掉，表现为「点图片没反应」。
        //
        // 比较方式也换了：原来对每组都 map 出两万个标识符字符串来 diff，
        // 一次比较就吃掉一大块内存和 CPU。现在先比数量，再比首尾 id，足够判断变化。
        let changed: Bool = {
            guard newGroups.count == groups.count else { return true }
            for (lhs, rhs) in zip(newGroups, groups) {
                if lhs.id != rhs.id { return true }
                if lhs.assets.count != rhs.assets.count { return true }
                if lhs.assets.first?.localIdentifier != rhs.assets.first?.localIdentifier { return true }
                if lhs.assets.last?.localIdentifier != rhs.assets.last?.localIdentifier { return true }
            }
            return false
        }()
        guard changed else { return }

        allAssets = assets
        groups = newGroups
        groupsVersion += 1
    }

    /// 取库 → 排除回收站 → 按天分桶。整个流程放后台线程，
    /// `limit` 不为空时只取前 limit 张（首屏用）。
    private nonisolated static func fetchSnapshot(
        excluded: Set<String>,
        limit: Int?
    ) async -> (assets: [PHAsset], groups: [PhotoDayGroup]) {
        await Task.detached(priority: .userInitiated) { () -> ([PHAsset], [PhotoDayGroup]) in
            let options = PHFetchOptions()
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            options.predicate = NSPredicate(
                // 时间线同时读取照片和视频，视频才能在缩略图上显示时长角标，
                // 点进去也能用系统播放器播放。
                format: "(mediaType == %d OR mediaType == %d)",
                PHAssetMediaType.image.rawValue,
                PHAssetMediaType.video.rawValue
            )
            if let limit { options.fetchLimit = limit }

            let result = PHAsset.fetchAssets(with: options)
            var assets: [PHAsset] = []
            assets.reserveCapacity(result.count)
            result.enumerateObjects { asset, _, _ in
                if !excluded.contains(asset.localIdentifier) { assets.append(asset) }
            }

            let calendar = Calendar.current
            var buckets: [String: [PHAsset]] = [:]
            var dateMap: [String: Date] = [:]
            for asset in assets {
                let date = asset.creationDate ?? .distantPast
                let key = calendar.startOfDay(for: date).description
                buckets[key, default: []].append(asset)
                if dateMap[key] == nil { dateMap[key] = date }
            }

            let sortedKeys = buckets.keys.sorted { (dateMap[$0] ?? .distantPast) > (dateMap[$1] ?? .distantPast) }
            let groups = sortedKeys.map {
                PhotoDayGroup(id: $0, date: dateMap[$0] ?? Date(), assets: buckets[$0] ?? [])
            }
            return (assets, groups)
        }.value
    }

    func loadTrash() async {
        guard hasAccess() else { return }
        let rec = trashRecord()
        guard !rec.isEmpty else { trashedPhotos = []; return }
        let result = PHAsset.fetchAssets(withLocalIdentifiers: Array(rec.keys), options: nil)
        var arr: [TrashedPhoto] = []
        result.enumerateObjects { asset, _, _ in
            arr.append(TrashedPhoto(
                id: asset.localIdentifier,
                asset: asset,
                deletedAt: Date(timeIntervalSince1970: rec[asset.localIdentifier] ?? 0)
            ))
        }
        trashedPhotos = arr.sorted { $0.deletedAt > $1.deletedAt }
    }

    /// 移到回收站：App 内逻辑删除（本地记录 ID + 从时间线排除），不动系统照片库。
    /// PhotoKit 没有把照片从系统「最近删除」恢复的公开 API，只有逻辑删除才能让「恢复」真正可用。
    /// 真正删除系统照片只发生在「彻底删除 / 清空回收站」。
    func moveToTrash(_ assets: [PHAsset]) async -> Bool {
        guard !assets.isEmpty else { return false }
        var rec = trashRecord()
        let now = Date().timeIntervalSince1970
        assets.forEach { rec[$0.localIdentifier] = now }
        saveTrash(rec)
        await loadPhotos()
        await loadTrash()
        return true
    }

    /// 从回收站恢复：移除本地删除标记，照片重新出现在时间线
    func restoreFromTrash(_ item: TrashedPhoto) async -> Bool {
        var rec = trashRecord()
        rec.removeValue(forKey: item.id)
        saveTrash(rec)
        await loadPhotos()
        await loadTrash()
        return true
    }

    /// 彻底删除：真正调用系统删除（照片进入系统「最近删除」，第三方无法永久抹除）
    func deletePermanently(_ item: TrashedPhoto) async -> Bool {
        let asset = item.asset
        let ok = await performChanges { PHAssetChangeRequest.deleteAssets([asset] as NSArray) }
        if ok {
            var rec = trashRecord()
            rec.removeValue(forKey: item.id)
            saveTrash(rec)
            await loadTrash()
            await loadPhotos()
        }
        return ok
    }

    /// 批量彻底删除：合成一次 performChanges，系统确认框只会弹一次
    func deletePermanently(_ items: [TrashedPhoto]) async -> Bool {
        guard !items.isEmpty else { return true }
        let assets = items.map(\.asset) as NSArray
        let ok = await performChanges { PHAssetChangeRequest.deleteAssets(assets) }
        if ok {
            var rec = trashRecord()
            for item in items { rec.removeValue(forKey: item.id) }
            saveTrash(rec)
            await loadTrash()
            await loadPhotos()
        }
        return ok
    }

    /// 批量还原：一次写标记、一次刷新
    @discardableResult
    func restoreFromTrash(_ items: [TrashedPhoto]) async -> Bool {
        guard !items.isEmpty else { return true }
        var rec = trashRecord()
        for item in items { rec.removeValue(forKey: item.id) }
        saveTrash(rec)
        await loadPhotos()
        await loadTrash()
        return true
    }

    func emptyTrash() async -> Bool {
        let assets = trashedPhotos.map { $0.asset } as NSArray
        let ok = await performChanges { PHAssetChangeRequest.deleteAssets(assets) }
        if ok {
            saveTrash([:])
            await loadTrash()
            await loadPhotos()
        }
        return ok
    }

    private func performChanges(_ block: @escaping () -> Void) async -> Bool {
        await withCheckedContinuation { cont in
            PHPhotoLibrary.shared().performChanges({
                block()
            }, completionHandler: { success, _ in
                cont.resume(returning: success)
            })
        }
    }
}

/// 分组体积（「3 张 / 5.6 MB」里的 MB）。
///
/// 读 PHAssetResource 的 fileSize 是同步的 PhotoKit 调用，一张要几毫秒，
/// 整库几千张就是好几秒的纯 IO。所以这里做三件事：
/// 1. 结果按「组 id + 张数」缓存，来回滚动不重算；
/// 2. 每组最多真实统计 400 张，剩下的按平均数估算（显示「约」不影响观感）；
/// 3. 每 50 张让出一次线程，别把后台队列占满。
final class PhotoSizeCache: @unchecked Sendable {
    static let shared = PhotoSizeCache()

    private var storage: [String: Int64] = [:]
    private let lock = NSLock()

    func cached(_ key: String) -> Int64? {
        lock.lock(); defer { lock.unlock() }
        return storage[key]
    }

    func store(_ key: String, _ value: Int64) {
        lock.lock(); storage[key] = value; lock.unlock()
    }

    func clear() {
        lock.lock(); storage.removeAll(); lock.unlock()
    }

    func size(key: String, assets: [PHAsset]) async -> Int64 {
        if let hit = cached(key), hit > 0 { return hit }
        // 同一时刻只算一组。
        // 之前滚到新的一段，五六组同时开算，每组几百次 assetResources，
        // 全砸在 PhotoKit 同一个内部队列上，主线程也跟着卡住 ——
        // 这就是录屏里「一开始滚动就整屏冻结 1.2 秒」的主要来源之一。
        await SizeGate.shared.acquire()
        let value = await compute(assets)
        await SizeGate.shared.release()
        if value > 0 { store(key, value) }
        return value
    }

    private func compute(_ assets: [PHAsset]) async -> Int64 {
        guard !assets.isEmpty else { return 0 }
        // 只真读前 120 张，剩下的按平均估。整库几万张时差别看不出来，
        // 但主线程少受上百倍的骚扰。
        let limit = 120
        let sample = assets.count > limit ? Array(assets.prefix(limit)) : assets
        var total: Int64 = 0
        var counted = 0

        for (index, asset) in sample.enumerated() {
            let resources = PHAssetResource.assetResources(for: asset)
            let resource = resources.first(where: {
                $0.type == .fullSizePhoto || $0.type == .fullSizeVideo
                    || $0.type == .photo || $0.type == .video
            }) ?? resources.first
            // PHAssetResource 没有公开的 fileSize 属性，只能 KVC
            if let resource,
               let number = resource.value(forKey: "fileSize") as? NSNumber {
                total += number.int64Value
                counted += 1
            }
            if index % 20 == 19 { await Task.yield() }
        }

        guard counted > 0 else { return 0 }
        if sample.count < assets.count {
            return Int64(Double(total) / Double(counted) * Double(assets.count))
        }
        return total
    }
}

/// 体积统计的串行闸门：一次只让一组进 PhotoKit 数文件大小
actor SizeGate {
    static let shared = SizeGate()

    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func acquire() async {
        if !busy {
            busy = true
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        if waiters.isEmpty {
            busy = false
        } else {
            let next = waiters.removeFirst()
            next.resume()
        }
    }
}

// MARK: - 设置项 key（统一前缀 ta.）

enum TAKeys {
    static let theme = "ta.theme"                 // 0 跟随系统 1 浅色 2 深色
    static let splashSource = "ta.splashSource"   // 0 第一张照片 1 自定义图片
    static let splashAssetID = "ta.splashAssetID" // 自定义启动页图片的 localIdentifier
    static let blurRadius = "ta.blurRadius"       // 启动页模糊半径（点）
    static let blurStyle = "ta.blurStyle"         // 0 纯模糊 1 磨砂白 2 磨砂暗
    static let mainBlurRadius = "ta.mainBlurRadius" // 主界面模糊半径（点），与启动页独立
    static let mainBlurStyle = "ta.mainBlurStyle"   // 主界面磨砂风格，与启动页独立
    static let splashEnabled = "ta.splashEnabled" // 启动遮罩开关
    static let mainBlur = "ta.mainBlur"           // 主界面模糊背景开关
    static let mainSource = "ta.mainSource"       // 主界面背景来源 0 最近一张 1 自定义
    static let mainAssetID = "ta.mainAssetID"     // 主界面自定义背景的 localIdentifier
    static let iconAnim = "ta.iconAnim"           // 启动页图标动画
    static let columns = "ta.columns"             // 网格列数
    static let showDuration = "ta.showDuration"   // 视频时长角标
    static let indexBar = "ta.indexBar"           // 0 自动 1 总是 2 关闭
    static let pinnedAlbums = "ta.pinnedAlbums"
    static let albumTitles = "ta.albumTitles"
    static let albumCovers = "ta.albumCovers"
    static let welcomeSeen = "ta.welcomeSeen"     // 是否已看过四屏引导
}

// MARK: - 相簿本地偏好（置顶 / 重命名 / 自定义封面）
// PhotoKit 不允许第三方改相簿本身，这三项都只在本 App 内生效，存在 UserDefaults。

final class AlbumPrefs: ObservableObject {
    static let shared = AlbumPrefs()

    @Published private(set) var pinned: [String] = []
    @Published private(set) var titles: [String: String] = [:]
    @Published private(set) var covers: [String: String] = [:]

    private let defaults = UserDefaults.standard

    private init() {
        pinned = defaults.stringArray(forKey: TAKeys.pinnedAlbums) ?? []
        titles = defaults.dictionary(forKey: TAKeys.albumTitles) as? [String: String] ?? [:]
        covers = defaults.dictionary(forKey: TAKeys.albumCovers) as? [String: String] ?? [:]
    }

    func isPinned(_ id: String) -> Bool { pinned.contains(id) }

    func togglePin(_ id: String) {
        if let idx = pinned.firstIndex(of: id) {
            pinned.remove(at: idx)
        } else {
            pinned.insert(id, at: 0)
        }
        defaults.set(pinned, forKey: TAKeys.pinnedAlbums)
    }

    func title(for id: String, fallback: String) -> String {
        if let custom = titles[id], !custom.isEmpty { return custom }
        return fallback
    }

    func rename(_ id: String, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            titles.removeValue(forKey: id)
        } else {
            titles[id] = trimmed
        }
        defaults.set(titles, forKey: TAKeys.albumTitles)
    }

    func setCover(_ id: String, assetID: String) {
        covers[id] = assetID
        defaults.set(covers, forKey: TAKeys.albumCovers)
    }

    func resetCover(_ id: String) {
        covers.removeValue(forKey: id)
        defaults.set(covers, forKey: TAKeys.albumCovers)
    }

    /// 自定义封面照片；没设过或照片已删除时返回 nil，界面回退到相簿第一张
    func coverAsset(for id: String) -> PHAsset? {
        guard let assetID = covers[id] else { return nil }
        return PHAsset.fetchAssets(withLocalIdentifiers: [assetID], options: nil).firstObject
    }

    /// 置顶的相簿排在最前，其余保持原有顺序
    func sort(_ albums: [AlbumModel]) -> [AlbumModel] {
        guard !pinned.isEmpty else { return albums }
        var head: [AlbumModel] = []
        for pid in pinned {
            if let hit = albums.first(where: { $0.id == pid }) { head.append(hit) }
        }
        let headIDs = Set(head.map { $0.id })
        return head + albums.filter { !headIDs.contains($0.id) }
    }
}

// MARK: - 自定义背景文件
//
// 受限照片权限下 PhotosPicker 的 itemIdentifier 常常换不到 PHAsset，
// 于是「选了图但背景不变」。自定义图统一落盘成 PNG，App 直接读文件，不依赖 PhotoKit。

enum TAFiles {
    static let splashCustomName = "splash-custom.png"
    static let mainCustomName = "main-custom.png"

    static func url(_ name: String) -> URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent(name)
    }

    static func image(_ name: String) -> UIImage? {
        let jpg = name.replacingOccurrences(of: ".png", with: ".jpg")
        for candidate in [jpg, name] {
            if let u = url(candidate), let img = UIImage(contentsOfFile: u.path) { return img }
        }
        return nil
    }

    static func save(_ image: UIImage, as name: String) {
        guard let url = url(name) else { return }
        try? scaled(image, maxSide: 1400).jpegData(compressionQuality: 0.9)?.write(to: url)
    }

    /// 背景图只做模糊底，不需要原图尺寸；先缩到 1400 再存，免得一次几十 MB
    private static func scaled(_ image: UIImage, maxSide: CGFloat) -> UIImage {
        let longest = max(image.size.width, image.size.height)
        guard longest > maxSide else { return image }
        let scale = maxSide / longest
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        return UIGraphicsImageRenderer(size: size).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    static func remove(_ name: String) {
        let jpg = name.replacingOccurrences(of: ".png", with: ".jpg")
        for candidate in [jpg, name] {
            if let u = url(candidate) { try? FileManager.default.removeItem(at: u) }
        }
    }
}

extension PhotoManager {
    /// 全局背景兜底用的「最近一张照片」
    static func latestAsset() -> PHAsset? {
        // 未授权阶段不碰 PhotoKit，避免在欢迎页之前被系统抢弹权限框
        guard PHPhotoLibrary.authorizationStatus(for: .readWrite) != .notDetermined else { return nil }
        let o = PHFetchOptions()
        o.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        o.fetchLimit = 1
        return PHAsset.fetchAssets(with: .image, options: o).firstObject
    }
}
