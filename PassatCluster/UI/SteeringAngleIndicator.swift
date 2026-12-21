import SwiftUI

/// 底栏「方向盘转角」胶囊（电量胶囊左侧，2026-12-21 按用户手稿重做）。
///
/// 手稿内容 = 一个图标 + 角度数值（如 `+12°`）。
///
/// 「高级感」在这里的具体取向，与底栏整套共用同一套视觉语法：
/// 1. **减法**：一枚细线轮盘 + 一组等宽数字，仅此而已。不堆渐变、发光、标签文字、装饰线。
/// 2. **同构**：直接用 `ClusterChipShell`（电量/油量那套玻璃底 + 1px 内高光），
///    四件东西排成一行才像一套仪表，而不是四个后贴上去的补丁。
/// 3. **色彩克制**：轮盘用主题色但降到 0.82；数值纯白；`+` 与 `°` 降到 0.5 透明度，
///    视线自然落在数字上，而不是被彩色抢走。
/// 4. **字重对比**：数值 .semibold + 等宽数字，符号 .regular；不做全粗体。
/// 5. **动态有含义**：只有轮盘随真实角度旋转（0.2s spring），没有呼吸、闪烁、循环动画。
/// 6. **不造假**：无数据显示 `—°`，整体降到 0.38，绝不画一个假的 0°。
struct SteeringChip: View {
    /// 方向盘转角（度，右为正；712→77C 22 1812 实车定表）
    let angle: Double?
    let palette: DialPalette
    let fontSize: CGFloat

    /// 用户定稿：原 5.6 fs 缩到 80%。内部元素同步收敛，仍整体居中。
    private var width: CGFloat { fontSize * 4.48 }
    private var height: CGFloat { fontSize * 1.40 }

    /// `+12` 与 `°` 分开渲染，让符号更轻、更小，形成字号/透明度层次。
    private var valueText: String {
        guard let angle else { return "—" }
        let n = Int(angle.rounded())
        return n >= 0 ? "+\(n)" : "\(n)"
    }

    var body: some View {
        // 壳与内容分离：无数据时只让内容降到 0.38，边框仍与其余三枚胶囊同亮同款。
        // 内容宽 = 0.92 + 0.28 + 2.10 = 3.30 fs，在 4.48 fs 壳内左右各留 0.59 fs。
        ClusterChipShell(width: width, height: height) {
            HStack(spacing: fontSize * 0.28) {
                SteeringWheelGlyph(tint: palette.accent2, angle: angle)
                    .frame(width: fontSize * 0.92, height: fontSize * 0.92)

                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text(valueText)
                        .font(ClusterTheme.rounded(fontSize * 0.68, .semibold))
                        .monospacedDigit()
                        .foregroundStyle(Color.white.opacity(0.96))
                    Text("°")
                        .font(ClusterTheme.rounded(fontSize * 0.50, .regular))
                        .foregroundStyle(Color.white.opacity(0.50))
                        .baselineOffset(fontSize * 0.19)
                }
                .frame(width: fontSize * 2.10, alignment: .center)
            }
            .opacity(angle == nil ? 0.38 : 1)
        }
    }
}

/// 细线三辐方向盘：外圈 + 三根辐条 + 中心毂，整体随角度旋转。
/// 用 1.1pt 量级的线宽而非实心色块，才不会在暗色玻璃底上显得"贴纸感"。
private struct SteeringWheelGlyph: View {
    let tint: Color
    let angle: Double?

    var body: some View {
        GeometryReader { geo in
            let s = min(geo.size.width, geo.size.height)
            let c = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            let r = s * 0.38
            let lw = max(1.1, s * 0.075)
            ZStack {
                Circle()
                    .strokeBorder(tint.opacity(0.82), lineWidth: lw)
                    .frame(width: r * 2 + lw, height: r * 2 + lw)
                // 三辐：上、左下、右下（120° 均分）
                ForEach([0.0, -120.0, 120.0], id: \.self) { deg in
                    RoundedRectangle(cornerRadius: lw / 2)
                        .fill(tint.opacity(0.82))
                        .frame(width: lw, height: r * 0.80)
                        .offset(y: -r * 0.40)
                        .rotationEffect(.degrees(deg))
                }
                Circle()
                    .fill(tint.opacity(0.92))
                    .frame(width: lw * 2.1, height: lw * 2.1)
            }
            .position(x: c.x, y: c.y)
            .rotationEffect(.degrees(angle ?? 0))
            .animation(.spring(response: 0.20, dampingFraction: 0.76), value: angle)
        }
    }
}
