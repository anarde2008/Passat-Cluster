import SwiftUI

/// 顶栏微型「方向盘角度」指示器。
///
/// 设计取向（何谓"高级感"，落到这枚 20pt 的微型仪表上）：
/// 1. 克制：只用主题色 + 少量白色，靠透明度分层建立层次；线条纤细、几何严格对称，
///    不堆渐变/发光/色块——高级感来自"减法"而非"加法"。
/// 2. 表意精准：方向盘本随真实转向角旋转，12 点握持亮点划过顶部固定的零点三角。
///    "打了多少方向"一眼可读，不必先读数字再脑补方向。
/// 3. 动态有含义：旋转跟随数据、用弹性过渡收束；无数据时归零并整体降透明度，
///    显示 "—°" 占位而不编造数值（延续全工程"不造假"铁律）。
struct SteeringAngleIndicator: View {
    let angle: Double?          // 度，右转为正；nil = 尚未接入
    let palette: DialPalette
    let fontSize: CGFloat

    var body: some View {
        HStack(spacing: fontSize * 0.30) {
            glyph(frame: fontSize * 1.18)
            Text(angle.map { "\(Int($0.rounded()))°" } ?? "—°")
                .font(ClusterTheme.rounded(fontSize * 0.78, .heavy))
                .monospacedDigit()
                .foregroundStyle(palette.accent2)
        }
        .opacity(angle == nil ? 0.42 : 1)
        .animation(.easeInOut(duration: 0.2), value: angle == nil)
    }

    /// 归一化到 −180…180，避免方向盘转过多圈时图标疯狂打转。
    private var shownAngle: Double {
        guard let a = angle else { return 0 }
        var x = a.truncatingRemainder(dividingBy: 360)
        if x > 180 { x -= 360 }
        if x < -180 { x += 360 }
        return x
    }

    private func glyph(frame s: CGFloat) -> some View {
        let c = s / 2
        let r = s * 0.38                     // 外圈半径
        let ink = Color.white.opacity(0.88)
        return ZStack {
            // 固定参照：顶部零点三角（不随方向盘转），标出"正"的位置。
            Path { p in
                p.move(to: CGPoint(x: c, y: s * 0.010))
                p.addLine(to: CGPoint(x: c - s * 0.058, y: s * 0.105))
                p.addLine(to: CGPoint(x: c + s * 0.058, y: s * 0.105))
                p.closeSubpath()
            }
            .fill(palette.accent2.opacity(0.95))

            // 方向盘本体：外圈 + 三辐 + 中心毂 + 12 点握持亮点，整体随角度旋转。
            ZStack {
                // 外圈
                Circle()
                    .stroke(ink, style: StrokeStyle(lineWidth: s * 0.055))
                    .frame(width: r * 2, height: r * 2)

                // 三根辐条：正上、左下、右下（经典三辐方向盘）
                Path { p in
                    p.move(to: CGPoint(x: c, y: c))
                    p.addLine(to: CGPoint(x: c, y: c - r * 0.96))
                    p.move(to: CGPoint(x: c, y: c))
                    p.addLine(to: CGPoint(x: c - r * 0.83, y: c + r * 0.48))
                    p.move(to: CGPoint(x: c, y: c))
                    p.addLine(to: CGPoint(x: c + r * 0.83, y: c + r * 0.48))
                }
                .stroke(ink, style: StrokeStyle(lineWidth: s * 0.075, lineCap: .round))

                // 中心毂 + 毂心
                Circle().fill(palette.accent2).frame(width: s * 0.19, height: s * 0.19)
                Circle().fill(Color.white).frame(width: s * 0.065, height: s * 0.065)

                // 12 点握持亮点：随方向盘旋转，划过固定零点三角，直观读出转角。
                Circle()
                    .fill(palette.accent2)
                    .frame(width: s * 0.105, height: s * 0.105)
                    .offset(y: -r * 0.95)
            }
            .rotationEffect(.degrees(shownAngle))
            .animation(.spring(response: 0.32, dampingFraction: 0.78), value: shownAngle)
        }
        .frame(width: s, height: s)
    }
}
