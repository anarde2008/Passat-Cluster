import SwiftUI

/// 底栏「油门 / 刹车」双横条（油量胶囊右侧，2026-12-21 按用户手稿重做）。
///
/// 手稿内容 = 上下两根横向胶囊，左段实线填充、右段虚线轮廓，上绿下红。
///
/// 「高级感」在这里的具体取向：
/// 1. **不做外框**：手稿本来就是两根裸条，再加胶囊壳会变成"框里套框"，
///    与左侧三个胶囊形成节奏（三实一虚），整体更透气。
/// 2. **低饱和语义色**：玉绿 / 陶红，而不是纯 `#00FF00` / `#FF0000`。
///    彩色只在真正踩下时出现，静止时只剩极淡的灰白轨道 —— 这是克制。
/// 3. **填充即数据**：轨道右段用虚线表达"剩余量程"，左段实线表达"当前开度"，
///    一眼读出比例，不需要数字、不需要标签、不需要刻度。
/// 4. **动态有含义**：只有填充长度随踏板变化（0.16s easeOut），没有呼吸/发光/跳动。
/// 5. **不造假**：nil 时只留虚线空轨，绝不画一条假的 0% 填充。
struct PedalIndicators: View {
    /// 油门踏板位置 0...100（标准 PID 0x49）
    let throttle: Double?
    /// 刹车踏板 0...100（7E0→7E8 22 105D 实车定表）
    let brake: Double?
    let fontSize: CGFloat

    private var width: CGFloat { fontSize * 3.4 }
    private var barHeight: CGFloat { fontSize * 0.32 }

    var body: some View {
        VStack(spacing: fontSize * 0.26) {
            PedalTrack(value: throttle,
                       tint: Color(hex: 0x36D98A),
                       width: width, height: barHeight)
            PedalTrack(value: brake,
                       tint: Color(hex: 0xE8564C),
                       width: width, height: barHeight)
        }
        .frame(width: width, height: fontSize * 1.40)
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
            // 剩余量程：极淡虚线轮廓（无数据时整体更淡）
            Capsule()
                .stroke(Color.white.opacity(value == nil ? 0.10 : 0.20),
                        style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            // 内槽：让轨道在暗底上有"深度"而不是一根平线
            Capsule()
                .fill(Color.white.opacity(0.035))

            // 当前开度：自左填充，尾端略亮（不是纯色块）
            if value != nil {
                Capsule()
                    .fill(LinearGradient(colors: [tint.opacity(0.68), tint],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(0, width * frac))
                    .clipShape(Capsule())
                    .animation(.easeOut(duration: 0.16), value: frac)
            }
        }
        .frame(width: width, height: height)
        .opacity(value == nil ? 0.38 : 1)
    }
}
