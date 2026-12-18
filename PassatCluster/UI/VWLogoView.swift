import SwiftUI

/// 表盘底部的大众车标（发光款，暖黄灯芯 + 近光晕 + 远光晕）。
///
/// 形状用**官方平面车标的原始轮廓路径**（150×150 坐标系，圆心 (75,75)、外半径 50），
/// 圆环与 V/W 字母是一体轮廓（不是用几条不同粗细的描边拼出来的），所以比例不会变形。
/// 坐标先归一化到 0..100，再按 frame 等比缩放绘制。
struct VWLogoView: View {
    /// 跟随每日主题色：远光晕 accent2 / 近光晕 accent / 灯芯 rim（与预览页 CSS 变量一致）
    let palette: DialPalette

    var body: some View {
        Canvas { ctx, size in
            let side = min(size.width, size.height)
            let path = VWLogoArt.path(in: CGRect(origin: .zero, size: size))

            // 远光晕
            ctx.drawLayer { layer in
                layer.addFilter(.blur(radius: side * 0.026))
                layer.opacity = 0.60
                layer.fill(path, with: .color(palette.accent2))
            }
            // 近光晕
            ctx.drawLayer { layer in
                layer.addFilter(.blur(radius: side * 0.009))
                layer.opacity = 0.95
                layer.fill(path, with: .color(palette.accent))
            }
            // 灯芯
            ctx.fill(path, with: .color(palette.rim))
        }
    }
}

/// 车标两侧的发光横线：靠近车标一端最亮，向远端渐隐；颜色跟随每日主题色。
struct VWFlankLine: View {
    /// true：靠近车标的一端在左侧（右侧那条横线）；false：靠近车标的一端在右侧（左侧那条横线）
    let nearLeading: Bool
    let palette: DialPalette

    private var core: Color { palette.rim }
    private var glow: Color { palette.halo }

    var body: some View {
        GeometryReader { geo in
            let c = core
            let gradient = LinearGradient(
                stops: nearLeading
                    ? [.init(color: c.opacity(0.86), location: 0.00),
                       .init(color: c.opacity(0.30), location: 0.72),
                       .init(color: c.opacity(0.00), location: 1.00)]
                    : [.init(color: c.opacity(0.00), location: 0.00),
                       .init(color: c.opacity(0.30), location: 0.28),
                       .init(color: c.opacity(0.86), location: 1.00)],
                startPoint: .leading, endPoint: .trailing)
            Capsule()
                .fill(gradient)
                .shadow(color: glow.opacity(0.42), radius: geo.size.height * 4.5)
        }
    }
}

/// 大众车标路径：官方 SVG 路径数据 → SwiftUI `Path`。
enum VWLogoArt {
    /// 与预览页 `#vwSvg` 中的 `d` 完全一致（来源：官方 2019 平面车标 SVG 轮廓）
    static let svgPath = "M75 120.4c-24.9 0-45.3-20.5-45.3-45.4 0-5.6 1-10.9 2.9-15.9l26.5 53.3c.3.7.8 1.3 1.6 1.3s1.3-.6 1.6-1.3l12.2-27.3c.1-.3.3-.6.6-.6s.4.3.6.6l12.2 27.3c.3.7.8 1.3 1.6 1.3s1.3-.6 1.6-1.3l26.5-53.3c1.9 5 2.9 10.3 2.9 15.9-.2 24.9-20.6 45.4-45.5 45.4m0-55.7c-.3 0-.4-.3-.6-.6l-14.2-32c4.6-1.7 9.6-2.6 14.8-2.6s10.2.9 14.8 2.6l-14.2 32c-.2.4-.3.6-.6.6M60.5 97.6c-.3 0-.4-.3-.6-.6l-23-46.4C41 44.3 46.5 39 53.2 35.3l16.6 36.9c.2.6.7.8 1.2.8h8c.6 0 1-.1 1.3-.8l16.6-36.9c6.6 3.7 12.2 9 16.3 15.3L90 97c-.1.3-.3.6-.6.6s-.4-.3-.6-.6l-8.7-19.8c-.3-.7-.7-.8-1.3-.8h-8c-.6 0-1 .1-1.3.8L61.1 97c-.1.3-.3.6-.6.6M75 125c27.7 0 50-22.3 50-50s-22.3-50-50-50-50 22.3-50 50 22.3 50 50 50"

