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
    /// 油门踏板位置 0...100（PID 0x49）；nil 显示空轨道
    let throttle: Double?
    /// 刹车踏板 0...100（7E0→7E8 22 105D 实车定表）；nil 显示空轨道
    let brake: Double?
    /// 方向盘转角（度，右为正；712→77C 22 1812 实车定表）；nil 显示 —°
    let steeringAngle: Double?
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

                    // ── 右组：油门/刹车踏板 → 方向盘角度 → 蓝牙信号格 → 车外温度（最右）──
                    HStack(spacing: size * 0.9) {
                        PedalIndicators(throttle: throttle, brake: brake, palette: palette, fontSize: size)
                        SteeringAngleIndicator(angle: steeringAngle, palette: palette, fontSize: size)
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

    private var batteryColor: Color {
        if phone.isCharging { return ClusterTheme.green }
        if batteryLow { return ClusterTheme.red }
        return phone.batteryPercent == nil ? ClusterTheme.textDim : Color.white.opacity(0.92)
    }
}

/// 4 格 BLE 信号条：≥3 格绿、2 格琥珀、1 格红、0 格全灰。
struct SignalBars: View {
    let bars: Int

    var body: some View {
        GeometryReader { geo in
            let n = 4
            let gap = geo.size.width * 0.09
            let w = (geo.size.width - gap * CGFloat(n - 1)) / CGFloat(n)
            let tone: Color = bars >= 3 ? ClusterTheme.green : (bars == 2 ? ClusterTheme.amber : ClusterTheme.red)
            HStack(alignment: .bottom, spacing: gap) {
                ForEach(0..<n, id: \.self) { i in
                    RoundedRectangle(cornerRadius: w * 0.28, style: .continuous)
                        .fill(i < bars ? tone : Color.white.opacity(0.16))
                        .frame(width: w, height: geo.size.height * (0.34 + 0.22 * CGFloat(i)))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .bottomLeading)
        }
    }
}

/// 跟车距离档：5 根渐高的小条，点亮前 level 根。
struct GapBars: View {
    let level: Int

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(0..<5, id: \.self) { i in
                Capsule()
                    .fill(i < level ? ClusterTheme.green : Color.white.opacity(0.18))
                    .frame(width: 2.6, height: 4 + CGFloat(i) * 1.6)
            }
        }
    }
}
