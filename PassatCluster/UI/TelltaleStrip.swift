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

/// 左下角指示灯区：警示类在前（主动刹车/盲区/胎压/安全带/车门/故障/水温），
/// 其后是状态类（手刹/双闪/远光/近光/前雾/后雾）。按宽度自动换行，底部对齐。
struct TelltaleArea: View {
    let items: [Telltale]

    var body: some View {
        GeometryReader { geo in
            // 指示灯属下状态栏：字号 ×1.6（0.038→0.061），与其他状态栏元素统一放大
            let fs = max(14, geo.size.width * 0.061)
            let rows = Self.pack(items, maxWidth: geo.size.width, fs: fs)
            TimelineView(.periodic(from: .now, by: 0.25)) { ctx in
                let blinkOn = Int(ctx.date.timeIntervalSinceReferenceDate * 3.0) % 2 == 0
                VStack(alignment: .leading, spacing: fs * 0.55) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                        HStack(spacing: fs * 0.55) {
                            ForEach(row) { t in
                                chip(t, fs: fs, blinkOn: blinkOn)
                            }
                        }
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .bottomLeading)
            }
        }
    }

    private func chip(_ t: Telltale, fs: CGFloat, blinkOn: Bool) -> some View {
        let bright = !t.blinks || blinkOn
        return Text(t.text)
            .font(ClusterTheme.rounded(fs, .heavy))
            .foregroundStyle(bright ? t.color : t.color.opacity(0.32))
            .padding(.horizontal, fs * 0.66)
            .padding(.vertical, fs * 0.32)
            .background(Capsule().fill(bright ? t.color.opacity(0.16) : Color.clear))
            .overlay(Capsule().stroke(bright ? t.color.opacity(0.6) : t.color.opacity(0.25), lineWidth: 1))
            .fixedSize()
    }

    // MARK: 自动换行（按估算宽度贪心装行）

    private static func pack(_ items: [Telltale], maxWidth: CGFloat, fs: CGFloat) -> [[Telltale]] {
        var rows: [[Telltale]] = []
        var cur: [Telltale] = []
        var width: CGFloat = 0
        let gap = fs * 0.55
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

    private static func chipWidth(_ s: String, fs: CGFloat) -> CGFloat {
        var em: CGFloat = 0
        for ch in s.unicodeScalars {
            em += ch.value >= 0x2E80 ? 1.0 : 0.62
        }
        return em * fs + fs * 1.32
    }
}
