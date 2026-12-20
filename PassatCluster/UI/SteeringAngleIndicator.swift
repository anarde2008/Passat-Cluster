import SwiftUI

/// 顶栏微型「方向盘角度」指示器（2026-12-20 实车定表后恢复）。
///
/// 设计取向（"高级感 = 减法"语言，与踏板图标同一套）：
/// 1. 克制：一个细线方向盘轮廓 + 一根固定零点刻线，不用渐变/发光/色块堆砌。
/// 2. 表意精准：轮盘随角度旋转，顶部固定刻线标出车身正前方；一眼读出"打了多少、往哪边"。
/// 3. 动态有含义：旋转角实时跟随方向盘，平滑过渡；回正时轮辐回到竖直。
/// 4. 不造假：无数据时轮盘降透明度、显示 "—°"，绝不画一个假的 0°。
struct SteeringAngleIndicator: View {
    let angle: Double?              // 度，右转为正
    let palette: DialPalette
    let fontSize: CGFloat

    var body: some View {
        VStack(spacing: fontSize * 0.06) {
            GeometryReader { geo in
                let s = min(geo.size.width, geo.size.height)
                let c = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
                let r = s * 0.36
                ZStack {
                    // 固定零点刻线（车身正前方基准）：顶部一根短竖线，不随轮盘转
                    RoundedRectangle(cornerRadius: 1)
                        .fill(Color.white.opacity(angle == nil ? 0.14 : 0.42))
                        .frame(width: max(1, s * 0.045), height: s * 0.10)
                        .position(x: c.x, y: c.y - r - s * 0.09)

                    // 轮盘：外圈 + 三辐，随角度旋转
                    ZStack {
                        Circle()
                            .strokeBorder(palette.accent2.opacity(0.92), lineWidth: max(1.2, s * 0.085))
                        // 上辐（竖直向上）
                        RoundedRectangle(cornerRadius: 1)
                            .fill(palette.accent2.opacity(0.92))
                            .frame(width: max(1.2, s * 0.085), height: r * 0.82)
                            .offset(y: -r * 0.41)
                        // 左下 / 右下辐：从中心向外 ±120°
                        ForEach([-150.0, 150.0], id: \.self) { deg in
                            RoundedRectangle(cornerRadius: 1)
                                .fill(palette.accent2.opacity(0.92))
                                .frame(width: max(1.2, s * 0.085), height: r * 0.82)
                                .offset(y: -r * 0.41)
                                .rotationEffect(.degrees(deg))
                        }
                        // 中心毂
                        Circle()
                            .fill(palette.accent2)
                            .frame(width: s * 0.16, height: s * 0.16)
                    }
                    .frame(width: r * 2, height: r * 2)
                    .position(x: c.x, y: c.y)
                    .rotationEffect(.degrees(angle ?? 0))
                    .animation(.spring(response: 0.22, dampingFraction: 0.72), value: angle)
                }
            }
            .frame(width: fontSize * 0.92, height: fontSize * 0.92)

            Text(angle.map { "\($0 >= 0 ? "+" : "")\(Int($0.rounded()))°" } ?? "—°")
                .font(ClusterTheme.rounded(fontSize * 0.40, .heavy))
                .monospacedDigit()
                .foregroundStyle(angle == nil ? ClusterTheme.textDim : palette.accent2)
        }
        .opacity(angle == nil ? 0.42 : 1)
        .animation(.easeInOut(duration: 0.18), value: angle == nil)
    }
}