    /// 把官方路径（坐标范围 25..125）等比缩放进 `rect`，返回可绘制路径。
    static func path(in rect: CGRect) -> Path {
        var p = parse(svgPath)
        let side = min(rect.width, rect.height)
        let scale = side / 100.0
        let tx = rect.minX + (rect.width - side) / 2 - 25 * scale
        let ty = rect.minY + (rect.height - side) / 2 - 25 * scale
        p = p.applying(CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: tx, ty: ty))
        return p
    }

    // MARK: - 极简 SVG 路径解析（支持 M/m L/l H/h V/v C/c S/s Z/z 及隐式重复）

    private struct Tokenizer {
        let chars: [Character]
        var i = 0

        init(_ s: String) { chars = Array(s) }

        var isAtEnd: Bool { i >= chars.count }

        mutating func skipSeparators() {
            while i < chars.count {
                let c = chars[i]
                if c == " " || c == "," || c == "\n" || c == "\t" || c == "\r" { i += 1 } else { break }
            }
        }

        mutating func number() -> Double? {
            skipSeparators()
            guard i < chars.count else { return nil }
            var j = i
            if chars[j] == "+" || chars[j] == "-" { j += 1 }
            var digits = false
            while j < chars.count, chars[j].isNumber { j += 1; digits = true }
            if j < chars.count, chars[j] == "." {
                j += 1
                while j < chars.count, chars[j].isNumber { j += 1; digits = true }
            }
            guard digits else { return nil }
            let s = String(chars[i..<j])
            i = j
            return Double(s)
        }
    }

    static func parse(_ d: String) -> Path {
        var path = Path()
        var tk = Tokenizer(d)
        var cmd: Character = " "
        var prevCmd: Character = " "
        var cur = CGPoint.zero
        var subStart = CGPoint.zero
        var lastCtrl: CGPoint?

        loop: while true {
            tk.skipSeparators()
            if tk.isAtEnd { break }
            if tk.chars[tk.i].isLetter {
                cmd = tk.chars[tk.i]
                tk.i += 1
            }
            let rel = cmd.isLowercase
            switch cmd {
            case "M", "m":
                guard let x = tk.number(), let y = tk.number() else { break loop }
                let np = CGPoint(x: (rel ? cur.x : 0) + x, y: (rel ? cur.y : 0) + y)
                path.move(to: np)
                cur = np; subStart = np; lastCtrl = nil; prevCmd = cmd
                cmd = rel ? "l" : "L"        // 之后成对的数字按直线处理

            case "L", "l":
                guard let x = tk.number(), let y = tk.number() else { break loop }
                let np = CGPoint(x: (rel ? cur.x : 0) + x, y: (rel ? cur.y : 0) + y)
                path.addLine(to: np)
                cur = np; lastCtrl = nil; prevCmd = cmd

            case "H", "h":
                guard let x = tk.number() else { break loop }
                let np = CGPoint(x: (rel ? cur.x : 0) + x, y: cur.y)
                path.addLine(to: np)
                cur = np; lastCtrl = nil; prevCmd = cmd

            case "V", "v":
                guard let y = tk.number() else { break loop }
                let np = CGPoint(x: cur.x, y: (rel ? cur.y : 0) + y)
                path.addLine(to: np)
                cur = np; lastCtrl = nil; prevCmd = cmd

            case "C", "c":
                guard let x1 = tk.number(), let y1 = tk.number(),
                      let x2 = tk.number(), let y2 = tk.number(),
                      let x = tk.number(), let y = tk.number() else { break loop }
                let base = rel ? cur : .zero
                let c1 = CGPoint(x: base.x + x1, y: base.y + y1)
                let c2 = CGPoint(x: base.x + x2, y: base.y + y2)
                let np = CGPoint(x: base.x + x, y: base.y + y)
                path.addCurve(to: np, control1: c1, control2: c2)
                cur = np; lastCtrl = c2; prevCmd = cmd

            case "S", "s":
                guard let x2 = tk.number(), let y2 = tk.number(),
                      let x = tk.number(), let y = tk.number() else { break loop }
                let base = rel ? cur : .zero
                let prev = Character(prevCmd.lowercased())
                let c1: CGPoint
                if (prev == "c" || prev == "s"), let lc = lastCtrl {
                    c1 = CGPoint(x: 2 * cur.x - lc.x, y: 2 * cur.y - lc.y)
                } else {
                    c1 = cur
                }
                let c2 = CGPoint(x: base.x + x2, y: base.y + y2)
                let np = CGPoint(x: base.x + x, y: base.y + y)
                path.addCurve(to: np, control1: c1, control2: c2)
                cur = np; lastCtrl = c2; prevCmd = cmd

            case "Z", "z":
                path.closeSubpath()
                cur = subStart; lastCtrl = nil; prevCmd = cmd

            default:
                break loop
            }
        }
        return path
    }
}
