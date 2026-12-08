import SwiftUI
import Photos

/// 单个照片缩略图：从 PHAsset 异步加载
struct PhotoThumbnailView: View {
    let asset: PHAsset
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image = image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Rectangle()
                    .fill(Color.gray.opacity(0.25))
                    .overlay(ProgressView().tint(.gray))
            }
        }
        .task(id: asset.localIdentifier) {
            let target = CGSize(width: 240, height: 240)
            let options = PHImageRequestOptions()
            options.isNetworkAccessAllowed = true
            options.deliveryMode = .opportunistic
            options.resizeMode = .fast
            // 回调式加载：.opportunistic 会回调多次（先低清后高清），
            // 用 withCheckedContinuation 会因重复 resume 崩溃；直接赋值，高清图自然覆盖低清图
            PHImageManager.default().requestImage(
                for: asset, targetSize: target, contentMode: .aspectFill, options: options
            ) { img, _ in
                if let img { image = img }
            }
        }
    }
}
