import SwiftUI
import UIKit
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
    /// 翻页防抖：0.25 秒内重复点击只算一次，避免连点一下跨三屏
    @State private var advancing = false

    private struct Item {
        let symbol: String
        let title: String
        let subtitle: String
        let bullets: [String]
        let color: Color
    }

    private let items: [Item] = [
        Item(symbol: "sparkles",
             title: "告别繁杂\n回归简约",
             subtitle: "告别原生相册错综复杂的排列方式，用时间排序，简洁高效。",
             bullets: ["一条时间线，按天自动分组", "缩略图整齐对齐，滚动不跳", "打开即用，没有多余步骤"],
             color: Color(red: 0.00, green: 0.48, blue: 1.00)),
        Item(symbol: "square.grid.3x3.fill",
             title: "干净利落的\n网格浏览",
             subtitle: "正方形缩略图、精确对齐，滚动时不会跳、不会错位。",
             bullets: ["点开即大图，原生缩放转场", "长按进多选，滑动成片框选", "批量分享、删除、加入相簿"],
             color: Color(red: 0.16, green: 0.75, blue: 0.62)),
        Item(symbol: "heart.text.square.fill",
             title: "相簿与收藏\n和系统打通",
             subtitle: "这里收藏的照片，系统「照片」里也是收藏；反之一样。",
             bullets: ["固定一个「收藏」相簿", "自建相簿、智能相簿都在", "可改封面、可置顶"],
             color: Color(red: 1.00, green: 0.24, blue: 0.42)),
        Item(symbol: "circle.hexagongrid.fill",
             title: "高级好看\n看得见的质感",
             subtitle: "界面用苹果原生的液态玻璃材质，通透、有厚度，还可以自定义模糊。",
             bullets: ["原生 Liquid Glass 折射质感", "背景模糊强度自己调", "深浅色自动适配"],
             color: Color(red: 0.38, green: 0.35, blue: 0.94)),
        Item(symbol: "lock.fill",
             title: "照片只留在\n你自己的手机里",
             subtitle: "不联网、不上传、不做任何云端分析，权限只用来读取本地相册。",
             bullets: ["全部处理在本机完成", "不需要注册账号", "随时可在系统设置里收回权限"],
             color: Color(red: 0.20, green: 0.72, blue: 0.38))
    ]

    private var isLast: Bool { page >= items.count - 1 }
    /// 当前页主题色：按钮、图标、光晕都跟随这一页切换
    private var accent: Color { items[page].color }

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

    /// 背景：主题色纵向柔渐变打底 + 缓慢漂移的光晕；颜色随当前页平滑过渡，不做硬分层
    private var backdrop: some View {
        ZStack {
            // 整层不透明打底：欢迎页是盖住主界面的引导层，
            // 背景不能透出下面的设置/相册页，否则两层内容叠在一起。
            Color(.systemBackground).ignoresSafeArea()
            LinearGradient(
                colors: [accent.opacity(0.14), accent.opacity(0.05), Color.clear],
                startPoint: .top, endPoint: .bottom
            )
            AuroraGlow(accent: accent)
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.6), value: page)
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
        GeometryReader { geo in
            // 整屏内容必须稳稳落在一屏里：手机插画按可用高度缩，标题/说明/三条要点依次排，
            // 不做任何 opacity 门控，避免出现「只有手机、文字全不见」。
            let glyphH = min(292, max(198, geo.size.height * 0.46))
            VStack(spacing: 0) {
                Spacer(minLength: 0)

                glyph(for: item, index: index, height: glyphH)

                Spacer(minLength: 14)

                VStack(spacing: 10) {
                    Text(item.title)
                        .font(.system(size: 30, weight: .bold))
                        .multilineTextAlignment(.center)
                        .lineSpacing(2)
                        .foregroundStyle(.primary)

                    Text(item.subtitle)
                        .font(.system(size: 15))
                        .multilineTextAlignment(.center)
                        .lineSpacing(2)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 28)
                }

                Spacer(minLength: 16)

                VStack(alignment: .leading, spacing: 10) {
                    ForEach(item.bullets, id: \.self) { line in
                        HStack(spacing: 10) {
                            Image(systemName: "checkmark")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 17, height: 17)
                                .background(Circle().fill(accent.opacity(0.9)))
                            Text(line)
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(.primary.opacity(0.82))
                            Spacer(minLength: 0)
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 15)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: AppStyle.Radius.large, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: AppStyle.Radius.large, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.8)
                }
                .padding(.horizontal, 24)

                Spacer(minLength: 0)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    /// 图标：不套玻璃方框，直接把符号放大。
    /// 每一屏进到眼前时，按符号本身的样子播一次关键帧小动画，播完停住。
    @ViewBuilder
    private func glyph(for item: Item, index: Int, height: CGFloat) -> some View {
        ZStack {
            Circle()
                .fill(accent.opacity(0.14))
                .frame(width: 230, height: 230)
                .blur(radius: 34)

            GlyphHalo(accent: accent)

            // 五屏统一是「一部手机 + 屏幕里演一件事」，只用同一个蓝。
            switch index {
            case 0:
                // 一堆乱照片按日期散成时间线
                PhoneTimelineGlyph(accent: accent, active: page == index)
            case 1:
                // 网格一格格铺开，随后后三格进入多选
                PhoneGridGlyph(accent: accent, active: page == index)
            case 2:
                // 相簿卡片浮上来，收藏那颗心填满
                PhoneAlbumGlyph(accent: accent, active: page == index)
            case 3:
                // 模糊底 + 玻璃工具条落位，模糊滑块推到右边
                PhoneGlassGlyph(accent: accent, active: page == index)
            default:
                // 屏幕暗下来，锁扣上，只留「不上传」
                PhoneLockGlyph(accent: accent, active: page == index)
            }
        }
        .frame(width: 320, height: 300)
        .scaleEffect(min(1, height / 300))
        .frame(width: 320, height: height)
    }

    private var footer: some View {
        VStack(spacing: 20) {
            HStack(spacing: 8) {
                ForEach(items.indices, id: \.self) { index in
                    Capsule()
                        .fill(index == page ? accent : Color.primary.opacity(0.16))
                        .frame(width: index == page ? 20 : 7, height: 7)
                        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: page)
                }
            }

            Button {
                // 统一轻触感：主按钮点一下给一次轻反馈
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                // 以前这里靠 withAnimation 推进 page，连点或动画没走完时点击会被丢掉，
                // 表现就是「点继续没反应」。现在点击直接推进，动画只负责视觉过渡。
                if isLast {
                    guard !requesting else { return }
                    Task {
                        requesting = true
                        await photoManager.requestAuthorization()
                        requesting = false
                        finish()
                    }
                } else {
                    advance()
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
                // 液态玻璃本身是个 UIView，点它边缘偶尔不往下传，
                // 显式声明命中区，点击一定落在按钮上
                .contentShape(Capsule())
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

    /// 翻页：立即生效，动画只是过渡；0.25 秒内的重复点击忽略
    private func advance() {
        guard !advancing else { return }
        advancing = true
        withAnimation(.spring(response: 0.4, dampingFraction: 0.9)) {
            page = min(items.count - 1, page + 1)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { advancing = false }
    }

    private func finish() {
        withAnimation(.easeInOut(duration: 0.25)) { onFinish() }
    }
}


// MARK: - 背景：缓慢流动的光

/// 几团柔焦色块静态铺在背景里；不做漂移、不做呼吸，位置固定。
private struct AuroraGlow: View {
    let accent: Color

    var body: some View {
        GeometryReader { geo in
            let w = max(geo.size.width, 1)
            let h = max(geo.size.height, 1)
            ZStack {
                blob(accent.opacity(0.50), size: w * 1.05)
                    .offset(x: -w * 0.06, y: -h * 0.20)
                blob(accent.opacity(0.34), size: w * 0.92)
                    .offset(x: w * 0.12, y: h * 0.03)
                blob(accent.opacity(0.24), size: w * 0.80)
                    .offset(x: -w * 0.08, y: h * 0.24)
            }
            .frame(width: w, height: h)
        }
        .allowsHitTesting(false)
    }

    private func blob(_ color: Color, size: CGFloat) -> some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .blur(radius: size * 0.20)
    }
}

// MARK: - 第一屏：一部手机，把「堆成一团」整理成带日期的时间线

/// 真机外形（机身 + 灵动岛 + 侧键），屏幕里 12 块色块：
/// 先全部叠在中间成一团、各自偏一点角度，随后按日期散成三列两段，
/// 每段上方浮出日期与星期。关键帧一次性播放，停住不循环。
private struct PhoneTimelineGlyph: View {
    let accent: Color
    let active: Bool

    private let phone = CGSize(width: 138, height: 274)
    private let screenInset: CGFloat = 5
    private let count = 12
    private let cell: CGFloat = 30
    private let gap: CGFloat = 6

    /// 屏幕内坐标（不含机甲）
    private var screen: CGSize {
        CGSize(width: phone.width - screenInset * 2,
               height: phone.height - screenInset * 2)
    }

    var body: some View {
        ZStack {
            phoneShell
            screenContent
            island
            sideButtons
        }
        .frame(width: phone.width, height: phone.height)
    }

    // MARK: 机身

    private var phoneShell: some View {
        RoundedRectangle(cornerRadius: 42, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [Color(white: 0.90), Color(white: 0.66)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                )
            )
            .overlay {
                RoundedRectangle(cornerRadius: 42, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.6), lineWidth: 0.8)
            }
            .shadow(color: .black.opacity(AppStyle.Shadow.overlayOpacity), radius: AppStyle.Shadow.overlayRadius, y: AppStyle.Shadow.overlayY)
    }

    private var screenContent: some View {
        ZStack(alignment: .topLeading) {
            ForEach(0..<count, id: \.self) { index in
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(fill(index))
                    .frame(width: cell, height: cell)
                    .position(tidyPoint(index))
            }

            ForEach(0..<2, id: \.self) { group in
                dateLabel(group)
                    .position(x: 44, y: headerY(group))
            }
        }
        .frame(width: screen.width, height: screen.height)
        .clipShape(RoundedRectangle(cornerRadius: 37, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 37, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.8)
        }
        .background(Color(.systemBackground))
        .clipShape(RoundedRectangle(cornerRadius: 37, style: .continuous))
    }

    private var island: some View {
        Capsule()
            .fill(Color.primary.opacity(0.85))
            .frame(width: 46, height: 13)
            .offset(y: -phone.height / 2 + 17)
    }

    private var sideButtons: some View {
        ZStack {
            // 左侧：静音 + 音量加 + 音量减
            VStack(spacing: 6) {
                Capsule().frame(width: 2.5, height: 9)
                Capsule().frame(width: 2.5, height: 17)
                Capsule().frame(width: 2.5, height: 17)
            }
            .foregroundStyle(Color(white: 0.62))
            .offset(x: -phone.width / 2 - 0.5, y: -46)

            // 右侧：电源键
            Capsule()
                .frame(width: 2.5, height: 26)
                .foregroundStyle(Color(white: 0.62))
                .offset(x: phone.width / 2 + 0.5, y: -18)
        }
    }

    private func dateLabel(_ group: Int) -> some View {
        HStack(spacing: 3) {
            Text(group == 0 ? "11月3日" : "11月2日")
                .font(.system(size: 8, weight: .semibold))
                .foregroundStyle(.primary.opacity(0.82))
            Text(group == 0 ? "周二" : "周一")
                .font(.system(size: 6.5))
                .foregroundStyle(.secondary)
        }
        .fixedSize()
    }

    // MARK: 动画

    // MARK: 坐标

    private var gridWidth: CGFloat { 3 * cell + 2 * gap }

    private func headerY(_ group: Int) -> CGFloat {
        group == 0 ? 40 : 152
    }

    private func rowY(_ row: Int) -> CGFloat {
        let base: CGFloat = row < 2 ? 68 : 180
        return base + CGFloat(row % 2) * 38
    }

    private func tidyPoint(_ index: Int) -> CGPoint {
        let col = CGFloat(index % 3)
        let row = CGFloat(index / 3)
        let x0 = (screen.width - gridWidth) / 2
        return CGPoint(x: x0 + col * (cell + gap) + cell / 2, y: rowY(Int(row)))
    }

    private func fill(_ index: Int) -> LinearGradient {
        let tones: [Double] = [0.60, 0.40, 0.28, 0.50, 0.20]
        let base = tones[index % tones.count]
        return LinearGradient(
            colors: [accent.opacity(base), accent.opacity(base * 0.5)],
            startPoint: .topLeading, endPoint: .bottomTrailing
        )
    }
}

// MARK: - 第二到第五屏：同样是「一部手机 + 屏幕里演一件事」

/// 手机上方的两层静态光晕：比背景那圈小、贴着机身，位置固定不呼吸。
private struct GlyphHalo: View {
    let accent: Color

    var body: some View {
        ZStack {
            ForEach(0..<3, id: \.self) { i in
                Circle()
                    .fill(accent.opacity([0.26, 0.15, 0.08][i]))
                    .frame(width: 196 + CGFloat(i) * 84, height: 196 + CGFloat(i) * 84)
                    .blur(radius: 34 + CGFloat(i) * 18)
                    .scaleEffect(0.84 + CGFloat(i) * 0.03)
            }
        }
        .allowsHitTesting(false)
    }
}

/// 手机外壳：机身渐变 + 灵动岛 + 侧键 + 圆角屏幕，屏幕内容由外部给。
private struct PhoneShell<Screen: View>: View {
    var width: CGFloat = 138
    var height: CGFloat = 274
    @ViewBuilder var screen: (CGSize) -> Screen

    private var inset: CGFloat { 5 }
    private var screenSize: CGSize { CGSize(width: width - inset * 2, height: height - inset * 2) }
    private var radius: CGFloat { width * 0.305 }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color(white: 0.90), Color(white: 0.66)],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    )
                )
                .overlay {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.6), lineWidth: 0.8)
                }
                .shadow(color: .black.opacity(AppStyle.Shadow.overlayOpacity), radius: AppStyle.Shadow.overlayRadius, y: AppStyle.Shadow.overlayY)

            screen(screenSize)
                .frame(width: screenSize.width, height: screenSize.height)
                .background(Color(.systemBackground))
                .clipShape(RoundedRectangle(cornerRadius: radius * 0.88, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: radius * 0.88, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.8)
                }

            Capsule()
                .fill(Color.primary.opacity(0.85))
                .frame(width: 46, height: 13)
                .offset(y: -height / 2 + 17)

            VStack(spacing: 6) {
                Capsule().frame(width: 2.5, height: 9)
                Capsule().frame(width: 2.5, height: 17)
                Capsule().frame(width: 2.5, height: 17)
            }
            .foregroundStyle(Color(white: 0.62))
            .offset(x: -width / 2 - 0.5, y: -46)

            Capsule()
                .frame(width: 2.5, height: 26)
                .foregroundStyle(Color(white: 0.62))
                .offset(x: width / 2 + 0.5, y: -18)
        }
        .frame(width: width, height: height)
    }
}

