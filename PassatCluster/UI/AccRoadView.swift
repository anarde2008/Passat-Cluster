import SwiftUI
import Foundation

// MARK: - ACC 示意动画（正方形主题色卡片 + FSD 彩虹路 · 弯曲三车道，与左侧媒体卡左右对称）

/// 右侧 ACC 示意动画（参照 Tesla FSD 彩虹路，用户提供的帕萨特 PHEV 俯视图作本车）：
/// - 正方形卡片（与左侧媒体卡同尺寸），居于「圆盘—右边界」正中；
/// - 不显示任何 ACC 状态文字，状态只由点亮/流动表达；
/// - 四条细白线（外侧边线 + 内侧中间车道边线）的相对位置按用户手绘稿，且全部为**单点透视直线**：灭点在画布正上方 0.70h 的中线上，外侧两条从顶部 ±0.25w 起、约 70% 高度处抵达左右边缘；内侧两条从顶部 ±0.091w 起张到底部 ±0.221w，包住本车；
/// - **仅中间车道显示彩虹路**（严格裁剪在中间车道内，向近处流动），两侧车道保持暗色；
/// - 本车图片位于中间车道底部（Assets: CarTop），车底彩色反光随彩虹流动变色、车头前照光呼吸；
/// - ACC 关闭：只有静态暗色 3 车道与小车（不点亮彩虹、不流动、无粒子/反光/前照光、无 HUD）；
/// - ACC 待机：彩虹路 55% 柔和点亮并流动，左上角白圈 HUD；
/// - ACC 介入：彩虹全亮，左上角 HUD 变绿（不显示跟车档条）。
/// - 不画车道居中或方向盘（本车只有 ACC、没有 LCC）。
struct AccRoadView: View {
    let acc: ACCState?
    let setSpeed: Double?
    let gap: Int?
    let palette: DialPalette

