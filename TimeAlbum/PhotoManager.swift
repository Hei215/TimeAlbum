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

@MainActor
final class PhotoManager: ObservableObject {
    @Published var groups: [PhotoDayGroup] = []
    @Published var authorizationStatus: PHAuthorizationStatus = .notDetermined
    @Published var isLoading = false

    func requestAuthorization() async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        authorizationStatus = status
        if status == .authorized || status == .limited {
            await loadPhotos()
        }
    }

    func loadPhotos() async {
        isLoading = true
        defer { isLoading = false }

        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.predicate = NSPredicate(
            format: "mediaType == %d",
            PHAssetMediaType.image.rawValue
        )

        let result = PHAsset.fetchAssets(with: options)
        var assets: [PHAsset] = []
        result.enumerateObjects { asset, _, _ in assets.append(asset) }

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
}
