import SwiftUI

/// 一枚指示灯（文字胶囊 + 颜色）。**只对“已触发”的指示灯创建实例**——
/// 未触发的指示灯不在界面出现（不是显示成熄灭），这是本仪表的硬规则。
struct Telltale: Identifiable {
    let key: String
    let text: String
    let color: Color
    var blinks: Bool = false

    var id: String { key }
}

/// 左下角指示灯区（当前仅故障灯；水温已按用户要求删除）。
///
/// 2026-12-21 用户要求「故障灯胶囊样式和里面字体大小与电量胶囊统一」：
/// 外壳直接复用能量胶囊的 `ClusterChipShell`（三层玻璃渐变 + 1px 白描边 + 0.6px 内高光），
/// 胶囊高度由 BottomStats 注入同一个 `chipH`，字号由 BottomStats 注入同一个全栏字号。
/// 唯一保留的差异是**文字语义色**（琥珀 = 警示），否则故障灯失去含义；
/// 描边/底色/圆角/玻璃质感不再自成一套，整条下状态栏因此只有一种视觉语法。
struct TelltaleArea: View {
    let items: [Telltale]
    /// 下状态栏统一字号（BottomStats 注入，已含 0.90 缩放）
    let fontSize: CGFloat
    /// 与右侧两枚能量胶囊完全相同的胶囊高度
    let chipHeight: CGFloat

    var body: some View {
        GeometryReader { geo in
            let slotW = geo.size.width
            let rows = Self.pack(items, maxWidth: slotW, fs: fontSize)
            TimelineView(.periodic(from: .now, by: 0.25)) { ctx in
                let blinkOn = Int(ctx.date.timeIntervalSinceReferenceDate * 3.0) % 2 == 0
                VStack(alignment: .leading, spacing: fontSize * 0.16) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        let gap = fontSize * 0.16
                        let cw = max(fontSize * 2,
                                     (slotW - gap * CGFloat(max(row.count - 1, 0))) / CGFloat(max(row.count, 1)))
                        HStack(spacing: gap) {
                            ForEach(row) { t in
                                chip(t, fs: fontSize, width: cw, chipH: chipHeight, blinkOn: blinkOn)
                            }
                        }
                    }
                }
                // 垂直居中（Alignment.leading 的垂直分量是 center）：
                // 下状态栏整体中心距屏幕底固定 30px，指示灯胶囊必须与两枚能量胶囊、
                // 总里程共用这条中心线。旧版 .bottomLeading 把胶囊压到容器底边，
                // 视觉上比其它元素低了一截 —— 用户截图指出的正是这个偏移。
                .frame(width: slotW, height: geo.size.height, alignment: .leading)
            }
        }
    }

    private func chip(_ t: Telltale, fs: CGFloat, width: CGFloat, chipH: CGFloat, blinkOn: Bool) -> some View {
        let bright = !t.blinks || blinkOn
        return ClusterChipShell(width: width, height: chipH) {
            Text(t.text)
                .font(ClusterTheme.rounded(fs, .heavy))
                .foregroundStyle(bright ? t.color : t.color.opacity(0.32))
                .frame(width: width, height: chipH, alignment: .center)
        }
        .opacity(bright ? 1 : 0.72)
    }

    // MARK: 自动换行（按估算宽度贪心装行）

    private static func pack(_ items: [Telltale], maxWidth: CGFloat, fs: CGFloat) -> [[Telltale]] {
        var rows: [[Telltale]] = []
        var cur: [Telltale] = []
        var width: CGFloat = 0
        let gap = fs * 0.16
        for t in items {
            let w = chipWidth(t.text, fs: fs)
            let need = cur.isEmpty ? w : width + gap + w
            if need > maxWidth, !cur.isEmpty {
                rows.append(cur)
                cur = [t]
                width = w
            } else {
                cur.append(t)
                width = need
            }
        }
        if !cur.isEmpty { rows.append(cur) }
        return rows
    }

    /// 与胶囊内实际字号一致估算；`fs * 0.9` 是壳内左右留白，不再是旧版的 padding 放大。
    private static func chipWidth(_ s: String, fs: CGFloat) -> CGFloat {
        var em: CGFloat = 0
        for ch in s.unicodeScalars {
            em += ch.value >= 0x2E80 ? 1.0 : 0.62
        }
        return em * fs + fs * 0.9
    }
}
