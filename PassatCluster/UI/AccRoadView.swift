import SwiftUI
import Foundation

// MARK: - ACC 示意动画（正方形主题色卡片 + FSD 彩虹路 · 弯曲三车道，与左侧媒体卡左右对称）

/// 右侧 ACC 示意动画（参照 Tesla FSD 彩虹路，用户提供的帕萨特 PHEV 俯视图作本车）：
/// - 正方形卡片（与左侧媒体卡同尺寸），居于「圆盘—右边界」正中；
/// - 不显示任何 ACC 状态文字，状态只由点亮/流动表达；
/// - 四条细白线（外侧边线 + 内侧中间车道边线）的相对位置按用户手绘稿，且全部为**单点透视直线**：灭点在画布正上方 0.70h 的中线上，外侧两条从顶部 ±0.25w 起、约 70% 高度处抵达左右边缘；内侧两条从顶部 ±0.091w 起张到底部 ±0.221w，包住本车；
/// - **内侧两条在 ACC 关闭时是虚线**（符合现实道路），ACC 开启时收为实线；虚线按世界等距在 log 透视坐标上分段，远端短近端长；
/// - **仅中间车道显示彩虹路**（严格裁剪在中间车道内，向近处流动），两侧车道保持暗色；
/// - 本车图片位于中间车道底部（Assets: CarTop），车底彩色反光随彩虹流动变色、车头前照光呼吸；
/// - **装饰循环（2026-12-21 用户定稿）**：63 秒一轮，先「ACC 关闭效果」3 秒，
///   再「ACC 开启效果 / 动态彩虹路」60 秒，无限循环。不接真实 ACC 状态、不做状态文字。
/// - **空中特效（2026-12-21 定稿）**：气球 / 小星 / 雪花 / 棉花糖云 / 流星 / 花瓣铺满整个画面，
///   由设置页开关独立控制；全部矢量绘制、独立种子与速度、两端淡入淡出，不进入真实 ACC 状态链路。
/// - **贴地装饰（2026-12-21 新增）**：两条白色车道线上的发光道钉、中间车道内的路面流萤、
///   车尾拖出的彩色光带；都跟随彩虹相位，63 秒两相位连续（关闭相位只收一档亮度，不突然消失）。
/// - 关闭效果：静态暗色 3 车道与小车（内侧车道线为虚线、不点亮彩虹、不流动、无粒子、无车底彩色反光，装饰收暗）；
/// - 开启效果：彩虹全亮并向近处流动，车底反光随彩虹变色；
/// - **前照灯扇形光锥常亮**：现实里关 ACC 不等于关大灯。光从车头射出在地面铺开成
///   一片近窄远宽的扇形渐变区（不是两个亮点），两个相位都存在，关闭相位只收一档亮度。
/// - 不画车道居中或方向盘（本车只有 ACC、没有 LCC）。
///
/// 循环相位以 `timeIntervalSinceReferenceDate` 为准，跨帧连续、不跳相位；
/// 状态控制亮度与内侧车道线的实/虚，虚实通过间隙张开过渡，彩虹流动相位 `rbPhase` 独立恒定，切换瞬间不会闪一下。
struct AccRoadView: View {
    let palette: DialPalette
    /// 开关写在设置页，用 @AppStorage 与设置页共享同一份 UserDefaults，切页即时生效。
    @AppStorage("accShowSkyEffects") private var showSky = true

