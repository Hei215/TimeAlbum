import SwiftUI
import Photos

/// 视觉识别搜索界面：搜物体/场景、图中文字、日期地点
/// 搜索结果面板：挂在相册页里原地展开，不再整页弹层。
/// 只负责「结果长什么样」，滚动交给外层 ScrollView。
struct SearchResultsPane: View {
    @ObservedObject var search: PhotoSearch
    let allAssets: [PHAsset]
    @Binding var query: String
    var onSelect: (PHAsset) -> Void
    /// 索引中途取消：停任务，已识别的结果留着
    var onCancelIndex: () -> Void = {}
    /// 断点续建
    var onContinueIndex: () -> Void = {}

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 4)
    private let hotWords = ["猫", "海", "食物", "日落", "咖啡", "汽车", "花", "生日"]

    var body: some View {
        if search.isIndexing {
            VStack(spacing: 14) {
                ProgressView()
                Text("正在识别照片内容 \(search.indexedCount)/\(max(1, allAssets.count))")
                    .font(.system(size: 15, weight: .medium))
                    .monospacedDigit()
                Text("还剩 \(search.pendingCount) 张，随时可以取消，下次从这儿接着建")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button(role: .destructive) {
                    onCancelIndex()
                } label: {
                    Text("取消索引")
                        .font(.system(size: 14, weight: .medium))
                        .padding(.horizontal, 18)
                        .frame(height: 36)
                        .liquidGlass(Capsule(), tint: Color.red.opacity(0.10), interactive: true)
                }
                .buttonStyle(.plain)
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 140)
        } else if search.pendingCount > 0 && query.trimmingCharacters(in: .whitespaces).isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                // 上次没建完：不自动重跑，给一个明确的「继续」
                Button {
                    onContinueIndex()
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "arrow.clockwise.circle.fill")
                            .font(.system(size: 22))
                            .foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("继续索引 \(search.pendingCount) 张")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.primary)
                            Text("已建立 \(search.indexedTotal) 张的识别结果")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 62)
                    .liquidGlass(RoundedRectangle(cornerRadius: 16, style: .continuous), interactive: true)
                    .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)

                Text("热门搜索")
                    .font(.system(size: 15, weight: .semibold))
                    .padding(.horizontal, 4)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 10) {
                    ForEach(hotWords, id: \.self) { w in
                        Button { query = w } label: {
                            Text(w)
                                .font(.system(size: 14))
                                .padding(.vertical, 10)
                                .frame(maxWidth: .infinity)
                                .liquidGlass(RoundedRectangle(cornerRadius: 12), interactive: true)
                        }
                        .buttonStyle(.plain)
                    }
                }
                Text("识别范围：物体 / 场景 · 图中文字 · 日期地点")
                    .font(.system(size: 12)).foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 18)
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
        } else if query.trimmingCharacters(in: .whitespaces).isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                Text("热门搜索")
                    .font(.system(size: 15, weight: .semibold))
                    .padding(.horizontal, 4)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 10) {
                    ForEach(hotWords, id: \.self) { w in
                        Button { query = w } label: {
                            Text(w)
                                .font(.system(size: 14))
                                .padding(.vertical, 10)
                                .frame(maxWidth: .infinity)
                                .liquidGlass(RoundedRectangle(cornerRadius: 12), interactive: true)
                        }
                        .buttonStyle(.plain)
                    }
                }
                Text("识别范围：物体 / 场景 · 图中文字 · 日期地点")
                    .font(.system(size: 12)).foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 18)
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
        } else if search.results.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "magnifyingglass").font(.system(size: 44)).foregroundStyle(.secondary)
                Text("没有找到与「\(query)」相关的照片")
                    .font(.system(size: 14)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 140)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Text("找到 \(search.results.count) 张")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                LazyVGrid(columns: columns, spacing: 2) {
                    ForEach(search.results, id: \.asset.localIdentifier) { item in
                        Button { onSelect(item.asset) } label: {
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
                .padding(.horizontal, 2)
            }
            .padding(.top, 6)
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
            PHImageManager.default().requestImage(for: asset, targetSize: PHImageManagerMaximumSize,
                contentMode: .aspectFit, options: opts) { img, _ in
                if let img { image = img }
            }
        }
    }
}
