import SwiftUI
import Photos

/// 视觉识别搜索界面：搜物体/场景、图中文字、日期地点
struct SearchView: View {
    @ObservedObject var photoManager: PhotoManager
    @StateObject private var search = PhotoSearch()
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var allAssets: [PHAsset] = []
    @State private var previewAsset: PHAsset?

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 4)
    private let hotWords = ["猫", "海", "食物", "日落", "咖啡", "汽车", "花", "生日"]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // 搜索框
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("搜图中物体 / 文字 / 日期地点", text: $query)
                        .textFieldStyle(.plain)
                        .autocorrectionDisabled()
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(12)
                .liquidGlass(RoundedRectangle(cornerRadius: 14), interactive: true)
                .padding(.horizontal, 14)
                .padding(.top, 8)

                contentBody
            }
            .navigationTitle("搜索")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .task {
            // 汇总所有未删除照片
            let excluded = Set(photoManager.groups.flatMap { $0.assets }.map { $0.localIdentifier })
            var arr: [PHAsset] = []
            for g in photoManager.groups { arr.append(contentsOf: g.assets) }
            allAssets = arr
            // 后台建立识别索引（首次较慢，之后走缓存）
            await search.buildIndex(assets: arr)
        }
        .onChange(of: query) { _, new in
            Task { await search.search(query: new, in: allAssets) }
        }
        .fullScreenCover(item: $previewAsset) { asset in
            SimplePhotoViewer(asset: asset, onClose: { previewAsset = nil })
        }
    }

    @ViewBuilder
    private var contentBody: some View {
        if search.isIndexing {
            VStack(spacing: 16) {
                ProgressView()
                Text("正在识别照片内容 \(search.indexedCount)/\(allAssets.count)…")
                    .font(.subheadline).foregroundStyle(.secondary)
                Text("首次建立索引较慢，之后搜索会很快")
                    .font(.caption).foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if query.trimmingCharacters(in: .whitespaces).isEmpty {
            // 热门搜索
            VStack(alignment: .leading, spacing: 14) {
                Text("热门搜索").font(.headline).padding(.horizontal, 4)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 10) {
                    ForEach(hotWords, id: \.self) { w in
                        Button { query = w } label: {
                            Text(w).font(.subheadline).padding(.vertical, 10)
                                .frame(maxWidth: .infinity)
                                .liquidGlass(RoundedRectangle(cornerRadius: 12), interactive: true)
                        }
                        .buttonStyle(.plain)
                    }
                }
                Spacer()
                Text("用 Vision 框架识别：物体/场景 · 图中文字 · 日期地点")
                    .font(.caption).foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity).multilineTextAlignment(.center)
            }
            .padding()
        } else if search.results.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "magnifyingglass").font(.system(size: 48)).foregroundStyle(.secondary)
                Text("没有找到与「\(query)」相关的照片").font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                Text("找到 \(search.results.count) 张")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
                LazyVGrid(columns: columns, spacing: 2) {
                    ForEach(search.results, id: \.asset.localIdentifier) { item in
                        Button { previewAsset = item.asset } label: {
                            ZStack(alignment: .topLeading) {
                                PhotoThumbnailView(asset: item.asset)
                                    .aspectRatio(1, contentMode: .fill)
                                    .clipped()
                                Text(item.kind)
                                    .font(.system(size: 9))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 5).padding(.vertical, 3)
                                    .background(kindColor(item.kind))
                                    .clipShape(Capsule())
                                    .padding(5)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func kindColor(_ kind: String) -> Color {
        switch kind {
        case "物体识别": return .blue
        case "图中文字": return .green
        default: return .orange
        }
    }
}

/// 搜索结果大图预览
struct SimplePhotoViewer: View {
    let asset: PHAsset
    let onClose: () -> Void
    @State private var image: UIImage?

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                if let image = image {
                    Image(uiImage: image).resizable().scaledToFit()
                } else {
                    ProgressView().tint(.white)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { onClose() }
                }
            }
            .toolbarColorScheme(.dark, for: .navigationBar)
        }
        .task {
            let opts = PHImageRequestOptions()
            opts.deliveryMode = .highQualityFormat
            opts.isNetworkAccessAllowed = true
            _ = await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                PHImageManager.default().requestImage(for: asset, targetSize: PHImageManagerMaximumSize,
                    contentMode: .aspectFit, options: opts) { img, _ in
                    if let img { image = img }
                    cont.resume()
                }
            }
        }
    }
}
