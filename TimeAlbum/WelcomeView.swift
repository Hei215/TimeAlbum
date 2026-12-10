import SwiftUI
import Photos

/// 首次启动的欢迎 / 引导页
///
/// 取向：苹果那边的一屏一件事——大图标 + 粗标题 + 一句说明，
/// 底部一颗液态玻璃主按钮，右上角随时跳过。
/// 配色刻意收着：不做彩虹渐变，只有一个克制的蓝，背景近白（深色下近黑）。
/// 图标动效是「关键帧 + 一次性」：每屏进去时按符号本身的样子演一个小动作，播完就停在终态。
struct WelcomeView: View {
    @ObservedObject var photoManager: PhotoManager
    /// 点「开始使用」/「跳过」时回调，由宿主写入 hasSeenWelcome
    var onFinish: () -> Void

    @State private var page = 0
    @State private var appeared = false
    @State private var requesting = false

    /// 唯一强调色（系统蓝）
    private let accent = Color(red: 0.0, green: 0.478, blue: 1.0)

    private struct Item {
        let symbol: String
        let title: String
        let subtitle: String
        let bullets: [String]
    }

    private let items: [Item] = [
        Item(symbol: "sparkles",
             title: "告别繁杂\n回归简约",
             subtitle: "告别原生相册错综复杂的排列方式，用时间排序，简洁高效。",
             bullets: ["一条时间线，按天自动分组", "缩略图整齐对齐，滚动不跳", "打开即用，没有多余步骤"]),
        Item(symbol: "square.grid.3x3.fill",
             title: "干净利落的\n网格浏览",
             subtitle: "正方形缩略图、精确对齐，滚动时不会跳、不会错位。",
             bullets: ["点开即大图，原生缩放转场", "长按进多选，滑动成片框选", "批量分享、删除、加入相簿"]),
        Item(symbol: "heart.text.square.fill",
             title: "相簿与收藏\n和系统打通",
             subtitle: "这里收藏的照片，系统「照片」里也是收藏；反之一样。",
             bullets: ["固定一个「收藏」相簿", "自建相簿、智能相簿都在", "可改封面、可置顶"]),
        Item(symbol: "circle.hexagongrid.fill",
             title: "高级好看\n看得见的质感",
             subtitle: "界面用苹果原生的液态玻璃材质，通透、有厚度，还可以自定义模糊。",
             bullets: ["原生 Liquid Glass 折射质感", "背景模糊强度自己调", "深浅色自动适配"]),
        Item(symbol: "lock.fill",
             title: "照片只留在\n你自己的手机里",
             subtitle: "不联网、不上传、不做任何云端分析，权限只用来读取本地相册。",
             bullets: ["全部处理在本机完成", "不需要注册账号", "随时可在系统设置里收回权限"])
    ]

    private var isLast: Bool { page >= items.count - 1 }

