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
    @Published var authorizationStatus: PHAuthorizationStatus = .notDetermined
    @Published var isLoading = false

    private let trashKey = "TimeAlbum.trash.v1"

    override init() {
        super.init()
        PHPhotoLibrary.shared().register(self)
    }

    // 不在此处注销照片库变化监听。
    // PhotoManager 由 @StateObject 持有，与 App 进程同生命周期，
    // 观察者会随进程结束一并释放，手动注销既无必要，也不会引入
    // 与 SDK 方法签名不一致的编译风险。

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
            await loadPhotos()
            await loadTrash()
            await loadAlbums()
        }
    }

    /// 读取系统相册里的所有相簿（用户相簿 + 智能相簿），与「照片」App 同步
    func loadAlbums() async {
        var result: [AlbumModel] = []

        // 用户自建相簿
        let userCollections = PHAssetCollection.fetchAssetCollections(
            with: .album, subtype: .any, options: nil
        )
        // 智能相簿（最近项目、个人收藏、截屏、视频等）
        let smartCollections = PHAssetCollection.fetchAssetCollections(
            with: .smartAlbum, subtype: .any, options: nil
        )

        let excluded = Set(trashRecord().keys)
        let collections: [PHAssetCollection] = [userCollections, smartCollections].flatMap { fetch in
            var arr: [PHAssetCollection] = []
            arr.reserveCapacity(fetch.count)
            fetch.enumerateObjects { c, _, _ in arr.append(c) }
            return arr
        }

        for collection in collections {
            // PhotoKit 没有「最近删除」这个 assetCollectionSubtype（那不是可 fetch 的智能相簿），
            // 本 App 的回收站用本地 ID 记录（见 trashRecord），与系统相簿互不干扰，无需额外过滤。
            let assets = PHAsset.fetchAssets(in: collection, options: nil)
            let total = assets.count
            if total == 0 { continue }

            // 封面取第一张，同时统计排除回收站后的照片数
            var count = 0
            var cover: PHAsset?
            assets.enumerateObjects { asset, _, _ in
                if !excluded.contains(asset.localIdentifier) {
                    count += 1
                    if cover == nil { cover = asset }
                }
            }
            if cover == nil { cover = assets.firstObject }
            if count == 0 { count = total }

            let title = collection.localizedTitle ?? "未命名相簿"
            result.append(AlbumModel(
                id: collection.localIdentifier,
                title: title,
                count: count,
                coverAsset: cover,
                collection: collection
            ))
        }

        // 照片多的排前面
        albums = result.sorted { $0.count > $1.count }
    }

    func loadPhotos() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }

        let excluded = Set(trashRecord().keys)
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.predicate = NSPredicate(
            // 时间线同时读取照片和视频，视频才能在缩略图上显示时长角标，
            // 点进去也能用系统播放器播放。
            format: "(mediaType == %d OR mediaType == %d)",
            PHAssetMediaType.image.rawValue,
            PHAssetMediaType.video.rawValue
        )

        let result = PHAsset.fetchAssets(with: options)
        var assets: [PHAsset] = []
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

        let sortedKeys = buckets.keys.sorted { dateMap[$0]! > dateMap[$1]! }
        let newGroups = sortedKeys.map {
            PhotoDayGroup(id: $0, date: dateMap[$0]!, assets: buckets[$0]!)
        }

        // 只有内容真的变化才更新并递增版本。
        // 照片库变化回调、前后台切换都会触发这里，若无条件递增，
        // 网格会整体重建（.id 里含 groupsVersion），
        // 恰好落在重建瞬间的点击就会被吞掉，表现为「点图片没反应」。
        let changed = newGroups.count != groups.count
            || zip(newGroups, groups).contains { pair in
                let lhs = pair.0
                let rhs = pair.1
                return lhs.id != rhs.id
                    || lhs.assets.map(\.localIdentifier) != rhs.assets.map(\.localIdentifier)
            }
        guard changed else { return }

        allAssets = assets
        groups = newGroups
        groupsVersion += 1
    }

    func loadTrash() async {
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
