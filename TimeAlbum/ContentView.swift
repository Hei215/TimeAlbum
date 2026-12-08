import SwiftUI
import Photos

struct ContentView: View {
    @StateObject private var photoManager = PhotoManager()
    @State private var viewingGroup: PhotoDayGroup?
    @State private var startIndex = 0

    private let columns = Array(
        repeating: GridItem(.flexible(), spacing: 2), count: 4
    )

    var body: some View {
        NavigationStack {
            Group {
                switch photoManager.authorizationStatus {
                case .authorized, .limited:
                    photoGrid
                case .notDetermined:
                    requestView
                default:
                    deniedView
                }
            }
            .navigationTitle("时光相册")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if photoManager.authorizationStatus == .authorized ||
                        photoManager.authorizationStatus == .limited {
                        Menu {
                            Button {
                                Task { await photoManager.loadPhotos() }
                            } label: {
                                Label("刷新", systemImage: "arrow.clockwise")
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                    }
                }
            }
        }
        .task {
            if photoManager.authorizationStatus == .notDetermined {
                await photoManager.requestAuthorization()
            } else if photoManager.authorizationStatus == .authorized ||
                        photoManager.authorizationStatus == .limited {
                await photoManager.loadPhotos()
            }
        }
        .fullScreenCover(item: $viewingGroup) { group in
            PhotoDetailView(assets: group.assets, startIndex: startIndex) {
                Task { await photoManager.loadPhotos() }
            }
        }
    }

    // MARK: - 照片网格（按天分段）
    private var photoGrid: some View {
        Group {
            if photoManager.isLoading && photoManager.groups.isEmpty {
                ProgressView("正在读取照片…")
            } else if photoManager.groups.isEmpty {
                VStack(spacing: 14) {
                    Image(systemName: "photo.stack")
                        .font(.system(size: 48))
                        .foregroundStyle(.secondary)
                    Text("没有照片")
                        .font(.title3.weight(.semibold))
                    Text("相册里还没有照片")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 28) {
                        ForEach(photoManager.groups) { group in
                            daySection(group)
                        }
                    }
                    .padding(.horizontal, 2)
                    .padding(.top, 8)
                }
            }
        }
    }

    private func daySection(_ group: PhotoDayGroup) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(group.title)
                    .font(.title3.weight(.semibold))
                Text(group.weekday)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(group.assets.count) 张")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)

            LazyVGrid(columns: columns, spacing: 2) {
                ForEach(Array(group.assets.enumerated()), id: \.offset) { index, asset in
                    Button {
                        startIndex = index
                        viewingGroup = group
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

    // MARK: - 权限视图
    private var requestView: some View {
        VStack(spacing: 20) {
            Image(systemName: "photo.stack")
                .font(.system(size: 64))
                .foregroundStyle(.blue)
            Text("按时间整理你的照片")
                .font(.title2.weight(.bold))
            Text("需要访问照片，才能按拍摄日期把照片分组展示。照片只在本机处理，不会上传。")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Button {
                Task { await photoManager.requestAuthorization() }
            } label: {
                Text("允许访问照片")
                    .fontWeight(.semibold)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        }
    }

    private var deniedView: some View {
        VStack(spacing: 16) {
            Image(systemName: "lock.shield")
                .font(.system(size: 56))
                .foregroundStyle(.orange)
            Text("无法访问照片")
                .font(.title2.weight(.bold))
            Text("请到 设置 → 隐私与安全性 → 照片 中，把「时光相册」设为允许访问全部照片。")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
    }
}
