import SwiftUI
import Photos

/// 相簿页：展示系统相册里的所有相簿，与「照片」App 同步
struct AlbumsView: View {
    @ObservedObject var photoManager: PhotoManager
    @State private var openAlbum: AlbumModel?

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 14), count: 3)

    var body: some View {
        Group {
            if photoManager.albums.isEmpty {
                VStack(spacing: 14) {
                    Image(systemName: "square.stack.3d.up").font(.system(size: 48)).foregroundStyle(.secondary)
                    Text("没有相簿").font(.title3.weight(.semibold))
                    Text("系统相册里还没有相簿").font(.subheadline).foregroundStyle(.secondary)
                }
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 20) {
                        ForEach(photoManager.albums) { album in
                            albumCard(album)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 6)
                    .padding(.bottom, 110)
                }
            }
        }
        .fullScreenCover(item: $openAlbum) { album in
            AlbumDetailView(album: album)
        }
    }

    private func albumCard(_ album: AlbumModel) -> some View {
        Button { openAlbum = album } label: {
            VStack(spacing: 7) {
                ZStack(alignment: .bottomTrailing) {
                    if let cover = album.coverAsset {
                        AlbumCoverView(asset: cover)
                            .frame(maxWidth: .infinity)
                            .aspectRatio(1, contentMode: .fill)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                    } else {
                        RoundedRectangle(cornerRadius: 14)
                            .fill(Color.gray.opacity(0.2))
                            .aspectRatio(1, contentMode: .fill)
                    }
                    Text("\(album.count)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.black.opacity(0.42))
                        .clipShape(Capsule())
                        .padding(8)
                }
                Text(album.title)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
    }
}

/// 相簿封面缩略图
struct AlbumCoverView: View {
    let asset: PHAsset
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image = image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                Rectangle().fill(Color.gray.opacity(0.25))
            }
        }
        .task(id: asset.localIdentifier) {
            let options = PHImageRequestOptions()
            options.deliveryMode = .opportunistic
            options.resizeMode = .fast
            _ = await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                PHImageManager.default().requestImage(
                    for: asset, targetSize: CGSize(width: 300, height: 300),
                    contentMode: .aspectFill, options: options
                ) { img, _ in
                    if let img { image = img }
                    cont.resume()
                }
            }
        }
    }
}

/// 相簿详情：该相簿内的照片网格，与系统相册同步
struct AlbumDetailView: View {
    let album: AlbumModel
    @Environment(\.dismiss) private var dismiss
    @State private var assets: [PHAsset] = []
    @State private var viewingIndex: Int?
    @State private var isLoading = true

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 4)

    var body: some View {
        NavigationStack {
            Group {
                if isLoading {
                    ProgressView("正在读取相簿…")
                } else if assets.isEmpty {
                    VStack(spacing: 14) {
                        Image(systemName: "photo").font(.system(size: 48)).foregroundStyle(.secondary)
                        Text("相簿是空的").font(.title3.weight(.semibold))
                    }
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 2) {
                            ForEach(Array(assets.enumerated()), id: \.offset) { index, asset in
                                Button {
                                    viewingIndex = index
                                } label: {
                                    PhotoThumbnailView(asset: asset)
                                        .aspectRatio(1, contentMode: .fill)
                                        .clipped()
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .padding(.horizontal, 2)
                    }
                }
            }
            .navigationTitle(album.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .task {
            let options = PHFetchOptions()
            options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
            let result = PHAsset.fetchAssets(in: album.collection, options: options)
            var arr: [PHAsset] = []
            arr.reserveCapacity(result.count)
            result.enumerateObjects { asset, _, _ in arr.append(asset) }
            assets = arr
            isLoading = false
        }
        .fullScreenCover(item: Binding(
            get: { viewingIndex.map { AlbumPhotoItem(index: $0) } },
            set: { viewingIndex = $0?.index }
        )) { item in
            AlbumPhotoViewer(assets: assets, startIndex: item.index, onClose: { viewingIndex = nil })
        }
    }
}

struct AlbumPhotoItem: Identifiable {
    let index: Int
    var id: Int { index }
}

/// 相簿内照片大图查看（翻页 + 双击缩放）
struct AlbumPhotoViewer: View {
    let assets: [PHAsset]
    let startIndex: Int
    let onClose: () -> Void
    @State private var index: Int
    @State private var scale: CGFloat = 1

    init(assets: [PHAsset], startIndex: Int, onClose: @escaping () -> Void) {
        self.assets = assets
        self.startIndex = startIndex
        self.onClose = onClose
        _index = State(initialValue: startIndex)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                TabView(selection: $index) {
                    ForEach(assets.indices, id: \.self) { i in
                        AlbumFullImageView(asset: assets[i], scale: $scale)
                            .tag(i)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("完成") { onClose() }
                }
                ToolbarItem(placement: .principal) {
                    Text("\(index + 1) / \(assets.count)")
                        .foregroundStyle(.white)
                        .font(.subheadline)
                }
            }
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarColorScheme(.dark, for: .navigationBar)
        }
    }
}

/// 相簿大图（高质量 + 双击缩放）
struct AlbumFullImageView: View {
    let asset: PHAsset
    @Binding var scale: CGFloat
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image = image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(scale)
                    .onTapGesture(count: 2) {
                        withAnimation { scale = scale > 1 ? 1 : 2.5 }
                    }
            } else {
                ProgressView().tint(.white)
            }
        }
        .task {
            let options = PHImageRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.isNetworkAccessAllowed = true
            _ = await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                PHImageManager.default().requestImage(
                    for: asset, targetSize: PHImageManagerMaximumSize,
                    contentMode: .aspectFit, options: options
                ) { img, _ in
                    if let img { image = img }
                    cont.resume()
                }
            }
        }
    }
}
