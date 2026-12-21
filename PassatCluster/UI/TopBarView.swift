import SwiftUI

/// 顶部信息条（全宽，三区排版，**所有文字统一字体 / 字号**，按用户初稿）：
/// - 左：日期星期 · 手机电量（百分比**融入电池图标内部**，iPhone 状态栏同款）
/// - 中：时间（正中）
/// - 右：蓝牙信号格（仅 4 格，iPhone 状态栏同款）· 车外温度（最右）
struct TopBarView: View {
    let now: Date
    let phone: PhoneStatus
    let rssi: Int?
    let ambient: Double?
    /// 圆盘每日配色：正中时间跟随表盘主题色（accent2 层）
    let palette: DialPalette
    /// 双击正中时间 → 触发蓝牙扫描并自动连接 IOS-Vlink（由 DashboardView 注入）
    let onTimeDoubleTap: () -> Void

    /// 字号 24px（原 15×1.6）：按放大后顶栏高度(≈42)反算系数 0.57；全栏数字/文字统一加粗 .heavy（=800）
    private func fs(_ h: CGFloat) -> CGFloat { max(14, h * 0.57) }

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let size = fs(h)
            let base = ClusterTheme.rounded(size, .heavy)
            ZStack {
                HStack(spacing: 0) {
                    // ── 左组：日期 / 内嵌百分比的电池图标 ──
                    HStack(spacing: size * 0.85) {
                        Text(ClusterTheme.dateWeekdayFormatter.string(from: now))
                            .font(base)
                            .foregroundStyle(Color.white.opacity(0.96))
                        PhoneBatteryGlyph(percent: phone.batteryPercent,
                                          isCharging: phone.isCharging,
                                          size: size)
                    }

                    Spacer(minLength: h * 0.2)

                    // ── 右组：蓝牙信号格 → 车外温度（最右）──
                    HStack(spacing: size * 0.9) {
                        SignalBars(bars: LinkQuality.bars(rssi))
                            .frame(width: size * 1.32, height: size * 0.86)
                        Text(ambient.map { "\(Int($0.rounded()))°C" } ?? "—°C")
                            .font(base)
                            .monospacedDigit()
                            .foregroundStyle(ambient == nil ? ClusterTheme.textDim : Color.white.opacity(0.96))
                    }
                }

                // ── 正中：时间（字号为其余项的 130%）──
                // 置于最上层并加双击手势：连续点两下时间 → 打开蓝牙扫描并自动连接 IOS-Vlink。
                Text(ClusterTheme.timeFormatter.string(from: now))
                    .font(ClusterTheme.rounded(size * 1.3, .heavy))
                    .monospacedDigit()
                    .foregroundStyle(palette.accent2)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { onTimeDoubleTap() }
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.65)
    }
}

// MARK: - 手机电量：百分比融入电池图标

/// iPhone 状态栏同款：白色电池外形 + 按比例填充 + 数字居中 + 右侧正极。
/// 充电态填充绿、低电态填充红、常态填充白（数字随底色反向取色保证可读）。
///
/// 「高级感」在这里是**把两个元素合成一个**，而不是加装饰：
/// 1. 去掉原来并排的「电池符号 + 90%」两件东西，信息密度减半、视觉只剩一个完整图形；
/// 2. 数字与填充共用同一几何，天然对齐，不需要额外的对齐技巧；
/// 3. 只保留两级语义色（绿=充电 / 红=低电），常态纯白与日期同色；
/// 4. 描边、正极、圆角、字重全部按同一个 `size` 尺度推导，跟整条状态栏同源；
/// 5. 无渐变、无发光、无动画，静止时就是一枚安静的仪器图标。
private struct PhoneBatteryGlyph: View {
    let percent: Int?
    let isCharging: Bool
    let size: CGFloat

    private var w: CGFloat { size * 2.05 }
    private var h: CGFloat { size * 0.98 }

    private var fraction: CGFloat {
        CGFloat(min(max(percent ?? 0, 0), 100)) / 100.0
    }

    private var isLow: Bool { (percent ?? 100) <= 20 && !isCharging }

    private var fillColor: Color {
        if isCharging { return ClusterTheme.green }
        if isLow { return ClusterTheme.red }
        return Color.white.opacity(0.96)
    }

    /// 白色填充时用深色数字，绿/红填充时用白字。
    private var numberColor: Color {
        (isCharging || isLow) ? Color.white.opacity(0.98) : Color.black.opacity(0.84)
    }

    var body: some View {
        HStack(spacing: w * 0.035) {
            ZStack(alignment: .leading) {
                // 未填充底槽
                RoundedRectangle(cornerRadius: h * 0.24, style: .continuous)
                    .fill(Color.white.opacity(0.10))
                // 按比例自左填充
                GeometryReader { g in
                    RoundedRectangle(cornerRadius: h * 0.19, style: .continuous)
                        .fill(fillColor)
                        .frame(width: g.size.width * fraction)
                }
                // 百分比居中在电池内部
                Text(percent.map { "\($0)" } ?? "—")
                    .font(ClusterTheme.rounded(h * 0.64, .semibold))
                    .monospacedDigit()
                    .foregroundStyle(numberColor)
                    .frame(width: w, alignment: .center)
            }
            .overlay(
                RoundedRectangle(cornerRadius: h * 0.24, style: .continuous)
                    .stroke(Color.white.opacity(0.92), lineWidth: max(1.2, h * 0.085))
            )
            .frame(width: w, height: h)

            // 正极
            Capsule()
                .fill(Color.white.opacity(0.92))
                .frame(width: w * 0.055, height: h * 0.36)

            // 充电闪电：独立于数字之外，避免挤占电池内部空间
            if isCharging {
                Image(systemName: "bolt.fill")
                    .font(.system(size: size * 0.46, weight: .heavy))
                    .foregroundStyle(ClusterTheme.green)
            }
        }
    }
}

// MARK: - 蓝牙信号格：iPhone 状态栏同款

/// 4 根渐高圆角柱，底端严格对齐、等宽等距、整簇居中；点亮纯白，未点亮淡白。
/// 用户给了 iPhone 信号格参考图，并明确否掉了上一版「发丝刻度线」：仪表上要的是
/// 一眼可辨的实体信号格，而不是细到需要凑近看的刻度。
///
/// 「高级感」的具体取舍：
/// 1. **比例**：柱宽约容器 15.5%、间距约柱宽 0.42 倍，比系统图标更紧凑克制；
/// 2. **阶梯**：高度 0.42 / 0.61 / 0.80 / 0.99 线性递增，形成干净的斜线轮廓；
/// 3. **克制**：只有亮/不亮两级（0.96 / 0.18），无渐变、无发光、无呼吸动画、无 dBm 数字；
/// 4. **同色**：点亮格与日期同为 `Color.white.opacity(0.96)`，全栏一个白度。
struct SignalBars: View {
    let bars: Int

    var body: some View {
        GeometryReader { geo in
            let n = 4
            let w = geo.size.width * 0.155
            let gap = w * 0.42
            HStack(alignment: .bottom, spacing: gap) {
                ForEach(0..<n, id: \.self) { i in
                    RoundedRectangle(cornerRadius: w * 0.30, style: .continuous)
                        .fill(i < bars ? Color.white.opacity(0.96) : Color.white.opacity(0.18))
                        .frame(width: w, height: geo.size.height * (0.42 + 0.19 * CGFloat(i)))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .bottom)
        }
    }
}
