import Foundation
import Photos
import Vision
import UIKit
import CoreLocation

/// 单张照片的识别结果缓存
struct PhotoTags: Codable {
    var objectLabels: [String] = []   // 物体/场景标签（中英）
    var recognizedText: [String] = [] // 图中文字 OCR
    var dateText: String = ""         // 拍摄日期
    var locationText: String = ""     // 地点

    /// 是否命中关键字
    func matches(_ query: String) -> (hit: Bool, kind: String) {
        let q = query.lowercased()
        if objectLabels.contains(where: { $0.lowercased().contains(q) }) {
            return (true, "物体识别")
        }
        if recognizedText.contains(where: { $0.lowercased().contains(q) }) {
            return (true, "图中文字")
        }
        if dateText.lowercased().contains(q) || locationText.lowercased().contains(q) {
            return (true, "日期/地点")
        }
        return (false, "")
    }
}

/// 视觉识别搜索：物体/场景分类 + OCR 文字 + 日期地点，结果本地缓存
@MainActor
final class PhotoSearch: ObservableObject {
    @Published var isIndexing = false
    @Published var indexedCount = 0
    @Published var results: [(asset: PHAsset, tags: PhotoTags, kind: String)] = []

    private let cacheKey = "TimeAlbum.search.cache.v1"
    private var cache: [String: PhotoTags] = [:]

    init() {
        loadCache()
    }

    private func loadCache() {
        guard let data = UserDefaults.standard.data(forKey: cacheKey),
              let decoded = try? JSONDecoder().decode([String: PhotoTags].self, from: data) else { return }
        cache = decoded
    }

    private func saveCache() {
        if let data = try? JSONEncoder().encode(cache) {
            UserDefaults.standard.set(data, forKey: cacheKey)
        }
    }

    /// 对全部照片建立识别索引（首次较慢，之后走缓存）
    func buildIndex(assets: [PHAsset]) async {
        isIndexing = true
        indexedCount = 0
        let pending = assets.filter { cache[$0.localIdentifier] == nil }
        for asset in pending {
            let tags = await recognize(asset)
            cache[asset.localIdentifier] = tags
            indexedCount += 1
            if indexedCount % 10 == 0 { saveCache() }
        }
        saveCache()
        isIndexing = false
    }

    /// 搜索：先吃缓存，未索引的现场识别
    func search(query: String, in assets: [PHAsset]) async {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { results = []; return }
        var found: [(PHAsset, PhotoTags, String)] = []
        for asset in assets {
            // `??` 是 autoclosure，右侧不能 await；先取缓存，未命中再异步识别
            let tags: PhotoTags
            if let cached = cache[asset.localIdentifier] {
                tags = cached
            } else {
                tags = await recognize(asset)
                cache[asset.localIdentifier] = tags
            }
            let m = tags.matches(q)
            if m.hit { found.append((asset, tags, m.kind)) }
        }
        results = found
    }

    /// 识别单张：Vision 物体/场景分类 + OCR 文字 + 元数据
    private func recognize(_ asset: PHAsset) async -> PhotoTags {
        var tags = PhotoTags()

        // 元数据：日期 + 地点
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.dateFormat = "yyyy年M月d日 EEEE"
        if let d = asset.creationDate { tags.dateText = df.string(from: d) }
        if let loc = asset.location {
            tags.locationText = await reverseGeocode(loc)
        }

        // 取缩略图数据做识别（不必原图，省内存）
        let image = requestImage(asset, target: CGSize(width: 640, height: 640))
        guard let cg = image?.cgImage else { return tags }

        // 顺序执行两个识别任务，避免并发修改状态
        let labels = await Self.classify(cg)
        let texts = await Self.ocr(cg)
        tags.objectLabels = labels
        tags.recognizedText = texts
        return tags
    }

    /// 物体/场景分类（Vision 内置模型，识别上千类）
    private nonisolated static func classify(_ cg: CGImage) async -> [String] {
        let request = VNClassifyImageRequest()
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        try? handler.perform([request])
        guard let obs = request.results else { return [] }
        // 取置信度 > 0.35 的前若干标签
        return obs.filter { $0.confidence > 0.35 }
            .prefix(8)
            .map { $0.identifier.replacingOccurrences(of: "_", with: " ") }
    }

    /// OCR 图中文字（支持中英文）
    private nonisolated static func ocr(_ cg: CGImage) async -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        request.usesLanguageCorrection = true
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        try? handler.perform([request])
        guard let obs = request.results else { return [] }
        return obs.compactMap { $0.topCandidates(1).first?.string }
    }

    private nonisolated func reverseGeocode(_ loc: CLLocation) async -> String {
        let geocoder = CLGeocoder()
        guard let places = try? await geocoder.reverseGeocodeLocation(loc),
              let p = places.first else { return "" }
        return [p.locality, p.subLocality, p.name].compactMap { $0 }.joined(separator: " ")
    }

    /// 同步取一张缩略图用于识别：isSynchronous = true 保证 requestImage 只回调一次，
    /// 不会像 .opportunistic 那样多次回调导致 continuation 重复 resume 崩溃
    private nonisolated func requestImage(_ asset: PHAsset, target: CGSize) -> UIImage? {
        let opts = PHImageRequestOptions()
        opts.deliveryMode = .highQualityFormat
        opts.resizeMode = .fast
        // 同步请求下不等待 iCloud 下载，否则会长时间阻塞；未下载的照片本轮跳过识别
        opts.isNetworkAccessAllowed = false
        opts.isSynchronous = true
        var result: UIImage?
        PHImageManager.default().requestImage(for: asset, targetSize: target,
            contentMode: .aspectFill, options: opts) { img, _ in
            if result == nil { result = img }
        }
        return result
    }
}
