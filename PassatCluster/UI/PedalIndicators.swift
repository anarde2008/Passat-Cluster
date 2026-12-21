import SwiftUI

/// 底栏「油门 / 刹车」胶囊（油量胶囊右侧，按用户手稿实现）。
///
/// 手稿 = 上下两根横向胶囊：左段实线填充（绿=油门 / 红=刹车），右段虚线轮廓表示剩余量程。
/// 用户 2026-12-21 反馈「右侧是空白」的根因：上一版做成了两根 0.32fs 的裸细线、
/// 无数据整体 opacity 0.38、且没有胶囊外壳，在暗底上等于没画。
/// 本次按用户明确要求补上与其他三枚**完全同款**的 `ClusterChipShell` 边框，
/// 并把轨道高度、虚线对比度、填充亮度提到真正可见的量级。
///
/// 「高级感」= 手稿语义被精确还原，而不是加特效：
/// 1. **实/虚对立**：实线段是当前开度，虚线段是剩余量程，一眼读出比例，不要数字和刻度；
/// 2. **色彩克制**：低饱和玉绿 / 陶红，彩色只在真正踩下时出现，静止时只有极淡灰白轨道；
/// 3. **居中**：双条整体在胶囊内水平垂直双向居中，上下间距与左右留白按同一字号尺度推导；
/// 4. **动态有含义**：只有填充长度随踏板变化（0.16s easeOut），没有呼吸/发光/跳动；
/// 5. **不造假**：nil 时只留虚线空轨，绝不画一条假的 0% 填充。
struct PedalIndicators: View {
    /// 油门踏板位置 0...100（标准 PID 0x49）
    let throttle: Double?
    /// 刹车踏板 0...100（7E0→7E8 22 105D 实车定表）
    let brake: Double?
    let fontSize: CGFloat

    /// 与方向盘胶囊等宽（4.48 fs）：外侧两件关于屏幕中轴严格镜像。
    private var width: CGFloat { fontSize * 4.48 }
    private var height: CGFloat { fontSize * 1.40 }
    private var trackWidth: CGFloat { fontSize * 3.64 }
    private var barHeight: CGFloat { fontSize * 0.36 }

    var body: some View {
        ClusterChipShell(width: width, height: height) {
            VStack(spacing: fontSize * 0.24) {
                PedalTrack(value: throttle,
                           tint: Color(hex: 0x36D98A),
                           width: trackWidth, height: barHeight)
                PedalTrack(value: brake,
                           tint: Color(hex: 0xE8564C),
                           width: trackWidth, height: barHeight)
            }
            // 双条总高 0.36×2 + 0.24 = 0.96 fs，在 1.40 fs 壳内上下各留 0.22 fs；
            // 条宽 3.64 fs 在 4.48 fs 壳内左右各留 0.42 fs（与方向盘胶囊同宽同节奏）。
        }
    }
}

/// 单根横向轨道：虚线剩余量程 + 自左实线填充。
private struct PedalTrack: View {
    let value: Double?
    let tint: Color
    let width: CGFloat
    let height: CGFloat

    private var frac: CGFloat {
        guard let v = value else { return 0 }
        return CGFloat(max(0, min(1, v / 100.0)))
    }

    var body: some View {
        ZStack(alignment: .leading) {
            // 内槽：让轨道在暗底上有「深度」而不是一根平线
            Capsule()
                .fill(Color.white.opacity(0.055))
            // 剩余量程：淡虚线轮廓（手稿右段），无数据时也不消失
            Capsule()
                .stroke(Color.white.opacity(value == nil ? 0.30 : 0.34),
                        style: StrokeStyle(lineWidth: 1.1, dash: [4, 3]))

            // 当前开度：自左填充，尾端略亮（不是纯色块）
            if value != nil {
                Capsule()
                    .fill(LinearGradient(colors: [tint.opacity(0.70), tint],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(0, width * frac))
                    .clipShape(Capsule())
                    .animation(.easeOut(duration: 0.16), value: frac)
            }
        }
        .frame(width: width, height: height)
        .opacity(value == nil ? 0.62 : 1)
    }
}
