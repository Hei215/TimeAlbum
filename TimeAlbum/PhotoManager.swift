import Foundation
import Photos
import SwiftUI

/// 按「天」分组后的照片集合
struct PhotoDayGroup: Identifiable {
    let id: String
    let date: Date
    let assets: [PHAsset]

    var title: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "yyyy年M月d日"
        return f.string(from: date)
    }

    var weekday: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "EEE"
        return f.string(from: date)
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
final class PhotoManager: ObservableObject {
    @Published var groups: [PhotoDayGroup] = []
    @Published var trashedPhotos: [TrashedPhoto] = []
    @Published var albums: [AlbumModel] = []
    @Published var authorizationStatus: PHAuthorizationStatus = .notDetermined
    @Published var isLoading = false

    private let trashKey = "TimeAlbum.trash.v1"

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
            // 跳过「最近删除」智能相簿（避免与 App 回收站重复）
            if collection.assetCollectionSubtype == .smartAlbumRecentlyDeleted { continue }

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
        isLoading = true
        defer { isLoading = false }

        let excluded = Set(trashRecord().keys)
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.predicate = NSPredicate(
            format: "mediaType == %d",
            PHAssetMediaType.image.rawValue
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
        groups = sortedKeys.map {
            PhotoDayGroup(id: $0, date: dateMap[$0]!, assets: buckets[$0]!)
        }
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

    /// 移到回收站：系统删到「最近删除」，本地记录以便 App 内管理
    func moveToTrash(_ assets: [PHAsset]) async -> Bool {
        let ok = await performChanges { PHAssetChangeRequest.deleteAssets(assets as NSArray) }
        if ok {
            var rec = trashRecord()
            let now = Date().timeIntervalSince1970
            assets.forEach { rec[$0.localIdentifier] = now }
            saveTrash(rec)
            await loadPhotos()
            await loadTrash()
        }
        return ok
    }

    /// 从回收站恢复
    func restoreFromTrash(_ item: TrashedPhoto) async -> Bool {
        let asset = item.asset
        let ok = await performChanges { PHAssetChangeRequest.undeleteAssets([asset]) }
        if ok {
            var rec = trashRecord()
            rec.removeValue(forKey: item.id)
            saveTrash(rec)
            await loadPhotos()
            await loadTrash()
        }
        return ok
    }

    /// 彻底删除（照片已在系统「最近删除」，再次删除即永久删除）
    func deletePermanently(_ item: TrashedPhoto) async -> Bool {
        let asset = item.asset
        let ok = await performChanges { PHAssetChangeRequest.deleteAssets([asset] as NSArray) }
        if ok {
            var rec = trashRecord()
            rec.removeValue(forKey: item.id)
            saveTrash(rec)
            await loadTrash()
        }
        return ok
    }

    func emptyTrash() async -> Bool {
        let assets = trashedPhotos.map { $0.asset } as NSArray
        let ok = await performChanges { PHAssetChangeRequest.deleteAssets(assets) }
        if ok {
            saveTrash([:])
            await loadTrash()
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
