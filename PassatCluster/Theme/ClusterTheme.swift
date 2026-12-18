import SwiftUI

enum ClusterTheme {
    static let bg = Color.black
    static let silver = Color(red: 0.82, green: 0.84, blue: 0.88)
    static let silverDim = Color(white: 0.43)
    static let textDim = Color(white: 0.62)
    static let green = Color(red: 0.22, green: 0.92, blue: 0.48)
    static let red = Color(red: 0.94, green: 0.15, blue: 0.18)
    static let amber = Color(red: 1.0, green: 0.68, blue: 0.16)
    static let blue = Color(red: 0.29, green: 0.64, blue: 1.0)
    static let cardFill = Color.white.opacity(0.045)
    static let cardStroke = Color.white.opacity(0.08)

    static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "HH:mm"
        return f
    }()

    /// "12月17日 周四"
    static let dateWeekdayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日 EEE"
        return f
    }()

    static func rounded(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
}

/// 卡片容器：黑底 + 极淡描边 + 圆角
struct GlassCard: ViewModifier {
    var radius: CGFloat = 16
    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(ClusterTheme.cardFill)
                    .overlay(
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .stroke(ClusterTheme.cardStroke, lineWidth: 1)
                    )
            )
    }
}

extension View {
    func glassCard(radius: CGFloat = 16) -> some View {
        modifier(GlassCard(radius: radius))
    }
}

extension Color {
    /// 0xRRGGBB 十六进制颜色（sRGB）
    init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255.0,
                  green: Double((hex >> 8) & 0xFF) / 255.0,
                  blue: Double(hex & 0xFF) / 255.0,
                  opacity: alpha)
    }
}