    var body: some View {
        ZStack {
            backdrop

            VStack(spacing: 0) {
                topBar

                TabView(selection: $page) {
                    ForEach(items.indices, id: \.self) { index in
                        slide(items[index], index: index)
                            .tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                footer
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear {
            withAnimation(.spring(response: 0.7, dampingFraction: 0.85)) { appeared = true }
        }
    }

    // MARK: - 组件

    /// 背景：系统底色 + 一点极淡的中心光，不做彩色光斑
    private var backdrop: some View {
        Color(.systemBackground)
            .overlay {
                RadialGradient(colors: [accent.opacity(0.10), .clear],
                               center: UnitPoint(x: 0.5, y: 0.30),
                               startRadius: 20, endRadius: 420)
            }
            .ignoresSafeArea()
    }

    private var topBar: some View {
        HStack {
            Color.clear.frame(width: 60, height: 36)
            Spacer()
            Button {
                finish()
            } label: {
                Text(isLast ? "完成" : "跳过")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.8))
                    .padding(.horizontal, 16)
                    .frame(height: 36)
                    .liquidGlass(Capsule(), interactive: true)
            }
            .buttonStyle(.plain)
            .opacity(isLast ? 0 : 1)
            .animation(.easeOut(duration: 0.2), value: isLast)
        }
        .padding(.horizontal, 20)
        .padding(.top, 6)
    }

    private func slide(_ item: Item, index: Int) -> some View {
        VStack(spacing: 0) {
            Spacer(minLength: 10)

            glyph(for: item, index: index)

            Spacer(minLength: 30)

            VStack(spacing: 12) {
                Text(item.title)
                    .font(.system(size: 32, weight: .bold))
                    .multilineTextAlignment(.center)
                    .lineSpacing(2)
                    .foregroundStyle(.primary)

                Text(item.subtitle)
                    .font(.system(size: 16))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 28)
            }
            .opacity(appeared ? 1 : 0)
            .offset(y: appeared ? 0 : 10)
            .animation(.easeOut(duration: 0.5).delay(0.1), value: appeared)

            Spacer(minLength: 26)

            VStack(alignment: .leading, spacing: 12) {
                ForEach(item.bullets, id: \.self) { line in
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 17, height: 17)
                            .background(Circle().fill(accent.opacity(0.9)))
                        Text(line)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(.primary.opacity(0.8))
                        Spacer(minLength: 0)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .liquidGlass(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .padding(.horizontal, 26)
            .opacity(appeared ? 1 : 0)
            .offset(y: appeared ? 0 : 14)
            .animation(.easeOut(duration: 0.55).delay(0.16), value: appeared)

            Spacer(minLength: 12)
        }
        .padding(.bottom, 6)
    }

    /// 图标：不套玻璃方框，直接把符号放大。
    /// 每一屏进到眼前时，按符号本身的样子播一次关键帧小动画，播完停住。
    @ViewBuilder
    private func glyph(for item: Item, index: Int) -> some View {
        ZStack {
            Circle()
                .fill(accent.opacity(0.10))
                .frame(width: 230, height: 230)
                .blur(radius: 34)

            switch index {
            case 0:
                // 星光：从外面收进来，闪一下落位
                SparkleGlyph(symbol: item.symbol, accent: accent, active: page == index)
            case 1:
                // 九宫格：一格一格铺开
                GridGlyph(accent: accent, active: page == index)
            case 2:
                // 收藏：实心心跳一下
                HeartGlyph(symbol: item.symbol, accent: accent, active: page == index)
            case 3:
                // 玻璃质感：整体拧 90° 到位，像一块玻璃转正
                SpinGlyph(symbol: item.symbol, accent: accent, active: page == index)
            default:
                // 锁：打开着，咔嗒扣上，停住
                LockGlyph(accent: accent, active: page == index)
            }
        }
        .frame(height: 230)
    }

    private var footer: some View {
        VStack(spacing: 20) {
            HStack(spacing: 8) {
                ForEach(items.indices, id: \.self) { index in
                    Capsule()
                        .fill(index == page ? Color.primary.opacity(0.7) : Color.primary.opacity(0.16))
                        .frame(width: index == page ? 20 : 7, height: 7)
                        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: page)
                }
            }

            Button {
                if isLast {
                    Task {
                        requesting = true
                        await photoManager.requestAuthorization()
                        requesting = false
                        finish()
                    }
                } else {
                    withAnimation(.spring(response: 0.45, dampingFraction: 0.85)) {
                        page += 1
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    if requesting {
                        ProgressView().tint(.white)
                    } else {
                        Text(isLast ? "允许访问相册并开始" : "继续")
                            .font(.system(size: 17, weight: .semibold))
                        Image(systemName: isLast ? "photo.on.rectangle" : "chevron.right")
                            .font(.system(size: 13, weight: .bold))
                    }
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 54)
                .liquidGlass(Capsule(), tint: accent.opacity(0.92), interactive: true)
                .overlay {
                    Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.8)
                }
            }
            .buttonStyle(.plain)
            .disabled(requesting)
            .padding(.horizontal, 26)

            if isLast {
                Text("照片只在本机读取，不会被上传")
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.bottom, 16)
    }

    private func finish() {
        withAnimation(.easeInOut(duration: 0.25)) { onFinish() }
    }
}

// MARK: - 会动的图标（关键帧 · 只播一遍）

private struct GlyphPose {
    var scale: CGFloat = 1
    var rotation: Double = 0
    var opacity: Double = 1
    var offsetY: CGFloat = 0
}

private struct GlyphBase: View {
    let symbol: String
    let accent: Color
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 104, weight: .regular))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(
                LinearGradient(colors: [accent, accent.opacity(0.6)],
                               startPoint: .top, endPoint: .bottom)
            )
    }
}

/// 星光：从外面缩着飞进来，闪开落位
private struct SparkleGlyph: View {
    let symbol: String
    let accent: Color
    let active: Bool
    @State private var trigger = 0

    var body: some View {
        GlyphBase(symbol: symbol, accent: accent)
            .keyframeAnimator(initialValue: GlyphPose(scale: 0.5, rotation: -28, opacity: 0, offsetY: 16),
                              trigger: trigger) { view, pose in
                view
                    .scaleEffect(pose.scale)
                    .rotationEffect(.degrees(pose.rotation))
                    .opacity(pose.opacity)
                    .offset(y: pose.offsetY)
            } keyframes: { _ in
                KeyframeTrack(\.opacity) {
                    LinearKeyframe(1.0, duration: 0.18)
                }
                KeyframeTrack(\.scale) {
                    SpringKeyframe(1.14, duration: 0.30, spring: .bouncy)
                    SpringKeyframe(1.00, duration: 0.34, spring: .smooth)
                }
                KeyframeTrack(\.rotation) {
                    CubicKeyframe(6, duration: 0.26)
                    CubicKeyframe(0, duration: 0.32)
                }
                KeyframeTrack(\.offsetY) {
                    CubicKeyframe(0, duration: 0.40)
                }
            }
            .onAppear { if active { trigger = 1 } }
            .onChange(of: active) { _, on in if on, trigger == 0 { trigger = 1 } }
    }
}

