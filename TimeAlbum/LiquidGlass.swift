import SwiftUI

// MARK: - 原生 Liquid Glass 材质封装
//
// iOS 26 起 Apple 开放了 Liquid Glass 的系统 API（`glassEffect` / `GlassEffectContainer` /
// `glassEffectID`）。它和控制中心、照片、设置里那种玻璃是同一套实现：
// 真实背景折射（不是高斯模糊）、边缘高光、随背景明暗自动调色、按下时还有液滴回弹。
//
// 之前底部栏用的是 `.ultraThinMaterial` —— 那只是模糊 + 半透明白，做不出折射和厚度，
// 所以看起来「像玻璃贴纸」而不是真玻璃。这里统一换成原生材质。
//
// 部署目标是 iOS 27，真机上永远走原生分支；material 分支只用于低版本兜底。

struct LiquidGlassModifier<S: Shape>: ViewModifier {
    let shape: S
    var tint: Color? = nil
    var interactive: Bool = false

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(resolvedGlass, in: shape)
        } else {
            content
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(Color.white.opacity(0.4), lineWidth: 0.5))
        }
    }

    @available(iOS 26.0, *)
    private var resolvedGlass: Glass {
        var glass: Glass = .regular
        if let tint { glass = glass.tint(tint) }
        if interactive { glass = glass.interactive() }
        return glass
    }
}

extension View {
    /// 给任意形状套上系统原生液态玻璃。
    /// - Parameters:
    ///   - shape: 玻璃的形状（Capsule / Circle / RoundedRectangle …）
    ///   - tint: 可选着色（如选中态）
    ///   - interactive: 是否响应触摸（按下时玻璃会轻微鼓起）
    func liquidGlass<S: Shape>(_ shape: S,
                               tint: Color? = nil,
                               interactive: Bool = false) -> some View {
        modifier(LiquidGlassModifier(shape: shape, tint: tint, interactive: interactive))
    }
}

extension View {
    /// 给玻璃元素一个 ID。同一个 `GlassEffectContainer` 内的玻璃会随 ID 变化
    /// 自动做「融合 / 分裂」的液态过渡（切换标签时的那一下流动感就来自这里）。
    @ViewBuilder
    func liquidGlassID(_ id: String, in namespace: Namespace.ID) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffectID(id, in: namespace)
        } else {
            self
        }
    }
}

/// 玻璃容器：把相邻的多个玻璃元素放进同一个容器，它们才会互相吸附、融合。
/// 不放进容器里的玻璃是彼此独立的，切换时只会淡入淡出。
struct LiquidGlassGroup<Content: View>: View {
    var spacing: CGFloat
    let content: Content

    init(spacing: CGFloat = 12, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    @ViewBuilder
    var body: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

/// 全局统一的圆形玻璃按钮。
///
/// 参照系统「照片」的圆形浮层控件：白到浅灰的柔和玻璃、一圈极细的轮廓线、
/// 底下一点淡淡的投影。整个 App 里所有工具按钮都用它，避免同一屏上
/// 既出现胶囊、又出现裸图标，材质不统一就会显得廉价。
struct CircleGlassButton: View {
    let system: String
    var size: CGFloat = 44
    var tint: Color = .primary
    var weight: Font.Weight = .semibold
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: system)
                .font(.system(size: size * 0.40, weight: weight))
                .foregroundStyle(tint)
                .frame(width: size, height: size)
                .liquidGlass(Circle(), interactive: true)
                .overlay {
                    // 细轮廓线：玻璃本身只有高光，加上这一圈才有实体感。
                    Circle()
                        .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.6)
                }
                .shadow(color: .black.opacity(AppStyle.Shadow.raisedOpacity), radius: AppStyle.Shadow.raisedRadius, y: AppStyle.Shadow.raisedY)
                // 明确命中区域：圆外透明区域不抢手势，圆内一定能点到
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 恢复「左滑返回」
//
// 系统的边缘左滑返回是 UINavigationController 的 interactivePopGestureRecognizer，
// 它只在存在返回按钮时才启用。我们用 `.toolbar(.hidden, for: .navigationBar)` +
// `.navigationBarBackButtonHidden(true)` 换成了自绘顶栏，返回按钮一藏，
// 系统就把这个手势也一起关了 —— 所以详情页怎么划都回不去。
//
// 这里挂一个零尺寸的桥接控制器：把 gesture 重新打开，并把 delegate 换成本身
// （原来的 delegate 会因为找不到返回按钮而返回 false）。根页面没有上一页时返回 false，
// 避免在首页边缘左滑把整屏拖歪。
struct SwipeBackEnabler: UIViewControllerRepresentable {
    var enabled: Bool = true

