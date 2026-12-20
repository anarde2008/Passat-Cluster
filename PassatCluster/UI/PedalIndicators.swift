import SwiftUI

/// 顶栏微型「油门 / 刹车踏板」指示器，置于方向盘图标左侧。
///
/// 设计取向（"高级感 = 减法"语言）：
/// 1. 克制：两根 capsule 细轨道 + 透明度分层，不用渐变/发光/色块堆砌；
///    几何严格对称，靠主题色与语义色（油门=能量、刹车=制动）区分，而非文字标签。
/// 2. 表意精准：竖条自底向上填充 = 踩下深度；顶端一条游标线标出当前位置。
///    双条并排一眼读出"谁被踩、踩多深"，不必先读数字再脑补。
/// 3. 动态有含义：填充高度实时跟随踏板，弹性过渡收束，制动响应比油门更利落。
/// 4. 不造假：无数据时轨道空、整体降透明度，显示 "—" 占位，绝不画一个假的 0%。
struct PedalIndicators: View {
    let throttle: Double?      // 油门踏板位置 0...100（标准 PID 0x49）
    let brake: Double?         // 刹车踏板 0...100（厂商私有 DID；nil = 未定表）
    let palette: DialPalette
    let fontSize: CGFloat

    var body: some View {
        HStack(alignment: .bottom, spacing: fontSize * 0.20) {
            PedalBar(value: throttle, label: "油", tint: palette.accent2,
                     fontSize: fontSize, snappy: false)
            PedalBar(value: brake, label: "刹", tint: ClusterTheme.red,
                     fontSize: fontSize, snappy: true)
        }
    }
}

/// 单根踏板条：轨道 + 自底填充 + 顶端游标 + 底部单字标签。
private struct PedalBar: View {
    let value: Double?
    let label: String
    let tint: Color
    let fontSize: CGFloat
    let snappy: Bool

    private var frac: CGFloat {
        guard let v = value else { return 0 }
        return CGFloat(max(0, min(1, v / 100)))
    }

    var body: some View {
        VStack(spacing: fontSize * 0.10) {
            GeometryReader { geo in
                let h = geo.size.height
                let barW = geo.size.width
                ZStack(alignment: .bottom) {
                    // 轨道：极细描边，无数据时更淡
                    Capsule()
                        .strokeBorder(Color.white.opacity(value == nil ? 0.10 : 0.18),
                                      lineWidth: barW * 0.13)

                    // 填充：自底向上；无数据时完全不画（不造假）
                    if value != nil {
                        Capsule()
                            .fill(tint.opacity(0.92))
                            .frame(height: h * frac)
                            .overlay(alignment: .top) {
                                // 游标：填充顶端一条亮线，frac≈0 时隐去
                                Capsule()
                                    .fill(Color.white.opacity(0.92))
                                    .frame(height: max(1, barW * 0.11))
                                    .padding(.horizontal, barW * 0.16)
                                    .opacity(frac > 0.012 ? 1 : 0)
                            }
                            .animation(snappy
                                       ? .spring(response: 0.20, dampingFraction: 0.70)
                                       : .easeInOut(duration: 0.14),
                                       value: frac)
                    }
                }
            }
            .frame(width: fontSize * 0.30, height: fontSize * 1.02)

            Text(value == nil ? "—" : label)
                .font(ClusterTheme.rounded(fontSize * 0.40, .heavy))
                .foregroundStyle(value == nil ? ClusterTheme.textDim : tint)
        }
        .opacity(value == nil ? 0.42 : 1)
        .animation(.easeInOut(duration: 0.18), value: value == nil)
    }
}
