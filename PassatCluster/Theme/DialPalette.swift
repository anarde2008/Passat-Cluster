import Foundation
import SwiftUI

/// 圆盘配色主题（12 套）。按「年月日」哈希每天随机选一套，同日固定，次日 0:00 自动换色。
///
/// 与 `preview/dashboard_preview.html` 里的 `THEMES / paletteOf / metalConic / dayIndex`
/// 使用完全相同的 hue / sat / bright 与公式，预览与 App 视觉一一对应。
struct DialPalette: Identifiable, Equatable {
    let id: Int
    let name: String
    /// 0...1
    let hue: Double
    let sat: Double
    let bright: Double

    static let all: [DialPalette] = [
        DialPalette(id: 0,  name: "极光紫", hue: 0.745, sat: 0.80, bright: 1.00),
        DialPalette(id: 1,  name: "深海蓝", hue: 0.605, sat: 0.86, bright: 0.96),
        DialPalette(id: 2,  name: "冰川蓝", hue: 0.545, sat: 0.78, bright: 0.96),
        DialPalette(id: 3,  name: "青碧",   hue: 0.490, sat: 0.82, bright: 0.92),
        DialPalette(id: 4,  name: "翡翠绿", hue: 0.415, sat: 0.76, bright: 0.94),
        DialPalette(id: 5,  name: "森林绿", hue: 0.335, sat: 0.72, bright: 0.88),
        DialPalette(id: 6,  name: "琥珀金", hue: 0.105, sat: 0.88, bright: 0.98),
        DialPalette(id: 7,  name: "熔岩橙", hue: 0.045, sat: 0.90, bright: 0.96),
        DialPalette(id: 8,  name: "曜石红", hue: 0.985, sat: 0.82, bright: 0.94),
        DialPalette(id: 9,  name: "玫红",   hue: 0.905, sat: 0.78, bright: 0.98),
        DialPalette(id: 10, name: "酒红",   hue: 0.962, sat: 0.74, bright: 0.86),
        DialPalette(id: 11, name: "星银",   hue: 0.580, sat: 0.30, bright: 1.04)
    ]

    // MARK: - 颜色层（HSB 生成，保证 12 套主题的层次/对比度一致）

    private static func c(_ h: Double, _ s: Double, _ b: Double) -> Color {
        let hh = h.truncatingRemainder(dividingBy: 1)
        return Color(hue: hh < 0 ? hh + 1 : hh,
                     saturation: min(max(s, 0), 1),
                     brightness: min(max(b, 0), 1))
    }

    private func col(_ satMul: Double, _ brightMul: Double) -> Color {
        Self.c(hue, sat * satMul, bright * brightMul)
    }

    // 表盘底（5 档径向渐变）
    var plateCore: Color { col(0.78, 0.44) }
    var plateMid: Color  { col(0.86, 0.26) }
    var plateDeep: Color { col(0.90, 0.135) }
    var plateEdge: Color { col(0.92, 0.06) }
    var plateVoid: Color { col(0.90, 0.024) }

    // 中央圆盘（4 档径向渐变）
    var discCore: Color { col(0.76, 0.50) }
    var discMid: Color  { col(0.85, 0.22) }
    var discEdge: Color { col(0.90, 0.045) }
    var discVoid: Color { col(0.88, 0.02) }

    var halo: Color    { Self.c(hue, min(1, sat * 1.05), 0.64) }
    var accent: Color  { col(0.62, 0.90) }
    var accent2: Color { col(0.80, 0.80) }
    var rim: Color     { col(0.38, 0.95) }

    /// 金属拉丝表圈：48 段 conic 渐变（两个对置高光 + 细条纹）。
    /// `base` 基础亮度，`amp` 高光幅度。HTML 里用同一公式生成 CSS conic-gradient。
    func metalStops(base: Double, amp: Double) -> Gradient {
        let n = 48
        var stops: [Gradient.Stop] = []
        stops.reserveCapacity(n + 1)
        for i in 0...n {
            let deg = Double(i) * 360.0 / Double(n)
            let th = deg * .pi / 180
            let hl = pow(0.5 + 0.5 * cos(2 * (th - 0.60)), 1.7)
            let stripe = 0.020 * sin(th * 12)
            let l = min(1, max(0.06, base + amp * hl + stripe))
            stops.append(.init(color: Self.c(hue, sat * 0.20, l), location: deg / 360.0))
        }
        return Gradient(stops: stops)
    }

    // MARK: - 每日随机

    /// 20261217 形式的日期键
    static func dayKey(for date: Date) -> Int {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        let c = cal.dateComponents([.year, .month, .day], from: date)
        return (c.year ?? 2026) * 10000 + (c.month ?? 1) * 100 + (c.day ?? 1)
    }

    /// x = y*10000+m*100+d; x^=x<<13; x^=x>>17; x^=x<<5; idx = x % 12（与 HTML 预览一致）
    static func dayIndex(for date: Date) -> Int {
        var x = UInt32(truncatingIfNeeded: dayKey(for: date))
        x ^= x << 13
        x ^= x >> 17
        x ^= x << 5
        return Int(x % UInt32(all.count))
    }

    static func daily(for date: Date) -> DialPalette {
        all[dayIndex(for: date)]
    }
}