    var body: some View {
        GeometryReader { geo in
            let cw = geo.size.width
            let ch = geo.size.height
            let pad = cw * 0.0515          // 14 / 272：Canvas 区 244×244，与预览一致
            let canvasW = cw - pad * 2
            let canvasH = ch - pad * 2
            let carW = canvasW * 0.190
            let carH = carW * (758.0 / 560.0)
            let carCenterY = pad + canvasH * 0.935 - carH / 2

            ZStack(alignment: .topLeading) {
                ThemeCardBackground(palette: palette, width: cw, mirrored: true)

                // 整幅场景（道路 / 彩虹 / 车道线 / 阴影与光效 / 粒子）每帧重绘
                TimelineView(.animation) { tl in
                    Canvas { ctx, size in
                        Self.draw(&ctx, size: size, acc: acc, t: tl.date.timeIntervalSinceReferenceDate)
                    }
                }
                .padding(pad)

                // 本车：用户提供的帕萨特 PHEV 高空俯视图（透明底），叠在 Canvas 之上
                Image("CarTop")
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: carW, height: carH)
                    .shadow(color: Color(hex: 0xB9DCFF).opacity(0.30), radius: 3)
                    .shadow(color: .black.opacity(0.55), radius: 2, x: 0, y: 2)
                    .position(x: cw * 0.5, y: carCenterY)

                // 左上角 HUD：设定车速圈 + 跟车距离档（仅 ACC 非关闭时出现；介入时点亮为绿色）
                if let acc, acc != .off, let s = setSpeed {
                    VStack(alignment: .leading, spacing: ch * 0.02) {
                        Text("\(Int(s.rounded()))")
                            .font(ClusterTheme.rounded(cw * 0.045, .heavy))
                            .monospacedDigit()
                            .foregroundStyle(acc == .active ? Color(hex: 0xEAFFF1) : .white)
                            .frame(width: cw * 0.110, height: cw * 0.110)
                            .background(Circle().fill(Color(hex: 0x04070C).opacity(0.50)))
                            .overlay(
                                Circle().stroke(acc == .active ? ClusterTheme.green.opacity(0.82) : Color.white.opacity(0.40),
                                                lineWidth: 1.3)
                            )
                            .shadow(color: acc == .active ? ClusterTheme.green.opacity(0.28) : .clear, radius: 6)
                    }
                    .padding(.leading, 12)
                    .padding(.top, 12)
                }
            }
            .frame(width: cw, height: ch)
            .clipShape(RoundedRectangle(cornerRadius: 33, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 33, style: .continuous)
                    .stroke(Color.white.opacity(0.13), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.55), radius: cw * 0.075, y: cw * 0.045)
        }
    }

    // MARK: - 绘制

    private static let rainbowTable: [(Double, UInt32)] = [
        (0.00, 0xFF1F2E), (0.07, 0xFF7A00), (0.15, 0xFFE600), (0.24, 0xB4FF00),
        (0.33, 0x2CFF4E), (0.45, 0x00F0FF), (0.56, 0x00A2FF), (0.66, 0x2D4BFF),
        (0.76, 0x8A2BFF), (0.86, 0xFF2BD6), (0.94, 0xFF1F6E), (1.00, 0xFF1F2E)
    ]

    private static func frac(_ v: Double) -> Double {
        let f = v - floor(v)
        return f < 0 ? f + 1 : f
    }

    /// 彩虹色（与 HTML 预览同一张色表线性插值）
    private static func rainbowColor(_ hue: Double) -> Color {
        let h = frac(hue)
        for i in 0..<(rainbowTable.count - 1) {
            let a = rainbowTable[i], b = rainbowTable[i + 1]
            if h >= a.0 && h <= b.0 {
                let k = b.0 > a.0 ? (h - a.0) / (b.0 - a.0) : 0
                let r = (Double((a.1 >> 16) & 0xFF) * (1 - k) + Double((b.1 >> 16) & 0xFF) * k) / 255
                let g = (Double((a.1 >> 8) & 0xFF) * (1 - k) + Double((b.1 >> 8) & 0xFF) * k) / 255
                let bl = (Double(a.1 & 0xFF) * (1 - k) + Double(b.1 & 0xFF) * k) / 255
                return Color(.sRGB, red: r, green: g, blue: bl, opacity: 1)
            }
        }
        return Color(hex: rainbowTable[0].1)
    }

    /// 纵向彩虹渐变：每屏高度约 1.35 个循环；phase 增大 → 色带向近处（下方）流动
    private static func rainbowStops(phase: Double, topPad: CGFloat = 0, total: CGFloat? = nil) -> [Gradient.Stop] {
        let cycles = 1.0 / 0.74
        let n = 40
        let tot = total ?? 1
        let hh = tot - 2 * topPad
        var stops: [Gradient.Stop] = []
        for i in 0...n {
            let p = CGFloat(i) / CGFloat(n)
            // 归一化到原始画面高度（0..h），保证扩展区延续同一循环
            let yNorm = Double((p * tot - topPad) / max(hh, 1))
            stops.append(.init(color: rainbowColor(yNorm * cycles - phase), location: p))
        }
        return stops
    }

    private static func draw(_ ctx: inout GraphicsContext, size: CGSize, acc: ACCState?, t: TimeInterval) {
        let w = size.width
        let h = size.height
        let mode = acc ?? .off
        let on = mode != .off
        let active = mode == .active

        let cx = w * 0.5
        let padT = w * 0.0574        // 14 / 244：道路上下延伸到卡片边（与预览一致）

        // 四线相对位置（用户手绘稿，居中对称）+ **单点透视直线**：
        // 四条线都是同一个灭点（画布正上方 0.70h 的中线上）射出的直线，近宽远窄、斜率恒定，远端不弯。
        //  - 外侧两条：顶部 ±0.250w → 约 70% 高度处抵达左右边缘并继续出画；
        //  - 内侧两条（中间车道边线）：顶部 ±0.091w → 底部 ±0.221w，包住本车。
        let vanishY = -0.70 * h
        func perspHalf(_ top: CGFloat) -> (CGFloat) -> CGFloat {
            { y in w * top * (y - vanishY) / (0 - vanishY) }
        }
        let outerHalf = perspHalf(0.250)
        let innerHalf = perspHalf(0.091)
        func rainbowHalf(_ y: CGFloat) -> CGFloat { innerHalf(y) * 0.93 }

        /// 沿 y 的对称多边形（路面 / 彩虹裁剪）：x = cx ± half(y)
        func edgePath(_ half: (CGFloat) -> CGFloat, steps: Int = 28) -> Path {
            var left: [CGPoint] = [], right: [CGPoint] = []
            for i in 0...steps {
                let y = -padT + (h + 2 * padT) * CGFloat(i) / CGFloat(steps)
                let hw = half(y)
                left.append(CGPoint(x: cx - hw, y: y))
                right.append(CGPoint(x: cx + hw, y: y))
            }
            var p = Path()
            p.move(to: left[0])
            for pt in left.dropFirst() { p.addLine(to: pt) }
            for pt in right.reversed() { p.addLine(to: pt) }
            p.closeSubpath()
            return p
        }
        /// 沿一条线的"带"：中心 x = cx + side × half(y)，半宽由 wTop → wBot
        func stripPath(_ half: (CGFloat) -> CGFloat, side: CGFloat, wTop: CGFloat, wBot: CGFloat, steps: Int = 28) -> Path {
            var a: [CGPoint] = [], b: [CGPoint] = []
            for i in 0...steps {
                let tt = CGFloat(i) / CGFloat(steps)
                let y = -padT + (h + 2 * padT) * tt
                let xc = cx + side * half(y)
                let ww = wTop + (wBot - wTop) * tt
                a.append(CGPoint(x: xc - ww, y: y))
                b.append(CGPoint(x: xc + ww, y: y))
            }
            var p = Path()
            p.move(to: a[0])
            for pt in a.dropFirst() { p.addLine(to: pt) }
            for pt in b.reversed() { p.addLine(to: pt) }
            p.closeSubpath()
            return p
        }

        // 相位：流动速度恒定（切换状态不跳相位），状态只控制亮度
        let rbPhase = frac(t * 0.22)

        let road = edgePath(outerHalf)
        let lane = edgePath(rainbowHalf)      // 中间车道（彩虹只显示在这里，略窄于车道线）

        // 1) 远处雾光 + 底部暗色地面 + 路面
        let fogCenter = CGPoint(x: cx, y: h * 0.14)
        ctx.fill(Path(ellipseIn: CGRect(x: fogCenter.x - w * 0.44, y: fogCenter.y - h * 0.17,
                                        width: w * 0.88, height: h * 0.34)),
                 with: .radialGradient(
                    Gradient(colors: [Color(hex: 0xE6F1FF).opacity(0.10), Color(hex: 0xE6F1FF).opacity(0)]),
                    center: fogCenter, startRadius: 0, endRadius: w * 0.44))

        ctx.fill(Path(CGRect(x: 0, y: h * 0.38, width: w, height: h * 0.62)),
                 with: .linearGradient(
                    Gradient(stops: [
                        .init(color: Color(hex: 0x03050A).opacity(0), location: 0),
                        .init(color: Color(hex: 0x03050A).opacity(0.82), location: 0.35),
                        .init(color: Color(hex: 0x020408).opacity(0.96), location: 1)
                    ]),
                    startPoint: CGPoint(x: 0, y: h * 0.38), endPoint: CGPoint(x: 0, y: h)))

        ctx.fill(road, with: .linearGradient(
            Gradient(stops: [
                .init(color: Color(hex: 0x010205).opacity(0.98), location: 0),
                .init(color: Color(hex: 0x04070D).opacity(0.97), location: 0.5),
                .init(color: Color(hex: 0x070B13).opacity(0.98), location: 1)
            ]),
            startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: 0, y: h)))

        // 2) 两条外侧边线（细白线：远处渐隐、近处略粗）
        let lineGrad = Gradient(stops: [
            .init(color: Color.white.opacity(0.28), location: 0),
            .init(color: Color.white.opacity(0.72), location: 0.45),
            .init(color: Color.white.opacity(0.95), location: 1)
        ])
        for side in [CGFloat(-1), 1] {
            let p = stripPath(outerHalf, side: side, wTop: 0.42, wBot: 0.80)
            ctx.drawLayer { l in
                l.addFilter(.blur(radius: 1.8))
                l.opacity = 0.36
                l.fill(p, with: .linearGradient(lineGrad, startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: 0, y: h)))
            }
            ctx.fill(p, with: .linearGradient(lineGrad, startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: 0, y: h)))
        }

        // 3) 彩虹光带：严格裁剪在中间车道内（仅中间车道显示彩虹路）
        let fullRect = Path(CGRect(x: 0, y: -padT, width: w, height: h + 2 * padT))
        if on {
            let rbAlpha = active ? 1.0 : 0.55
            let grad = Gradient(stops: rainbowStops(phase: rbPhase, topPad: padT, total: h + 2 * padT))
            ctx.drawLayer { layer in
                layer.opacity = rbAlpha
                // bloom：外层 clip 到中间车道（blur 溢出被裁掉），不染色两侧车道
                layer.drawLayer { outer in
                    outer.clip(to: lane)
                    outer.drawLayer { l in
                        l.addFilter(.blur(radius: 5))
                        l.opacity = 0.55
                        l.fill(fullRect, with: .linearGradient(grad, startPoint: CGPoint(x: 0, y: -padT), endPoint: CGPoint(x: 0, y: h + padT)))
                    }
                }
                // 主体：clip 到中间车道 + 柔边 + 中心提亮
                layer.drawLayer { l in
                    l.clip(to: lane)
                    l.addFilter(.blur(radius: 1.4))
                    l.fill(fullRect, with: .linearGradient(grad, startPoint: CGPoint(x: 0, y: -padT), endPoint: CGPoint(x: 0, y: h + padT)))
                    l.blendMode = .sourceAtop
                    l.fill(fullRect, with: .linearGradient(
                        Gradient(stops: [
                            .init(color: Color.white.opacity(0), location: 0.32),
                            .init(color: Color.white.opacity(0.16), location: 0.5),
                            .init(color: Color.white.opacity(0), location: 0.68)
                        ]),
                        startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: w, y: 0)))
                }
                // 顶部渐隐（远处融入暗场；3% 起亮，20% 满亮）
                let totalH = h + 2 * padT
                func loc(_ y: CGFloat) -> CGFloat { (y + padT) / totalH }
                layer.blendMode = .destinationIn
                layer.fill(fullRect, with: .linearGradient(
                    Gradient(stops: [
                        .init(color: Color.black.opacity(0), location: 0),
                        .init(color: Color.black.opacity(0), location: loc(0)),
                        .init(color: Color.black.opacity(0), location: loc(0.03 * h)),
                        .init(color: Color.black.opacity(1), location: loc(0.20 * h)),
                        .init(color: Color.black.opacity(1), location: 1)
                    ]),
                    startPoint: CGPoint(x: 0, y: -padT), endPoint: CGPoint(x: 0, y: h + padT)))
            }
        }

        // 4) 两条车道分隔线（细白线；3 条车道；画在彩虹之上，ACC 关闭时也显示）
        let laneGrad = Gradient(stops: [
            .init(color: Color.white.opacity(0.28), location: 0),
            .init(color: Color.white.opacity(0.72), location: 0.45),
            .init(color: Color.white.opacity(0.95), location: 1)
        ])
        for side in [CGFloat(-1), 1] {
            let p = stripPath(innerHalf, side: side, wTop: 0.42, wBot: 0.80)
            ctx.drawLayer { l in
                l.addFilter(.blur(radius: 1.2))
                l.opacity = 0.36
                l.fill(p, with: .linearGradient(laneGrad, startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: 0, y: h)))
            }
            ctx.fill(p, with: .linearGradient(laneGrad, startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: 0, y: h)))
        }

        // 小车几何（与预览一致；车体图片由 SwiftUI 层叠加）
        let carW = w * 0.190
        let carH = carW * (758.0 / 560.0)
        let cBot = h * 0.935
        let cy0 = cBot - carH

        // 5) 车底彩色反光（颜色随彩虹流动变化）
        if on {
            let hue = Double(cBot / h) * (1.0 / 0.74) - rbPhase
            let reflRect = CGRect(x: cx - carW * 0.62, y: cBot - carH * 0.115, width: carW * 1.24, height: carH * 0.20)
            ctx.drawLayer { l in
                l.addFilter(.blur(radius: 6))
                l.opacity = active ? 0.30 : 0.16
                l.fill(Path(ellipseIn: reflRect), with: .color(rainbowColor(hue)))
            }
        }

        // 6) 车头前方高光（车灯照亮路面，呼吸）
        if on {
            let breathe = 0.86 + 0.14 * sin(t * 2.4)
            let gx = cx, gy = cy0 - carH * 0.36
            let rx = carW * 0.62, ry = carH * 0.30
            ctx.drawLayer { l in
                l.opacity = (active ? 0.90 : 0.38) * breathe
                l.fill(Path(ellipseIn: CGRect(x: gx - rx, y: gy - ry, width: rx * 2, height: ry * 2)),
                       with: .radialGradient(
                        Gradient(stops: [
                            .init(color: Color.white.opacity(0.85), location: 0),
                            .init(color: Color(hex: 0xC9F6FF).opacity(0.42), location: 0.34),
                            .init(color: Color(hex: 0x7FE6FF).opacity(0), location: 1)
                        ]),
                        center: CGPoint(x: gx, y: gy), startRadius: 0, endRadius: rx))
            }
        }

        // 7) 车底阴影
        ctx.drawLayer { l in
            l.addFilter(.blur(radius: 3))
            l.fill(Path(ellipseIn: CGRect(x: cx - carW * 0.60, y: cBot - carH * 0.105, width: carW * 1.20, height: carH * 0.17)),
                    with: .color(.black.opacity(0.82)))
        }

        // 8) 氛围粒子（仅在点亮时可见并缓慢下移）
        if on {
            for i in 0..<9 {
                let r1 = abs((sin(Double(i) * 12.9898) * 43758.5453).truncatingRemainder(dividingBy: 1))
                let r2 = abs((sin(Double(i) * 78.233 + 1.7) * 43758.5453).truncatingRemainder(dividingBy: 1))
                let r3 = abs((sin(Double(i) * 37.719 + 4.2) * 43758.5453).truncatingRemainder(dividingBy: 1))
                let x = w * CGFloat(0.08 + 0.84 * r1)
                let y = CGFloat(frac(r2 + t * (0.016 + 0.028 * r3))) * h
                let rad = CGFloat(0.5 + r3 * 0.9)
                let op = (0.08 + 0.18 * r3) * (active ? 1 : 0.55)
                ctx.fill(Path(ellipseIn: CGRect(x: x - rad, y: y - rad, width: rad * 2, height: rad * 2)),
                         with: .color(Color(hex: 0xEAF6FF).opacity(op)))
            }
        }
    }
}
