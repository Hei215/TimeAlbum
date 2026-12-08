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
        self.content = content()
        self.spacing = spacing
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