    func makeUIViewController(context: Context) -> Controller {
        Controller(enabled: enabled)
    }

    func updateUIViewController(_ vc: Controller, context: Context) {
        vc.enabled = enabled
        vc.apply()
    }

    final class Controller: UIViewController, UIGestureRecognizerDelegate {
        var enabled: Bool

        init(enabled: Bool) {
            self.enabled = enabled
            super.init(nibName: nil, bundle: nil)
            view.isUserInteractionEnabled = false
            view.backgroundColor = .clear
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func didMove(toParent parent: UIViewController?) {
            super.didMove(toParent: parent)
            apply()
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            apply()
        }

        func apply() {
            guard let nav = navigationController else { return }
            guard let gesture = nav.interactivePopGestureRecognizer else { return }
            gesture.delegate = self
            gesture.isEnabled = enabled
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard enabled, let nav = navigationController else { return false }
            // 只有栈里还有上一页才允许返回；转场进行中也不接管
            return nav.viewControllers.count > 1 && nav.transitionCoordinator == nil
        }

        // 让边缘返回手势和列表滚动 / 格子拖选同时识别，
        // 不要被页面里的其它手势挤掉，否则会出现「右滑经常没反应」。
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            true
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            false
        }
    }
}

extension View {
    /// 挂在「隐藏了导航栏 / 隐藏了返回按钮」的页面上，恢复边缘左滑返回。
    func enableSwipeBack(enabled: Bool = true) -> some View {
        background {
            SwipeBackEnabler(enabled: enabled)
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
        }
    }
}

extension View {
    /// 多选底部工具条里单个按钮的命中区域。
    ///
    /// SwiftUI 的 Button 只会把 label 的实际尺寸当成可点区域，而这里 label 原本
    /// 只有一个「图标 + 小字」的 VStack（约 30×40pt），所以过去必须精准点在图标上，
    /// 点偏一点就穿透到下面的照片格子。撑满整条药丸的高度 + 所在列宽，再显式
    /// contentShape(Rectangle())，把透明区域也变成可点区域。
    func multiSelectHitArea() -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
    }
}

// MARK: - 统一视觉规范
//
// 全 App 共用的圆角、阴影、填充层级。页面里不要随手写圆角 / 投影数值，
// 统一从这里取，避免同一屏上圆角大小不一、投影参数各写各的。

enum AppStyle {

    /// 圆角阶梯：卡片 / 容器只分三档，角标单独一档。
    enum Radius {
        /// 小卡片、输入框、设置项
        static let small: CGFloat = 10
        /// 中卡片、相簿封面、设置分组
        static let medium: CGFloat = 14
        /// 大卡片、弹窗、插画卡
        static let large: CGFloat = 20
        /// 角标、小标签
        static let tag: CGFloat = 4
    }

    /// 投影层级：只用来表达「这一层被抬起来了」。
    enum Shadow {
        /// 普通浮层：按钮、贴在内容上的小卡片
        static let raisedOpacity: Double = 0.08
        static let raisedRadius: CGFloat = 10
        static let raisedY: CGFloat = 3
        /// 高弹层：底部工具条、弹窗、二维码卡
        static let overlayOpacity: Double = 0.16
        static let overlayRadius: CGFloat = 18
        static let overlayY: CGFloat = 8
    }
}
