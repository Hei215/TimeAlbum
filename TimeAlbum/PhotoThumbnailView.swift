import SwiftUI
import Photos

/// 缩略图内存缓存。
/// 捏合改列数时网格会整体重建，若没有缓存，每个 cell 都要重新请求图片、会闪白。
/// 缓存命中时在 init 里直接拿到图，重建当帧就有内容。
enum ThumbnailCache {
    static let shared: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        // 5 列时每格约 90pt，3 倍屏也就是 270px；280px 的缩略图解码后约 320KB。
        // 240 张封顶 ≈ 30MB，正好落在这条内存线内，不会再出现「刚滚过去就又被淘汰」的抖动。
        cache.countLimit = 240
        cache.totalCostLimit = 30 * 1024 * 1024
        return cache
    }()

    /// 估算占用（NSCache 不暴露已用字节，自己记账，够设置页显示）
    private static let lock = NSLock()
    nonisolated(unsafe) private static var bytes: Int = 0
    nonisolated(unsafe) private static var count: Int = 0

    static var usedBytes: Int {
        lock.lock(); defer { lock.unlock() }
        return bytes
    }

    static var usedCount: Int {
        lock.lock(); defer { lock.unlock() }
        return count
    }

    static func store(_ image: UIImage, forKey key: NSString) {
        let cost = Int(image.size.width * image.size.height * 4)
        shared.setObject(image, forKey: key, cost: cost)
        lock.lock()
        bytes += cost
        count += 1
        lock.unlock()
    }

    static func clear() {
        shared.removeAllObjects()
        lock.lock(); bytes = 0; count = 0; lock.unlock()
    }
}

/// 单次请求只回调一次，给 await 用。
/// PhotoKit 的 opportunistic 模式可能回调多次（先模糊后清晰），
/// continuation 只能恢复一次，这里加锁做一次性保护。
final class ResumeOnce: @unchecked Sendable {
    private var cont: CheckedContinuation<UIImage?, Never>?
    private let lock = NSLock()

    init(_ cont: CheckedContinuation<UIImage?, Never>) { self.cont = cont }

    func finish(_ image: UIImage?) {
        lock.lock()
        let c = cont
        cont = nil
        lock.unlock()
        c?.resume(returning: image)
    }
}

enum PhotoImageLoader {
    /// 统一的缩略图请求：本地优先、不打网络、快速解码
    static func load(_ asset: PHAsset, target: CGSize) async -> UIImage? {
        await withCheckedContinuation { cont in
            let once = ResumeOnce(cont)
            let options = PHImageRequestOptions()
            // 缩略图只读本地；iCloud 照片等点进大图再下载，避免滚动时批量联网
            options.isNetworkAccessAllowed = false
            options.deliveryMode = .opportunistic
            options.resizeMode = .fast
            PHImageManager.default().requestImage(
                for: asset, targetSize: target, contentMode: .aspectFill, options: options
            ) { image, info in
                if let image {
                    once.finish(image)
                    return
                }
                // 模糊版还没出图就等下一帧；报错或被取消才收尾
                if let info {
                    let degraded = info[PHImageResultIsDegradedKey] as? Bool ?? false
                    if degraded { return }
                }
                once.finish(nil)
            }
        }
    }
}

/// 缩略图请求闸门：同时最多 8 个在跑。
/// 首屏 200 张铺下来时，如果不限流，一拍就是一两百个 requestImage，
/// PhotoKit 内部队列被塞满，最先请求的那几张反而最后到，看起来就是「半天不出图」。
actor ThumbnailGate {
    static let shared = ThumbnailGate(limit: 8)

    private let limit: Int
    private var active = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(limit: Int) { self.limit = limit }

    func acquire() async {
        if active < limit {
            active += 1
            return
        }
        await withCheckedContinuation { waiters.append($0) }
        active += 1
    }

    func release() {
        active = max(0, active - 1)
        if !waiters.isEmpty {
            let next = waiters.removeFirst()
            next.resume()
        }
    }
}

/// 单个照片缩略图：从 PHAsset 异步加载
struct PhotoThumbnailView: View {
    let asset: PHAsset
    @State private var image: UIImage?
    @State private var requestID: PHImageRequestID?

    init(asset: PHAsset) {
        self.asset = asset
        // 先同步取缓存：网格因捏合重建时不会闪白
        _image = State(initialValue: ThumbnailCache.shared.object(
            forKey: asset.localIdentifier as NSString
        ))
    }

    var body: some View {
        ZStack {
            if let image = image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Rectangle()
                    .fill(Color.gray.opacity(0.18))
            }
        }
        .clipped()
        .task(id: asset.localIdentifier) {
            if let requestID {
                PHImageManager.default().cancelImageRequest(requestID)
                self.requestID = nil
            }
            // 每次都按当前 asset 重置，避免 cell 复用时显示上一张照片。
            let key = asset.localIdentifier as NSString
            image = ThumbnailCache.shared.object(forKey: key)
            if image != nil { return }

            // 排队，最多 8 个同时在跑
            await ThumbnailGate.shared.acquire()

            // 排队期间可能已经滚走 / 被复用
            if Task.isCancelled {
                await ThumbnailGate.shared.release()
                return
            }

            // 按实际显示尺寸请求：5 列每格 ≈ 90pt × 3 倍屏 = 270px。
            // 原来一律要 360px，单张解码内存大 1.9 倍，长列表滚起来内存曲线一路往上爬。
            let target = CGSize(width: 280, height: 280)
            let loaded = await PhotoImageLoader.load(asset, target: target)

            await ThumbnailGate.shared.release()

            guard let img = loaded else { return }
            ThumbnailCache.store(img, forKey: key)
            image = img
        }
        .onDisappear {
            if let requestID {
                PHImageManager.default().cancelImageRequest(requestID)
                self.requestID = nil
            }
        }
    }
}