/// 收藏：实心的心，跳一下
private struct HeartGlyph: View {
    let symbol: String
    let accent: Color
    let active: Bool
    @State private var trigger = 0

    var body: some View {
        GlyphBase(symbol: symbol, accent: accent)
            .keyframeAnimator(initialValue: GlyphPose(opacity: 0), trigger: trigger) { view, pose in
                view
                    .scaleEffect(pose.scale)
                    .opacity(pose.opacity)
            } keyframes: { _ in
                KeyframeTrack(\.opacity) {
                    LinearKeyframe(1.0, duration: 0.16)
                }
                KeyframeTrack(\.scale) {
                    SpringKeyframe(1.18, duration: 0.20, spring: .bouncy)
                    SpringKeyframe(0.96, duration: 0.16, spring: .smooth)
                    SpringKeyframe(1.06, duration: 0.14, spring: .smooth)
                    SpringKeyframe(1.00, duration: 0.22, spring: .smooth)
                }
            }
            .onAppear { if active { trigger = 1 } }
            .onChange(of: active) { _, on in if on, trigger == 0 { trigger = 1 } }
    }
}

/// 玻璃质感：拧 90° 转正，像一块玻璃落位
private struct SpinGlyph: View {
    let symbol: String
    let accent: Color
    let active: Bool
    @State private var trigger = 0

    var body: some View {
        GlyphBase(symbol: symbol, accent: accent)
            .keyframeAnimator(initialValue: GlyphPose(scale: 0.82, rotation: -30, opacity: 0),
                              trigger: trigger) { view, pose in
                view
                    .scaleEffect(pose.scale)
                    .rotationEffect(.degrees(pose.rotation))
                    .opacity(pose.opacity)
            } keyframes: { _ in
                KeyframeTrack(\.opacity) {
                    LinearKeyframe(1.0, duration: 0.24)
                }
                KeyframeTrack(\.rotation) {
                    SpringKeyframe(90, duration: 0.85, spring: .smooth)
                }
                KeyframeTrack(\.scale) {
                    CubicKeyframe(1.06, duration: 0.42)
                    CubicKeyframe(1.00, duration: 0.43)
                }
            }
            .onAppear { if active { trigger = 1 } }
            .onChange(of: active) { _, on in if on, trigger == 0 { trigger = 1 } }
    }
}

/// 九宫格：九块方块按顺序一块块落下，落完就静止
private struct GridGlyph: View {
    let accent: Color
    let active: Bool

    @State private var shown = false

    private let side: CGFloat = 104

    var body: some View {
        let unit = side / 3
        let cell = unit * 0.74
        let gap = unit * 0.26

        VStack(spacing: gap) {
            ForEach(0..<3, id: \.self) { row in
                HStack(spacing: gap) {
                    ForEach(0..<3, id: \.self) { col in
                        RoundedRectangle(cornerRadius: cell * 0.26, style: .continuous)
                            .fill(
                                LinearGradient(colors: [accent, accent.opacity(0.55)],
                                               startPoint: .top, endPoint: .bottom)
                            )
                            .frame(width: cell, height: cell)
                            .scaleEffect(shown ? 1 : 0.45)
                            .opacity(shown ? 1 : 0)
                            .animation(
                                .spring(response: 0.42, dampingFraction: 0.64)
                                    .delay(0.12 + Double(row * 3 + col) * 0.055),
                                value: shown
                            )
                    }
                }
            }
        }
        .frame(width: side, height: side)
        .onAppear {
            if active { shown = true }
        }
        .onChange(of: active) { _, on in
            if on, !shown { shown = true }
        }
    }
}

/// 锁：打开着出现 → 咔嗒扣上 → 轻微回弹 → 停住（不循环）
private struct LockGlyph: View {
    let accent: Color
    let active: Bool

    @State private var closed = false
    @State private var squeeze: CGFloat = 1
    @State private var visible = false
    @State private var started = false

    var body: some View {
        Image(systemName: closed ? "lock.fill" : "lock.open.fill")
            .font(.system(size: 104, weight: .regular))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(
                LinearGradient(colors: [accent, accent.opacity(0.6)],
                               startPoint: .top, endPoint: .bottom)
            )
            .contentTransition(.symbolEffect(.replace))
            .scaleEffect(x: squeeze, y: 1)
            .opacity(visible ? 1 : 0)
            .task(id: active) {
                guard active, !started else { return }
                started = true
                withAnimation(.easeOut(duration: 0.25)) { visible = true }
                try? await Task.sleep(nanoseconds: 650_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.spring(response: 0.36, dampingFraction: 0.62)) {
                    closed = true
                    squeeze = 1.07
                }
                try? await Task.sleep(nanoseconds: 260_000_000)
                guard !Task.isCancelled else { return }
                withAnimation(.spring(response: 0.34, dampingFraction: 0.78)) { squeeze = 1.0 }
            }
    }
}