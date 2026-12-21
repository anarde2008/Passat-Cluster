import SwiftUI

/// 顶部信息条（全宽，三区排版，**所有文字统一字体 / 字号**，按用户初稿）：
/// - 左：日期星期 · 手机电量（含充电图标）
/// - 中：时间（正中）
/// - 右：蓝牙信号格（仅 4 格，不显示 dBm）· 车外温度（最右）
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
                    // ── 左组：日期 / 手机电量 ──
                    HStack(spacing: size * 0.85) {
                        Text(ClusterTheme.dateWeekdayFormatter.string(from: now))
                            .font(base)
                            .foregroundStyle(Color.white.opacity(0.96))
                        HStack(spacing: size * 0.38) {
                            Image(systemName: batterySymbol)
                                .font(.system(size: size * 1.12, weight: .heavy))
                                .foregroundStyle(batteryColor)
                            Text(phone.batteryPercent.map { "\($0)%" } ?? "—%")
                                .font(ClusterTheme.rounded(size, .heavy))
                                .foregroundStyle(batteryColor)
                                .monospacedDigit()
                            if phone.isCharging {
                                Image(systemName: "bolt.fill")
                                    .font(.system(size: size * 0.62, weight: .heavy))
                                    .foregroundStyle(ClusterTheme.green)
                            }
                        }
                    }

                    Spacer(minLength: h * 0.2)

                    // ── 右组：蓝牙信号格 → 车外温度（最右）──
                    // 方向盘 / 油门刹车已按用户要求移到底部状态栏（电量胶囊左 / 油量胶囊右）。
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

    private var batteryLow: Bool {
        guard let p = phone.batteryPercent else { return false }
        return p <= 20 && !phone.isCharging
    }

    private var batterySymbol: String {
        guard let p = phone.batteryPercent else { return "battery.0" }
        switch p {
        case 88...: return "battery.100"
        case 63...: return "battery.75"
        case 38...: return "battery.50"
        case 13...: return "battery.25"
        default: return "battery.0"
        }
    }

    /// 用户定稿：手机电量**非充电态**纯白（与日期一致）；**充电态恢复绿色**，
    /// 电池图标 + 百分比 + 闪电三者同色。低电量保留红色安全语义。
    private var batteryColor: Color {
        if phone.isCharging { return ClusterTheme.green }
        if batteryLow { return ClusterTheme.red }
        return phone.batteryPercent == nil ? ClusterTheme.textDim : Color.white.opacity(0.96)
    }
}

/// 4 格 BLE 信号强度：精密仪器刻度式「发丝竖线」，底端对齐、高度成阶梯，整体居中。
/// 点亮格纯白（与日期 `Color.white.opacity(0.96)` 完全一致），未点亮格淡白。
///
/// 「高级感」= 与表盘刻度同源的细线语言 + 两级亮度 + 零装饰：
/// 1. **同构**：线宽取 1.4~1.7pt 量级，跟转速表那一圈细刻度是同一种笔触，
///    而不是手机状态栏那种粗柱子/圆角药丸 —— 仪表上不该出现系统控件感；
/// 2. **秩序**：四根等宽、等距、底端严格对齐，高度 0.38→0.98 线性递增形成干净阶梯，
///    一簇刻度在容器内水平居中，与右侧温度文字形成呼吸感的负空间；
/// 3. **克制**：只有"亮 / 不亮"两级（0.96 / 0.14），不做渐变、不做发光、不做呼吸动画、
///    不显示 dBm 数字、不加外框；彩色语义（绿/琥珀/红）全部去掉，用户明确不喜欢绿色；
/// 4. **可读**：细而不弱，最高格与日期字高同量级，暗底上一眼能数出格数。
struct SignalBars: View {
    let bars: Int

    var body: some View {
        GeometryReader { geo in
            let n = 4
            // 发丝线宽 + 固定线距（约为线宽的 2.6 倍），整簇居中而非撑满容器
            let w = max(1.4, geo.size.width * 0.052)
            let gap = w * 2.6
            HStack(alignment: .bottom, spacing: gap) {
                ForEach(0..<n, id: \.self) { i in
                    Capsule()
                        .fill(i < bars ? Color.white.opacity(0.96) : Color.white.opacity(0.14))
                        .frame(width: w, height: geo.size.height * (0.38 + 0.20 * CGFloat(i)))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .bottom)
        }
    }
}

/// 跟车距离档：5 根渐高的小条，点亮前 level 根（已无 UI 引用，配色同步去绿）。
struct GapBars: View {
    let level: Int

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(0..<5, id: \.self) { i in
                Capsule()
                    .fill(i < level ? Color.white.opacity(0.96) : Color.white.opacity(0.18))
                    .frame(width: 2.6, height: 4 + CGFloat(i) * 1.6)
            }
        }
    }
}