    /// 63 秒循环：0~3s 关闭，3~63s 开启。
    private static func displayState(at t: TimeInterval) -> ACCState {
        let phase = t.truncatingRemainder(dividingBy: 63.0)
        return phase < 3.0 ? .off : .active
    }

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
                    let t = tl.date.timeIntervalSinceReferenceDate
                    let display = Self.displayState(at: t)
                    Canvas { ctx, size in
                        Self.draw(&ctx, size: size, acc: display, t: t, showSky: showSky)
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

                // 设定车速 HUD 已移除：本卡现在是纯装饰循环，不表达任何真实 ACC 状态。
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

    private static func draw(_ ctx: inout GraphicsContext, size: CGSize, acc: ACCState?, t: TimeInterval,
                             showSky: Bool) {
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
        /// 沿一条线的"带"：中心 x = cx + side × half(y)，半宽由 wTop → wBot。
        /// yFrom/yTo 用于截取其中一段（画透视虚线时每一段单独取）；厚度仍按整幅画布的位置插值，
        /// 所以截出来的短段和整条线一样「远细近粗」，不会出现接缝。
        func stripPath(_ half: (CGFloat) -> CGFloat, side: CGFloat, wTop: CGFloat, wBot: CGFloat,
                       yFrom: CGFloat? = nil, yTo: CGFloat? = nil, steps: Int = 28) -> Path {
            let y0 = yFrom ?? -padT
            let y1 = yTo ?? h + padT
            let total = h + 2 * padT
            var a: [CGPoint] = [], b: [CGPoint] = []
            for i in 0...steps {
                let tt = CGFloat(i) / CGFloat(steps)
                let y = y0 + (y1 - y0) * tt
                let globalT = (y + padT) / total
                let xc = cx + side * half(y)
                let ww = wTop + (wBot - wTop) * globalT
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

        // 3.5) 路面流萤：贴地小光点，严格裁剪在中间车道内，与彩虹同向流动
        drawGroundFireflies(&ctx, w: w, h: h, t: t,
                            rbPhase: rbPhase, lane: lane, on: on, active: active)

        // 4) 两条车道分隔线（3 条车道；画在彩虹之上，ACC 关闭时也显示）。
        //    现实里的车道分隔线是虚线：ACC 关闭 3s 内按单点透视画等距虚线（远端短、近端长），
        //    ACC 开启 60s 内收为实线。切换不是两套图形叠加，而是让每段末端的间隙从 0 张开到
        //    半个周期——虚线「长出来」而不是「闪出来」，63s 循环不跳变。
        let laneGrad = Gradient(stops: [
            .init(color: Color.white.opacity(0.28), location: 0),
            .init(color: Color.white.opacity(0.72), location: 0.45),
            .init(color: Color.white.opacity(0.95), location: 1)
        ])

        // 关闭相位 0~3s，两端各留 0.45s 做间隙开合；开启相位 duty=1（实线）。
        let cyc63 = t.truncatingRemainder(dividingBy: 63.0)
        let ramp = 0.45
        let open: CGFloat = cyc63 < 3.0
            ? CGFloat(min(min(cyc63 / ramp, (3.0 - cyc63) / ramp), 1.0))
            : 0
        let duty = 1.0 - 0.50 * open          // 1 = 实线；0.5 = 线段与间隙等长

        // 等距是「世界坐标等距」：透视下屏幕 y 的步长 ∝ 到灭点的距离，
        // 故在 log(y + 0.70h) 上等分，近端线段长、远端线段短，与四条车道线同一灭点。
        let vanish = 0.70 * h
        let sTop = log(Double((-padT + vanish) / vanish))
        let sBot = log(Double((h + padT + vanish) / vanish))
        let du = (sBot - sTop) / 8.0
        func lanePath(side: CGFloat) -> Path {
            guard duty < 0.999 else {
                return stripPath(innerHalf, side: side, wTop: 0.42, wBot: 0.80)
            }
            var p = Path()
            let i0 = Int(floor(sTop / du))
            let i1 = Int(ceil(sBot / du))
            for i in i0...i1 {
                let a = max(sTop, Double(i) * du)
                let b = min(sBot, Double(i) * du + du * Double(duty))
                guard b > a else { continue }
                let ya = vanish * CGFloat(exp(a)) - vanish
                let yb = vanish * CGFloat(exp(b)) - vanish
                guard yb - ya > 1.5 else { continue }   // 画布顶外的一小截残段不画
                p.addPath(stripPath(innerHalf, side: side, wTop: 0.42, wBot: 0.80,
                                    yFrom: ya, yTo: yb, steps: 4))
            }
            return p
        }

        for side in [CGFloat(-1), 1] {
            let p = lanePath(side: side)
            ctx.drawLayer { l in
                l.addFilter(.blur(radius: 1.2))
                l.opacity = 0.36
                l.fill(p, with: .linearGradient(laneGrad, startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: 0, y: h)))
            }
            ctx.fill(p, with: .linearGradient(laneGrad, startPoint: CGPoint(x: 0, y: 0), endPoint: CGPoint(x: 0, y: h)))
        }

        // 4.5) 发光道钉：沿两条白色车道线排布，远密近疏，颜色随彩虹相位依次呼吸
        drawRoadStuds(&ctx, w: w, h: h, t: t,
                      innerHalf: innerHalf, rbPhase: rbPhase, on: on, active: active)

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

        // 5.5) 车尾光带：车尾后方一小段彩色拖尾，颜色随彩虹相位流动，两个相位连续
        drawTailTrail(&ctx, cx: cx, carW: carW, cBot: cBot,
                      rbPhase: rbPhase, on: on, active: active)

        // 6) 前照灯扇形光锥：从车头射到地面的一片渐变发光区（不是两个亮点）。
        //    关 ACC 不等于关大灯 —— 两个相位都画，只把亮度收一档，切换瞬间不出现/消失。
        drawHeadlightBeam(&ctx, cx: cx, carW: carW, carH: carH,
                          noseY: cy0, intensity: on ? 1.0 : 0.72)

        // 7) 车底阴影
        ctx.drawLayer { l in
            l.addFilter(.blur(radius: 3))
            l.fill(Path(ellipseIn: CGRect(x: cx - carW * 0.60, y: cBot - carH * 0.105, width: carW * 1.20, height: carH * 0.17)),
                    with: .color(.black.opacity(0.82)))
        }

        // 8) 全画面空中特效（气球 / 小星 / 雪花），设置页开关独立控制整组绘制
        drawSkyEffects(&ctx, w: w, h: h, t: t, on: on, active: active, showSky: showSky)
    }

    // MARK: - 贴地装饰（发光道钉 / 路面流萤 / 车尾光带）

    /// 路面流萤：贴地暖金小光点，严格裁在中间车道内，与彩虹同向（向近处）流动。
    /// 整组只开一层 blur + 一次 clip，避免每颗光点各起一层滤镜拖慢真机帧率。
    private static func drawGroundFireflies(_ ctx: inout GraphicsContext,
                                            w: CGFloat, h: CGFloat, t: TimeInterval,
                                            rbPhase: Double, lane: Path,
                                            on: Bool, active: Bool) {
        let level: CGFloat = on ? (active ? 1.0 : 0.55) : 0.30
        // 彩虹相位也驱动一点亮度，让流萤不是孤立闪烁，而是跟着路面一起呼吸。
        let swell = 0.85 + 0.15 * CGFloat(sin(rbPhase * Double.pi * 2))
        ctx.drawLayer { layer in
            layer.clip(to: lane)
            layer.addFilter(.blur(radius: 1.1))
            layer.blendMode = .screen
            for i in 0..<14 {
                let seed = Double(i) * 7.31 + 1.7
                let u = CGFloat(noise(i, 2.4 + seed))
                let speed = 0.11 + 0.05 * noise(i, 5.8 + seed)
                let p = frac(seed * 0.137 + t * speed)
                let y = h * (p * 1.08 - 0.04)
                // 中间车道半宽（与 innerHalf × 0.93 完全一致），只占内侧 82%，不压车道线
                let half = w * 0.091 * (y + 0.70 * h) / (0.70 * h) * 0.93
                let x = w * 0.5 + (u * 2 - 1) * half * 0.82
                let r = w * (0.0018 + 0.0016 * CGFloat(p))
                let fade = CGFloat(sin(Double.pi * min(max(p, 0), 1)))
                let op = 0.42 * fade * swell * level
                layer.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r * 0.55,
                                                  width: r * 2, height: r * 1.1)),
                           with: .color(Color(hex: 0xFFE1A6).opacity(op)))
            }
        }
    }

    /// 发光道钉：沿两条白色车道线各 12 颗，远密近疏、近大远小，与四条车道线同一灭点。
    /// 颜色取彩虹同相位（稍慢一档，避免和路面完全同步显得机械），亮度按序号错相呼吸，
    /// 形成沿路向前推进的"波浪"。两层各只开一次 blur，开销固定。
    private static func drawRoadStuds(_ ctx: inout GraphicsContext,
                                      w: CGFloat, h: CGFloat, t: TimeInterval,
                                      innerHalf: (CGFloat) -> CGFloat,
                                      rbPhase: Double, on: Bool, active: Bool) {
        let level: CGFloat = on ? (active ? 1.0 : 0.62) : 0.34
        var studs: [(x: CGFloat, y: CGFloat, r: CGFloat, hue: Double, breathe: CGFloat)] = []
        for side in [CGFloat(-1), 1] {
            for i in 0..<12 {
                let f = CGFloat(pow(Double(i) / 11.0, 1.45))
                let y = h * (0.06 + 0.90 * f)
                let x = w * 0.5 + side * innerHalf(y)
                let r = w * (0.0014 + 0.0022 * f)
                let hue = Double(y / h) * (1.0 / 0.74) - rbPhase * 0.55
                let breathe = 0.55 + 0.45 * CGFloat(sin(t * 1.1 - Double(i) * 0.42))
                studs.append((x: x, y: y, r: r, hue: hue, breathe: breathe))
            }
        }
        // 外晕：大一圈、淡，让道钉像嵌在路面里发光而不是贴上去的圆点
        ctx.drawLayer { l in
            l.addFilter(.blur(radius: 2.2))
            l.opacity = 0.52 * level
            l.blendMode = .screen
            for s in studs {
                l.fill(Path(ellipseIn: CGRect(x: s.x - s.r * 2.2, y: s.y - s.r * 1.4,
                                              width: s.r * 4.4, height: s.r * 2.8)),
                       with: .color(rainbowColor(s.hue)))
            }
        }
        // 灯芯：细小的实心点，避免整条路都糊成一片光
        ctx.drawLayer { l in
            l.blendMode = .screen
            for s in studs {
                l.fill(Path(ellipseIn: CGRect(x: s.x - s.r, y: s.y - s.r * 0.65,
                                              width: s.r * 2, height: s.r * 1.3)),
                       with: .color(rainbowColor(s.hue).opacity(0.88 * s.breathe * level)))
            }
        }
    }

    /// 车尾光带：从车尾两角向下收窄、渐隐的一小段彩色拖尾（车图压住起点）。
    /// 关闭相位仍保留一档弱光，63 秒切换时不会突然出现/消失。
    private static func drawTailTrail(_ ctx: inout GraphicsContext,
                                      cx: CGFloat, carW: CGFloat, cBot: CGFloat,
                                      rbPhase: Double, on: Bool, active: Bool) {
        let level: CGFloat = on ? (active ? 1.0 : 0.62) : 0.40
        let hue = 0.935 * (1.0 / 0.74) - rbPhase
        let yStart = cBot - carW * 0.02
        let yEnd = cBot + carW * 0.34
        let half = carW * 0.46
        var trail = Path()
        trail.move(to: CGPoint(x: cx - half, y: yStart))
        trail.addLine(to: CGPoint(x: cx - half * 0.55, y: yEnd))
        trail.addLine(to: CGPoint(x: cx + half * 0.55, y: yEnd))
        trail.addLine(to: CGPoint(x: cx + half, y: yStart))
        trail.closeSubpath()
        ctx.drawLayer { l in
            l.addFilter(.blur(radius: carW * 0.10))
            l.opacity = 0.52 * level
            l.blendMode = .screen
            l.fill(trail, with: .linearGradient(
                Gradient(stops: [
                    .init(color: rainbowColor(hue).opacity(0.55), location: 0),
                    .init(color: rainbowColor(hue + 0.06).opacity(0.22), location: 0.5),
                    .init(color: Color.clear, location: 1)
                ]),
                startPoint: CGPoint(x: 0, y: yStart), endPoint: CGPoint(x: 0, y: yEnd)))
        }
    }

    // MARK: - 前照灯扇形光锥

    /// 光从车头射出、在地面铺开成一片近窄远宽的扇形渐变区（用户手稿 2026-12-21）。
    /// `intensity` 仅做 0.72 ↔ 1.0 的轻微过渡，ACC 两个相位都不为 0。
    ///
    /// 手稿要求：**「光斑，渐变效果，地上最亮，越靠近车，亮度越低」**。
    /// 所以纵向能量是「车头前缘低 → 前方地面最亮 → 远端渐隐到 0」的三段分布，
    /// 而不是一个均匀亮块，更不是两个分离的亮点。
    ///
    /// 「高级感」= 物理正确 + 极度克制：
    /// 1. **透视一致**：扇形两侧是单点透视的直线，与四条车道线共用同一灭点方向，
    ///    近端约车宽 0.34、远端约中间车道半宽，光自然铺满本车道而不越线；
    /// 2. **有因果**：光从车头边缘出发（车图压住起点），向前扩散、向前衰减，
    ///    不是凭空悬浮在路面上的椭圆贴纸；
    /// 3. **无硬边**：两层 blur（外晕 9 / 主体 4.5）+ 远端归零渐变 + 横向中心提亮，
    ///    边界像真实光型一样化开，中间亮、两侧柔；
    /// 4. **色温克制**：统一冷白偏蓝，不用纯白刺眼、不借彩虹色，照在彩虹路上是"提亮"而非"染色"；
    /// 5. **不动**：无呼吸、无闪烁、无粒子，车灯常亮即常亮。
    private static func drawHeadlightBeam(_ ctx: inout GraphicsContext,
                                         cx: CGFloat, carW: CGFloat, carH: CGFloat,
                                         noseY: CGFloat, intensity: CGFloat) {
        let yNear = noseY - carH * 0.02      // 车头前缘（光锥起点）
        let yFar  = noseY - carH * 0.66      // 光锥远端（渐隐边界）
        let halfNear = carW * 0.34
        let halfFar  = carW * 0.86

        // 近窄远宽的扇形：单点透视直线，两侧与车道线同向张开
        var beam = Path()
        beam.move(to: CGPoint(x: cx - halfNear, y: yNear))
        beam.addLine(to: CGPoint(x: cx - halfFar, y: yFar))
        beam.addLine(to: CGPoint(x: cx + halfFar, y: yFar))
        beam.addLine(to: CGPoint(x: cx + halfNear, y: yNear))
        beam.closeSubpath()

        // 纵向能量：0=贴车头（低）→ 0.34=前方地面（最亮）→ 1=远端（归零）
        let grad = Gradient(stops: [
            .init(color: Color(hex: 0xE8F4FF).opacity(0.10), location: 0),
            .init(color: Color(hex: 0xE8F4FF).opacity(0.42), location: 0.16),
            .init(color: Color.white.opacity(0.74), location: 0.34),
            .init(color: Color(hex: 0xDCEEFF).opacity(0.32), location: 0.62),
            .init(color: Color(hex: 0xBBD8FF).opacity(0), location: 1)
        ])
        // 外层：更大更淡的照度晕，让扇形与暗路面自然衔接
        ctx.drawLayer { l in
            l.opacity = 0.38 * intensity
            l.addFilter(.blur(radius: 9))
            l.fill(beam, with: .linearGradient(grad,
                                               startPoint: CGPoint(x: 0, y: yNear),
                                               endPoint: CGPoint(x: 0, y: yFar)))
        }

        // 主体：柔边 + 横向中心提亮（中间亮、两侧柔）
        ctx.drawLayer { l in
            l.opacity = 0.84 * intensity
            l.addFilter(.blur(radius: 4.5))
            l.fill(beam, with: .linearGradient(grad,
                                               startPoint: CGPoint(x: 0, y: yNear),
                                               endPoint: CGPoint(x: 0, y: yFar)))
            l.blendMode = .sourceAtop
            l.fill(Path(CGRect(x: cx - halfFar, y: yFar, width: halfFar * 2, height: yNear - yFar)),
                   with: .linearGradient(
                    Gradient(stops: [
                        .init(color: Color.white.opacity(0), location: 0),
                        .init(color: Color.white.opacity(0.13), location: 0.5),
                        .init(color: Color.white.opacity(0), location: 1)
                    ]),
                    startPoint: CGPoint(x: cx - halfFar, y: 0),
                    endPoint: CGPoint(x: cx + halfFar, y: 0)))
        }
    }

    // MARK: - 全画面空中特效

    /// 气球 / 小星 / 雪花 / 棉花糖云 / 流星 / 花瓣六类，全部矢量绘制。
    /// 「高级感」五条克制规则：不抢主体（亮度上限约 0.5，只用香槟金 / 酒红 / 冷白 /
    /// 淡粉金，与卡片棕金主题同色温）；全画面分层铺开（含中间道路上空）；
    /// 不同步（每物体独立种子与速度）；慢（0.008~0.032 /s，无闪烁爆闪）；
    /// 两相位连续（ACC 关闭 3s 只收一档亮度，设置页开关关闭时整组不绘制、无残影）。
    private static func drawSkyEffects(_ ctx: inout GraphicsContext,
                                       w: CGFloat, h: CGFloat,
                                       t: TimeInterval, on: Bool, active: Bool,
                                       showSky: Bool) {
        let global: CGFloat = on ? (active ? 1.0 : 0.82) : 0.62
        let xMargin = w * 0.018

        /// 空中特效：u∈[0,1] 映射到**整个画布宽度**，包含中间彩虹路上空。
        func sceneX(_ u: CGFloat) -> CGFloat {
            xMargin + (0.04 + 0.92 * min(max(u, 0), 1)) * (w - 2 * xMargin)
        }
        /// 分层 u：同类粒子按序号均匀铺开，再叠一点确定性抖动，避免聚成一团。
        func spreadU(_ i: Int, _ count: Int, _ salt: Double) -> CGFloat {
            (CGFloat(i) + 0.15 + 0.70 * CGFloat(noise(i, salt))) / CGFloat(count)
        }
        /// 只在画面最左右边缘略微收淡，中心不做任何衰减。
        func edgeFade(_ u: CGFloat) -> CGFloat { 1.0 - 0.12 * abs(u - 0.5) * 2 }

        if showSky {
            // ④ 棉花糖云：3 朵半透明软云在上半空横向漂移，经过处路面被柔光遮住一点
            //    云是"空气层"，必须画在气球/星/雪之前，亮度压到 0.075，不抢彩虹主体。
            for i in 0..<3 {
                let s = Double(i) * 9.7 + 3.2
                let speed = 0.010 + 0.006 * noise(i, 4.6 + s)
                let p = frac(noise(i, 7.1 + s) + t * speed)
                let x = w * (p * 1.5 - 0.25)
                let y = h * (0.045 + 0.075 * CGFloat(i) + 0.02 * CGFloat(noise(i, 9.2 + s)))
                let cw = w * (0.18 + 0.09 * CGFloat(noise(i, 11.4 + s)))
                let ch = cw * 0.30
                let op = 0.075 * CGFloat(sin(Double.pi * p)) * global
                ctx.drawLayer { l in
                    l.addFilter(.blur(radius: ch * 0.45))
                    l.fill(Path(ellipseIn: CGRect(x: x - cw * 0.5, y: y - ch * 0.35,
                                                  width: cw, height: ch)),
                           with: .color(Color(hex: 0xE8F1FF).opacity(op)))
                    l.fill(Path(ellipseIn: CGRect(x: x - cw * 0.22, y: y - ch * 0.75,
                                                  width: cw * 0.62, height: ch)),
                           with: .color(Color(hex: 0xE8F1FF).opacity(op * 0.85)))
                }
            }

            // ⑤ 流星：约 19 秒一次，1.6 秒斜掠左上→右下；细长尾迹 + 头部亮点，
            //    两端淡入淡出，不爆闪。周期远大于 63 秒循环的单个相位，不与切换撞车。
            let meteorPeriod = 19.0
            let mp = frac(t / meteorPeriod + 0.37)
            if mp < 0.085 {
                let q = CGFloat(mp / 0.085)
                let hx = w * (0.10 + 0.78 * q)
                let hy = h * (0.04 + 0.30 * q)
                let len = w * 0.13
                let tailStart = CGPoint(x: hx - len, y: hy - len * 0.38)
                let fade = CGFloat(sin(Double.pi * Double(q))) * 0.55 * global
                var line = Path()
                line.move(to: tailStart)
                line.addLine(to: CGPoint(x: hx, y: hy))
                ctx.drawLayer { l in
                    l.addFilter(.blur(radius: 1.4))
                    l.stroke(line, with: .linearGradient(
                        Gradient(stops: [
                            .init(color: Color.white.opacity(0), location: 0),
                            .init(color: Color(hex: 0xE8F4FF).opacity(fade), location: 1)
                        ]),
                        startPoint: tailStart, endPoint: CGPoint(x: hx, y: hy)), lineWidth: 1.3)
                }
                ctx.fill(Path(ellipseIn: CGRect(x: hx - 1.4, y: hy - 1.4, width: 2.8, height: 2.8)),
                         with: .color(Color.white.opacity(fade * 0.9)))
            }
        }

        for side in [CGFloat(-1), 1] {
            let sd: Double = side < 0 ? 0 : 13.7

            if showSky {
                // ① 气球：上升 + 轻微摆动 + 细线，两端淡入淡出；全画面分层铺开
                for i in 0..<3 {
                    let s = sd + Double(i) * 3.1
                    let u = spreadU(i, 3, 1.3 + s)
                    let speed = 0.018 + 0.011 * noise(i, 2.9 + s)
                    let p = frac(noise(i, 5.7 + s) + t * speed)
                    let y = h * (1.08 - 1.28 * CGFloat(p))
                    let sway = CGFloat(sin(t * 0.55 + s)) * w * 0.006
                    let x = sceneX(u) + sway
                    let fade = CGFloat(sin(Double.pi * p)) * edgeFade(u)
                    let r = w * (0.010 + 0.004 * CGFloat(noise(i, 8.1 + s)))
                    let op = (0.34 + 0.14 * CGFloat(noise(i, 9.3 + s))) * fade * global
                    let tint: UInt32 = noise(i, 11.2 + s) > 0.5 ? 0xE8C88A : 0xB85A50
                    ctx.fill(Path(ellipseIn: CGRect(x: x - r * 0.82, y: y - r,
                                                    width: r * 1.64, height: r * 2.1)),
                             with: .color(Color(hex: tint).opacity(op)))
                    ctx.fill(Path(ellipseIn: CGRect(x: x - r * 0.48, y: y - r * 0.66,
                                                    width: r * 0.24, height: r * 0.62)),
                             with: .color(Color.white.opacity(op * 0.55)))
                    var line = Path()
                    line.move(to: CGPoint(x: x, y: y + r * 1.1))
                    line.addLine(to: CGPoint(x: x + sway * 0.5, y: y + r * 2.5))
                    ctx.stroke(line, with: .color(Color(hex: 0xE8DCC4).opacity(op * 0.55)), lineWidth: 0.6)
                }

                // ② 四芒小星：极缓慢漂移 + 极缓慢明暗（不是闪烁）
                for i in 0..<4 {
                    let s = sd + 20.1 + Double(i) * 2.7
                    let u = spreadU(i, 4, 3.3 + s)
                    let p = frac(noise(i, 6.1 + s) + t * (0.008 + 0.010 * noise(i, 7.7 + s)))
                    let y = h * (0.04 + 0.74 * CGFloat(p))
                    let x = sceneX(u) + CGFloat(sin(t * 0.40 + s)) * w * 0.004
                    let r = w * (0.0045 + 0.0035 * CGFloat(noise(i, 10.3 + s)))
                    let breathe = 0.72 + 0.28 * CGFloat(sin(t * 0.9 + s))
                    let op = 0.42 * CGFloat(sin(Double.pi * p)) * breathe * edgeFade(u) * global
                    ctx.fill(starPath(cx: x, cy: y, r: r),
                             with: .color(Color(hex: 0xF3E2BC).opacity(op)))
                }

                // ③ 小雪花：六角简笔，缓慢下落 + 横向摆动
                for i in 0..<4 {
                    let s = sd + 41.5 + Double(i) * 2.2
                    let u = spreadU(i, 4, 2.2 + s)
                    let p = frac(noise(i, 4.4 + s) + t * (0.018 + 0.014 * noise(i, 8.8 + s)))
                    let y = h * (-0.08 + 1.22 * CGFloat(p))
                    let x = sceneX(u) + CGFloat(sin(t * 0.62 + s)) * w * 0.005
                    let r = w * (0.0032 + 0.0026 * CGFloat(noise(i, 12.1 + s)))
                    let op = 0.40 * CGFloat(sin(Double.pi * p)) * edgeFade(u) * global
                    ctx.stroke(snowPath(cx: x, cy: y, r: r),
                               with: .color(Color(hex: 0xCBE4FF).opacity(op)), lineWidth: 0.7)
                }

                // ⑥ 飘落花瓣：粉金双色，缓慢下落 + 打旋；比雪花暖，和冷白雪形成层次。
                //    形状用两条贝塞尔收出尖端，宽窄随相位变化 = 翻转感，不做整图旋转。
                for i in 0..<3 {
                    let s = sd + 61.3 + Double(i) * 2.9
                    let u = spreadU(i, 3, 5.1 + s)
                    let speed = 0.012 + 0.008 * noise(i, 7.3 + s)
                    let p = frac(noise(i, 9.6 + s) + t * speed)
                    let y = h * (-0.06 + 1.18 * CGFloat(p))
                    let x = sceneX(u) + CGFloat(sin(t * 0.52 + s)) * w * 0.010
                    let r = w * (0.0050 + 0.0022 * CGFloat(noise(i, 11.8 + s)))
                    let fade = CGFloat(sin(Double.pi * p)) * edgeFade(u) * global
                    let tint: UInt32 = noise(i, 13.7 + s) > 0.5 ? 0xE8B0A0 : 0xF0CE9A
                    let squash = 0.45 + 0.55 * abs(CGFloat(sin(t * 0.8 + s)))
                    var petal = Path()
                    petal.move(to: CGPoint(x: x, y: y - r))
                    petal.addCurve(to: CGPoint(x: x, y: y + r),
                                   control1: CGPoint(x: x + r * squash, y: y - r * 0.35),
                                   control2: CGPoint(x: x + r * squash, y: y + r * 0.35))
                    petal.addCurve(to: CGPoint(x: x, y: y - r),
                                   control1: CGPoint(x: x - r * squash, y: y + r * 0.35),
                                   control2: CGPoint(x: x - r * squash, y: y - r * 0.35))
                    ctx.fill(petal, with: .color(Color(hex: tint).opacity(0.38 * fade)))
                }
            }
        }
    }

    /// 确定性伪随机（同一物体每帧值不变，跨物体不重复）。
    private static func noise(_ i: Int, _ salt: Double) -> Double {
        frac(sin(Double(i) * 12.9898 + salt * 78.233 + 1.37) * 43758.5453)
    }

    /// 四芒星矢量笔画：外 4 点 / 内 4 点，比实心圆点更像"星"而不像噪点。
    private static func starPath(cx: CGFloat, cy: CGFloat, r: CGFloat) -> Path {
        var p = Path()
        for k in 0..<8 {
            let a = Double(k) * Double.pi / 4 - Double.pi / 2
            let rr = r * (k % 2 == 0 ? 1.0 : 0.30)
            let pt = CGPoint(x: cx + CGFloat(cos(a)) * rr, y: cy + CGFloat(sin(a)) * rr)
            if k == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        p.closeSubpath()
        return p
    }

    /// 六角雪花：三条交叉细线，笔画极轻。
    private static func snowPath(cx: CGFloat, cy: CGFloat, r: CGFloat) -> Path {
        var p = Path()
        for k in 0..<3 {
            let a = Double(k) * Double.pi / 3
            let dx = CGFloat(cos(a)) * r, dy = CGFloat(sin(a)) * r
            p.move(to: CGPoint(x: cx - dx, y: cy - dy))
            p.addLine(to: CGPoint(x: cx + dx, y: cy + dy))
        }
        return p
    }
}
