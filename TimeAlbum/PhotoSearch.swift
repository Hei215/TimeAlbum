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

/// 视觉识别搜索：物体/场景分类 + OCR 文字 + 日期地点，结果本地缓存。
///
/// 索引必须可中断、可续建：
/// 以前点「取消」是把整个任务丢掉，下次进来 indexedCount 归零、从头再跑一遍；
/// 而且识别过程跑在主线程上（同步 requestImage + Vision），一建索引整个界面就僵住。
/// 现在按张落盘（每 8 张存一次）、取消只停任务不动数据，识别全部在后台线程完成。
@MainActor
final class PhotoSearch: ObservableObject {
    @Published var isIndexing = false
    @Published var indexedCount = 0
    @Published var pendingCount = 0
    @Published var results: [(asset: PHAsset, tags: PhotoTags, kind: String)] = []

    private let cacheKey = "TimeAlbum.search.cache.v2"
    private var cache: [String: PhotoTags] = [:]
    private var indexTask: Task<Void, Never>?

    init() {
        loadCache()
    }

    // MARK: - 缓存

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

    /// 刷新「还有多少张没索引」，搜索面板用它决定要不要显示「继续索引」
    func refreshPending(assets: [PHAsset]) {
        guard !isIndexing else { return }
        pendingCount = assets.reduce(into: 0) { count, asset in
            if cache[asset.localIdentifier] == nil { count += 1 }
        }
    }

    /// 已经索引过的张数（顶部进度文案用）
    func refreshIndexedCount(assets: [PHAsset]) {
        guard !isIndexing else { return }
        indexedCount = assets.reduce(into: 0) { count, asset in
            if cache[asset.localIdentifier] != nil { count += 1 }
        }
    }

    // MARK: - 建索引

    /// 建索引（可续）：只处理还没缓存过的照片，已索引的跳过。
    func startIndexing(assets: [PHAsset]) {
        guard !isIndexing, !assets.isEmpty else { return }
        let pending = assets.filter { cache[$0.localIdentifier] == nil }
        guard !pending.isEmpty else { pendingCount = 0; return }

        let alreadyDone = assets.count - pending.count
        indexedCount = alreadyDone
        pendingCount = pending.count
        isIndexing = true

        indexTask = Task { [weak self] in
            guard let self else { return }
            var processed = 0
            var batch = 0
            for asset in pending {
                if Task.isCancelled { break }
                let tags = await self.recognize(asset)
                if Task.isCancelled { break }
                self.cache[asset.localIdentifier] = tags
                processed += 1
                batch += 1
                self.indexedCount = alreadyDone + processed
                self.pendingCount = max(0, pending.count - processed)
                // 每 8 张落盘一次：中途被杀 / 取消也最多丢 8 张的进度
                if batch >= 8 {
                    batch = 0
                    self.saveCache()
                }
            }
            self.saveCache()
            self.isIndexing = false
            self.indexTask = nil
        }
    }

    /// 取消：只停任务，已经识别完的结果全部保留，下次接着建
    func cancelIndexing() {
        indexTask?.cancel()
        indexTask = nil
        isIndexing = false
        saveCache()
    }

    /// 重建：清空缓存后重新开始（设置里手动触发）
    func rebuild(assets: [PHAsset]) {
        cancelIndexing()
        cache.removeAll()
        saveCache()
        indexedCount = 0
        pendingCount = assets.count
        startIndexing(assets: assets)
    }

    var indexedTotal: Int { cache.count }

    // MARK: - 搜索

    /// 搜索：先吃缓存，未索引的现场识别
    func search(query: String, in assets: [PHAsset]) async {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { results = []; return }
        var found: [(PHAsset, PhotoTags, String)] = []
        for asset in assets {
            if Task.isCancelled { return }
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
        saveCache()
        results = found
    }

    // MARK: - 识别

    /// 识别单张：Vision 物体/场景分类 + OCR 文字 + 元数据。
    ///
    /// 整个方法 nonisolated：取图、分类、OCR 都不在主线程，
    /// 建索引时列表滚动仍然跟手。
    private nonisolated func recognize(_ asset: PHAsset) async -> PhotoTags {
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
        guard let image = await Self.requestImage(asset, target: CGSize(width: 640, height: 640)),
              let cg = image.cgImage else { return tags }

        // 先分类再 OCR，逐个跑，避免两路同时抢 Vision 的内部队列
        tags.objectLabels = await Self.classify(cg)
        if Task.isCancelled { return tags }
        tags.recognizedText = await Self.ocr(cg)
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

    /// 异步取一张图用于识别。
    /// 以前用的是 isSynchronous = true —— 那会在主线程上等 PhotoKit 解码，
    /// 指数上千张时就是「一点搜索，整个 App 冻住」的元凶。
    /// 这里改异步，只回一次（降级帧直接丢弃），不 blocking 调用线程。
    private nonisolated static func requestImage(_ asset: PHAsset, target: CGSize) async -> UIImage? {
        await withCheckedContinuation { continuation in
            let once = ResumeOnce(continuation)
            let opts = PHImageRequestOptions()
            opts.deliveryMode = .highQualityFormat
            opts.resizeMode = .fast
            // 不等待 iCloud 下载，否则未本地化照片会把队列卡死
            opts.isNetworkAccessAllowed = false
            opts.isSynchronous = false
            PHImageManager.default().requestImage(
                for: asset, targetSize: target, contentMode: .aspectFill, options: opts
            ) { img, info in
                if let info, let degraded = info[PHImageResultIsDegradedKey] as? Bool, degraded {
                    return
                }
                once.finish(img)
            }
        }
    }
}