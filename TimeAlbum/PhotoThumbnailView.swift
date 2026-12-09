import SwiftUI
import Photos

/// 缩略图内存缓存。
/// 捏合改列数时网格会整体重建，若没有缓存，每个 cell 都要重新请求图片、会闪白。
/// 缓存命中时在 init 里直接拿到图，重建当帧就有内容。
enum ThumbnailCache {
    static let shared: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 300
        cache.totalCostLimit = 48 * 1024 * 1024    // 48MB：缩略图无需长期占用大量内存
        return cache
    }()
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

            // 按实际显示尺寸请求，不固定请求 500px。快速滚动/捏合时减少解码开销。
            let target = CGSize(width: 360, height: 360)
            let options = PHImageRequestOptions()
            // 缩略图只读本地；iCloud 照片等点进大图再下载，避免滚动时批量联网。
            options.isNetworkAccessAllowed = false
            options.deliveryMode = .opportunistic
            options.resizeMode = .fast
            requestID = PHImageManager.default().requestImage(
                for: asset, targetSize: target, contentMode: .aspectFill, options: options
            ) { img, _ in
                guard let img else { return }
                let cost = Int(img.size.width * img.size.height * 4)
                ThumbnailCache.shared.setObject(img, forKey: key, cost: cost)
                DispatchQueue.main.async { image = img }
            }
        }
        .onDisappear {
            if let requestID {
                PHImageManager.default().cancelImageRequest(requestID)
                self.requestID = nil
            }
        }
    }
}