/// 第二屏：网格一格格铺开，随后最后三格进入多选（蓝框 + 勾）
private struct PhoneGridGlyph: View {
    let accent: Color
    let active: Bool

    var body: some View {
        PhoneShell { size in
            let side = (size.width - 16 - 4) / 3
            // 行数按屏幕高度铺满，别让格子只占上半截、下面一大片白
            let rows = max(3, Int((size.height - 28 - 8 + 2) / (side + 2)))
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3),
                      spacing: 2) {
                ForEach(0..<(rows * 3), id: \.self) { i in
                    RoundedRectangle(cornerRadius: AppStyle.Radius.tag, style: .continuous)
                        .fill(tone(i))
                        .frame(height: side)
                        .overlay {
                            RoundedRectangle(cornerRadius: AppStyle.Radius.tag, style: .continuous)
                                .strokeBorder((6..<9).contains(i) ? accent : .clear, lineWidth: 2)
                        }
                        .overlay(alignment: .topTrailing) {
                            if (6..<9).contains(i) {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 8, weight: .bold))
                                    .foregroundStyle(.white, accent)
                                    .padding(2)
                            }
                        }
                }
            }
            // 顶部留出动灵岛的位置，否则第一行格子和灵动岛压在一起
            .padding(.horizontal, 8)
            .padding(.top, 28)
            .padding(.bottom, 8)
            .frame(width: size.width, height: size.height, alignment: .top)
        }
    }

    private func tone(_ i: Int) -> LinearGradient {
        let tones: [Double] = [0.62, 0.34, 0.46, 0.24, 0.55, 0.30]
        let base = tones[i % tones.count]
        return LinearGradient(colors: [accent.opacity(base), accent.opacity(base * 0.45)],
                              startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// 第三屏：相簿卡片浮上来，收藏那颗心填满
private struct PhoneAlbumGlyph: View {
    let accent: Color
    let active: Bool

    var body: some View {
        PhoneShell { size in
            VStack(spacing: 6) {
                Spacer(minLength: 30)
                card(0, title: "收藏", count: "128 张")
                card(1, title: "旅行 2026", count: "46 张")
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(width: size.width, height: size.height, alignment: .top)
        }
    }

    private func card(_ index: Int, title: String, count: String) -> some View {
        HStack(spacing: 6) {
            mosaic(index)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.86))
                Text(count)
                    .font(.system(size: 6.5))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if index == 0 {
                Image(systemName: "heart.fill")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(accent)
            }
        }
        .padding(6)
        .background(
            RoundedRectangle(cornerRadius: AppStyle.Radius.small, style: .continuous)
                .fill(Color(.secondarySystemBackground))
        )
    }

    private func mosaic(_ index: Int) -> some View {
        VStack(spacing: 1.5) {
            HStack(spacing: 1.5) { tile(index, 0); tile(index, 1) }
            HStack(spacing: 1.5) { tile(index, 2); tile(index, 3) }
        }
        .frame(width: 34, height: 34)
    }

    private func tile(_ index: Int, _ i: Int) -> some View {
        let tones: [Double] = [0.55, 0.28, 0.42, 0.34]
        let base = tones[(index * 4 + i) % tones.count]
        return RoundedRectangle(cornerRadius: AppStyle.Radius.tag, style: .continuous)
            .fill(LinearGradient(colors: [accent.opacity(base), accent.opacity(base * 0.5)],
                                 startPoint: .top, endPoint: .bottom))
    }
}

/// 第四屏：模糊底图 + 液态玻璃工具条落位，模糊滑块推到右边
private struct PhoneGlassGlyph: View {
    let accent: Color
    let active: Bool

    var body: some View {
        PhoneShell { size in
            ZStack {
                // 当成一张被重度模糊过的照片：几团柔焦色块，避免整屏一块死蓝
                Color(.systemBackground)
                Circle()
                    .fill(accent.opacity(0.42))
                    .frame(width: 112, height: 112)
                    .blur(radius: 30)
                    .offset(x: -26, y: -46)
                Circle()
                    .fill(Color(red: 0.30, green: 0.72, blue: 0.68).opacity(0.38))
                    .frame(width: 92, height: 92)
                    .blur(radius: 28)
                    .offset(x: 34, y: -18)
                Circle()
                    .fill(Color(red: 0.96, green: 0.72, blue: 0.52).opacity(0.34))
                    .frame(width: 86, height: 86)
                    .blur(radius: 27)
                    .offset(x: -18, y: 44)
                Circle()
                    .fill(Color.white.opacity(0.55))
                    .frame(width: 70, height: 70)
                    .blur(radius: 22)
                    .offset(x: 30, y: 62)

                // 屏幕中间空着太空，贴一枚小贴纸（白底 + 蓝色小心）
                ZStack {
                    RoundedRectangle(cornerRadius: AppStyle.Radius.small, style: .continuous)
                        .fill(Color.white.opacity(0.94))
                        .frame(width: 40, height: 40)
                        .shadow(color: .black.opacity(AppStyle.Shadow.overlayOpacity), radius: AppStyle.Shadow.overlayRadius, y: AppStyle.Shadow.overlayY)
                    Image(systemName: "heart.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(accent)
                }
                .rotationEffect(.degrees(-8))
                .offset(x: 2, y: -6)

                VStack(spacing: 6) {
                    Spacer(minLength: 0)

                    HStack(spacing: 14) {
                        ForEach(["square.and.arrow.up", "heart", "trash"], id: \.self) { name in
                            Image(systemName: name)
                                .font(.system(size: 9, weight: .medium))
                                .foregroundStyle(.primary.opacity(0.55))
                        }
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 26)
                    .liquidGlass(Capsule(), tint: Color.white.opacity(0.20), interactive: false)

                    HStack(spacing: 5) {
                        Image(systemName: "drop.fill").font(.system(size: 6)).foregroundStyle(.primary.opacity(0.45))
                        Capsule()
                            .fill(.primary.opacity(0.16))
                            .frame(width: 62, height: 3)
                            .overlay(alignment: .leading) {
                                Circle()
                                    .fill(.primary.opacity(0.6))
                                    .frame(width: 7, height: 7)
                                    .offset(x: 55)
                            }
                        Image(systemName: "drop.fill").font(.system(size: 6)).foregroundStyle(.primary.opacity(0.45))
                    }
                    .foregroundStyle(.primary.opacity(0.5))
                    .padding(.horizontal, 9)
                    .frame(height: 18)
                    .liquidGlass(Capsule(), tint: Color.white.opacity(0.20), interactive: false)
                    .padding(.bottom, 14)
                }
            }
            .frame(width: size.width, height: size.height)
        }
    }
}

/// 第五屏：屏幕压暗，锁扣上，只留「仅本机」
private struct PhoneLockGlyph: View {
    let accent: Color
    let active: Bool

    var body: some View {
        PhoneShell { size in
            ZStack {
                // 手机屏幕里铺满格子：行数按可用高度算，别让锁后只剩上半截、
                // 下半截空着
                let cell = (size.width - 16 - 4) / 3
                let rows = max(3, Int((size.height - 28 - 8 + 2) / (cell + 2)))
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3),
                          spacing: 2) {
                    ForEach(0..<(rows * 3), id: \.self) { i in
                        RoundedRectangle(cornerRadius: AppStyle.Radius.tag, style: .continuous)
                            .fill(accent.opacity(0.10 + Double(i % 4) * 0.06))
                            .frame(height: cell)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.top, 28)
                .frame(width: size.width, height: size.height, alignment: .top)

                Color.black
                    .opacity(0.46)

                VStack(spacing: 7) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(.white)
                    Text("仅本机")
                        .font(.system(size: 7, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.92))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(.white.opacity(0.16)))
                }
            }
            .frame(width: size.width, height: size.height)
        }
    }
}
