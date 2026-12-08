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
            _ = await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                PHImageManager.default().requestImage(
                    for: asset, targetSize: target, contentMode: .aspectFill, options: options
                ) { img, _ in
                    if let img { image = img }
                    cont.resume()
                }
            }
        }
    }
}
