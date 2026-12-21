import SwiftUI
import Foundation

// MARK: - ACC 示意动画（正方形主题色卡片 + FSD 彩虹路 · 弯曲三车道，与左侧媒体卡左右对称）

/// 右侧 ACC 示意动画（参照 Tesla FSD 彩虹路，用户提供的帕萨特 PHEV 俯视图作本车）：
/// - 正方形卡片（与左侧媒体卡同尺寸），居于「圆盘—右边界」正中；
/// - 不显示任何 ACC 状态文字，状态只由点亮/流动表达；
/// - 四条细白线（外侧边线 + 内侧中间车道边线）的相对位置按用户手绘稿，且全部为**单点透视直线**：灭点在画布正上方 0.70h 的中线上，外侧两条从顶部 ±0.25w 起、约 70% 高度处抵达左右边缘；内侧两条从顶部 ±0.091w 起张到底部 ±0.221w，包住本车；
/// - **仅中间车道显示彩虹路**（严格裁剪在中间车道内，向近处流动），两侧车道保持暗色；
/// - 本车图片位于中间车道底部（Assets: CarTop），车底彩色反光随彩虹流动变色、车头前照光呼吸；
/// - **装饰循环（2026-12-21 用户定稿）**：63 秒一轮，先「ACC 关闭效果」3 秒，
///   再「ACC 开启效果 / 动态彩虹路」60 秒，无限循环。不接真实 ACC 状态、不做状态文字。
/// - **路侧圣诞（2026-12-21 第六轮）**：10 棵 3D 圣诞树种在中间道路的两条白色车道线上，
///   每侧 5 棵按单点透视远小近大；用户指定只用那棵金棕树（去木底座 / 拉高 / 透明底）；
///   每棵都有与场景一致的环境光影：朝外的三层软投影、树根接触影、树灯落地暖金光斑、
///   彩虹路洒在树内侧的彩色环境光；气球 / 小星 / 雪花铺满整个画面，由设置页独立开关控制。
/// - 关闭效果：静态暗色 3 车道与小车（不点亮彩虹、不流动、无粒子、无车底彩色反光）；
/// - 开启效果：彩虹全亮并向近处流动，车底反光随彩虹变色；
/// - **前照灯扇形光锥常亮**：现实里关 ACC 不等于关大灯。光从车头射出在地面铺开成
///   一片近窄远宽的扇形渐变区（不是两个亮点），两个相位都存在，关闭相位只收一档亮度。
/// - 不画车道居中或方向盘（本车只有 ACC、没有 LCC）。
///
/// 循环相位以 `timeIntervalSinceReferenceDate` 为准，跨帧连续、不跳相位；
/// 状态只控制亮度，彩虹流动相位 `rbPhase` 独立恒定，所以切换瞬间不会闪一下。
struct AccRoadView: View {
    let palette: DialPalette
    /// 两个开关写在设置页，用 @AppStorage 与设置页共享同一份 UserDefaults，切页即时生效。
    @AppStorage("accShowChristmasTrees") private var showTrees = true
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
                        Self.draw(&ctx, size: size, acc: display, t: t,
                                  showTrees: showTrees, showSky: showSky)
                    }
                }
                .padding(pad)

                // 10 棵 3D 圣诞树：中轴压在中间道路的两条白色车道线上（每侧 5 棵、远小近大）。
                // 纯黑底素材用 .screen 融合进暗场；每秒刷一次只为跟随 63s 相位收亮度，
                // 不进 .animation 每帧重建，避免 10 张图拖慢真机帧率。
                if showTrees {
                    TimelineView(.periodic(from: .now, by: 1.0)) { tl in
                        let display = Self.displayState(at: tl.date.timeIntervalSinceReferenceDate)
                        treeRow(canvasW: canvasW, canvasH: canvasH, pad: pad,
                                dim: display == .off ? 0.80 : 1.0)
                    }
                }

                // 树身吃到的彩虹环境光：叠在树之上，只染朝路一侧的边缘，
                // 每帧跟随彩虹相位连续变化（只画 10 个渐变，开销很低）
                if showTrees {
                    TimelineView(.animation) { tl in
                        let t = tl.date.timeIntervalSinceReferenceDate
                        Canvas { ctx, size in
                            Self.drawTreeTint(&ctx, size: size, t: t,
                                              on: Self.displayState(at: t) != .off)
                        }
                    }
                    .padding(pad)
                }

                // 树上「亮晶晶」：叠在树层之上的一层小星芒，缓慢明暗、不爆闪
                if showTrees {
                    TimelineView(.animation) { tl in
                        let t = tl.date.timeIntervalSinceReferenceDate
                        Canvas { ctx, size in
                            Self.drawSparkles(&ctx, size: size, t: t,
                                              on: Self.displayState(at: t) != .off)
                        }
                    }
                    .padding(pad)
                }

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
                             showTrees: Bool, showSky: Bool) {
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

        // 8) 路侧圣诞装扮 + 全画面空中特效（两个开关独立控制各自整组绘制）
        drawChristmasSides(&ctx, w: w, h: h, cx: cx, t: t,
                           on: on, active: active, rainbowHalf: rainbowHalf,
                           showTrees: showTrees, showSky: showSky)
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

    // MARK: - 路侧圣诞装扮（白线上的 3D 树列 + 两侧天空粒子）

    /// 「高级感」不是把参考图的彩球礼物一股脑堆上去，而是八条克制规则：
    /// 1. **不抢主体**：彩虹路仍是唯一高亮主体；空中粒子亮度上限约 0.5，
    ///    只用香槟金 / 酒红 / 冷白，与卡片棕金主题同色温；
    /// 2. **透视一致**：10 棵树的中轴严格落在 `innerHalf(y)` 的两条白色车道线上，
    ///    与四条车道线共用同一灭点，远小近大、远端淡近端实、近处间距更大；
    ///    尺度在上一版基础上**等比放大 150%**，宽度压缩比保持不变；
    /// 3. **真 3D 素材 + 环境光影**：唯一素材是用户指定的金棕树（去木底座 / 拉高 / 真透明 RGBA），
    ///    保留金属星/缎带蝴蝶结/Merry Christmas 字/彩球/松果/灯串；树身不透明地盖住其下白线。
    ///    「不假」靠光而不是靠贴图：场景有两光源（彩虹路在树内侧、车灯在画面下方），
    ///    所以树影投向外侧兼上方（三层软影 + 接触影），树灯在地面投暖金光斑，
    ///    彩虹路按同一相位给树内侧染彩色环境光；星/雪/气球仍是矢量笔画，不与 3D 树抢质感；
    /// 4. **统一素材**：用户指定只用那一棵金棕树，10 棵同款，靠透视尺度与光影视差避免重复感；
    /// 5. **全画面分布**：气球 / 星 / 雪按分层 u 均匀铺满整个画布宽度（含中间道路上空），
    ///    不再局限于道路两侧；
    /// 6. **不同步**：每个物体独立种子与速度，气球上升 / 星漂移 / 雪下落；
    /// 7. **慢**：速度 0.008~0.032 /s，树上亮晶晶以 0.9 rad/s 缓慢明暗，无闪烁爆闪；
    /// 8. **两相位连续 / 开关无残影**：ACC 关闭 3s 时装饰不消失，只整体收一档亮度；
    ///    树与空中特效各自独立开关，关闭时整组不绘制。
    private static func drawChristmasSides(_ ctx: inout GraphicsContext,
                                           w: CGFloat, h: CGFloat, cx: CGFloat,
                                           t: TimeInterval, on: Bool, active: Bool,
                                           rainbowHalf: (CGFloat) -> CGFloat,
                                           showTrees: Bool, showSky: Bool) {
        let global: CGFloat = on ? (active ? 1.0 : 0.82) : 0.62
        let xMargin = w * 0.018

        /// 路侧灯串专用：侧带内边界到中轴的距离，彩虹路边界外再留 0.06w。
        func guardHalf(_ y: CGFloat) -> CGFloat {
            rainbowHalf(min(max(y, 0), h)) + w * 0.06
        }
        func bandWidth(_ y: CGFloat) -> CGFloat { max(cx - guardHalf(y) - xMargin, 0) }
        /// 灯串沿侧带排布，u=1 最靠近道路（仍在隔离带之外）。
        func bandX(_ y: CGFloat, u: CGFloat, side: CGFloat) -> CGFloat {
            let lx = xMargin + (0.08 + 0.84 * min(max(u, 0), 1)) * bandWidth(y)
            return side < 0 ? lx : w - lx
        }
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

        // 树的环境光影：这是「树长在路上」而不是「贴纸浮在路上」的关键。
        // 场景里有两类光源，阴影和染色必须跟它们一致：
        //   ① 彩虹路 = 树内侧的彩色面光源 → 阴影投向外侧，树内侧吃到彩色环境光；
        //   ② 车灯 = 画面下方的冷白锥形光 → 阴影同时向上拖远。
        // 三层软影（漫射半影 / 轮廓投影 / 接触影）+ 树灯落地光斑 + 地面彩色溢光。
        if showTrees {
            for s in treeSlots(w: w, h: h) {
                let side: CGFloat = s.x < cx ? -1 : 1
                let reach = s.height * 0.34

                // ① 远半影：最大最淡，模拟发光路面的漫射光被树挡住
                ctx.drawLayer { l in
                    l.addFilter(.blur(radius: max(2.5, s.width * 0.11)))
                    l.fill(Path(ellipseIn: CGRect(x: s.x + side * reach * 0.42 - s.width * 0.52,
                                                  y: s.baseY - s.height * 0.22 - reach * 0.52,
                                                  width: s.width * 1.04, height: reach)),
                           with: .color(Color(hex: 0x02050C).opacity(0.32 * s.alpha * global)))
                }
                // ② 方向影：沿「外侧 + 上方」拖出锥形轮廓
                ctx.drawLayer { l in
                    l.addFilter(.blur(radius: max(1.4, s.width * 0.05)))
                    l.fill(Path(ellipseIn: CGRect(x: s.x + side * reach * 0.20 - s.width * 0.38,
                                                  y: s.baseY - s.height * 0.08 - reach * 0.30,
                                                  width: s.width * 0.76, height: reach * 0.60)),
                           with: .color(Color(hex: 0x030711).opacity(0.44 * s.alpha * global)))
                }
                // ③ 接触影：树根一小块浓影，让树真正「扎」在路面上
                ctx.drawLayer { l in
                    l.addFilter(.blur(radius: max(0.9, s.width * 0.022)))
                    l.fill(Path(ellipseIn: CGRect(x: s.x + side * reach * 0.05 - s.width * 0.22,
                                                  y: s.baseY - s.height * 0.040,
                                                  width: s.width * 0.44, height: s.height * 0.056)),
                           with: .color(Color.black.opacity(0.66 * s.alpha * global)))
                }
                // ④ 树灯落地光斑：暖金径向渐变，自发光用 screen 叠加
                ctx.drawLayer { l in
                    l.blendMode = .screen
                    let glow = Gradient(stops: [
                        .init(color: Color(hex: 0xFFD08A).opacity(0.26 * s.alpha * global), location: 0),
                        .init(color: Color(hex: 0xFFB45E).opacity(0.09 * s.alpha * global), location: 0.45),
                        .init(color: Color.clear, location: 1)
                    ])
                    l.fill(Path(ellipseIn: CGRect(x: s.x - s.width * 0.72,
                                                  y: s.baseY - s.height * 0.20,
                                                  width: s.width * 1.44, height: s.height * 0.34)),
                           with: .radialGradient(glow, center: CGPoint(x: s.x, y: s.baseY - s.height * 0.035),
                                                 startRadius: 0, endRadius: s.width * 0.72))
                }
                // ⑤ 彩虹路的环境色洒在树内侧附近的地面（与彩虹同一相位，流动时同步）
                if on {
                    ctx.drawLayer { l in
                        l.blendMode = .screen
                        let env = rainbowColor(Double(s.baseY / h) * (1.0 / 0.74) - frac(t * 0.22))
                        let g = Gradient(stops: [
                            .init(color: env.opacity(0.16 * s.alpha * global), location: 0),
                            .init(color: Color.clear, location: 1)
                        ])
                        let ex = s.x - side * s.width * 0.34
                        l.fill(Path(ellipseIn: CGRect(x: ex - s.width * 0.55,
                                                      y: s.baseY - s.height * 0.55,
                                                      width: s.width * 1.10, height: s.height * 0.95)),
                               with: .radialGradient(g, center: CGPoint(x: ex, y: s.baseY - s.height * 0.22),
                                                     startRadius: 0, endRadius: s.width * 0.55))
                    }
                }
            }
        }

        for side in [CGFloat(-1), 1] {
            let sd: Double = side < 0 ? 0 : 13.7

            // ① 路侧灯串：沿透视方向的一列暖金小点，不连线（连线会变成廉价灯带）
            if showTrees {
                for k in 0..<10 {
                    let y = h * (0.09 + 0.076 * CGFloat(k))
                    let x = bandX(y, u: 0.95, side: side)
                    let r = w * (0.0018 + 0.0011 * CGFloat(k) / 9)
                    let a = (0.13 + 0.19 * CGFloat(k) / 9) * global
                    ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                             with: .color(Color(hex: 0xFFD8A2).opacity(a)))
                }
            }

            // ② 10 棵 3D 树由 SwiftUI 树层绘制（见 treeRow），此处不重复画矢量树。

            if showSky {
                // ③ 气球：上升 + 轻微摆动 + 细线，两端淡入淡出；全画面分层铺开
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

                // ④ 四芒小星：极缓慢漂移 + 极缓慢明暗（不是闪烁）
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

                // ⑤ 小雪花：六角简笔，缓慢下落 + 横向摆动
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
            }
        }
    }

    /// 树身环境染色：彩虹路是紧挨着树的彩色面光源，树朝路一侧的边缘必须吃到它的颜色，
    /// 否则树就是「自己的一套光照」，一眼假。与地面溢光层配合才构成完整的环境光闭环。
    /// 只画每棵树一个径向渐变，不重绘树素材，帧率开销很低。
    private static func drawTreeTint(_ ctx: inout GraphicsContext, size: CGSize,
                                     t: TimeInterval, on: Bool) {
        guard on else { return }
        let w = size.width, h = size.height
        let cx = w * 0.5
        for s in treeSlots(w: w, h: h) {
            let side: CGFloat = s.x < cx ? -1 : 1
            let env = rainbowColor(Double(s.baseY / h) * (1.0 / 0.74) - frac(t * 0.22))
            let ex = s.x - side * s.width * 0.30
            ctx.drawLayer { l in
                l.blendMode = .screen
                let g = Gradient(stops: [
                    .init(color: env.opacity(0.22 * s.alpha), location: 0),
                    .init(color: Color.clear, location: 1)
                ])
                l.fill(Path(ellipseIn: CGRect(x: ex - s.width * 0.46,
                                              y: s.baseY - s.height * 0.94,
                                              width: s.width * 0.92, height: s.height * 0.92)),
                       with: .radialGradient(g, center: CGPoint(x: ex, y: s.baseY - s.height * 0.46),
                                             startRadius: 0, endRadius: s.width * 0.46))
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

    // MARK: - 10 棵 3D 树：槽位 / 素材层 / 亮晶晶

    private struct TreeSlot {
        let index: Int
        let asset: String
        let x: CGFloat          // Canvas 内坐标，树中轴（正落在白色车道线上）
        let baseY: CGFloat      // Canvas 内坐标，树根
        let height: CGFloat
        let width: CGFloat
        let alpha: CGFloat      // 远近景深：远处淡、近处实
    }

    /// 每侧 5 棵、共 10 棵，树的中轴严格落在 `innerHalf(y)` 的两条白色车道线上。
    /// y 用 1.6 次幂排布 → 远处密、近处疏，符合单点透视下等间距物体的投影规律；
    /// 树高按同一透视系数 k 放大，与四条车道线共用灭点方向。
    ///
    /// 尺度按实车截图两轮定标：先整体等比缩到 70% 并把宽度压到 80%（形状更修长），
    /// 再按用户要求整体**等比放大 150%**（高、宽同乘 1.50，形状不变）。
    private static func treeSlots(w: CGFloat, h: CGFloat) -> [TreeSlot] {
        let cx = w * 0.5
        let ratio: CGFloat = 480.0 / 658.0
        let uniformScale: CGFloat = 1.05      // 0.70 × 1.50（等比放大，宽高同步）
        let widthSqueeze: CGFloat = 0.80      // 保持上一轮的修长比例
        var out: [TreeSlot] = []
        for side in [CGFloat(-1), 1] {
            for i in 0..<5 {
                let f = CGFloat(pow(Double(i) / 4.0, 1.6))
                let y = h * (0.13 + 0.73 * f)
                let k = (y + 0.70 * h) / (0.70 * h)
                let th = h * 0.115 * CGFloat(pow(Double(k), 0.90)) * uniformScale
                let tw = th * ratio * widthSqueeze
                let whiteLine = w * 0.091 * k        // innerHalf(y)：白色车道线
                // 树的中轴（而非树冠内缘）正落在白线上，左右镜像严格对称。
                let x = cx + side * whiteLine
                let idx = out.count
                // 用户指定：只用这一棵金棕树，10 棵完全同款，不再从 5 种里随机取。
                let alpha: CGFloat = 0.60 + 0.40 * CGFloat(i) / 4
                out.append(TreeSlot(index: idx, asset: "Tree01",
                                    x: x, baseY: y, height: th, width: tw, alpha: alpha))
            }
        }
        return out
    }

    /// 树素材层：真透明 RGBA + 默认混合，树身不透明地盖住其下的白色车道线；
    /// 接地阴影与光斑已交给场景 Canvas 的环境光层，这里只负责树本身。
    /// 远处树更淡（空气透视），近处树更实；静态合成，不随 .animation 每帧重绘。
    private func treeRow(canvasW: CGFloat, canvasH: CGFloat, pad: CGFloat, dim: CGFloat) -> some View {
        let slots = Self.treeSlots(w: canvasW, h: canvasH)
        return ZStack(alignment: .topLeading) {
            ForEach(slots.indices, id: \.self) { idx in
                let s = slots[idx]
                Image(s.asset)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: s.width, height: s.height)
                    .position(x: s.x, y: s.baseY - s.height / 2)
                    .opacity(max(0.78, s.alpha * dim))
            }
        }
        .frame(width: canvasW, height: canvasH)
        .offset(x: pad, y: pad)
    }

    /// 树上「亮晶晶」：每棵 3 枚四芒小星芒 + 中心亮点，位置由种子确定，
    /// 明暗以 0.9 rad/s 缓慢起伏；叠在树素材之上，才有"装饰在发光"的错觉。
    private static func drawSparkles(_ ctx: inout GraphicsContext, size: CGSize,
                                    t: TimeInterval, on: Bool) {
        let global: CGFloat = on ? 1.0 : 0.72
        for s in treeSlots(w: size.width, h: size.height) {
            for j in 0..<3 {
                let seed = Double(s.index) * 4.1 + Double(j) * 1.7
                let u = noise(j, seed + 1.3), v = noise(j, seed + 3.9)
                let px = s.x + (CGFloat(u) * 2 - 1) * s.width * 0.30
                let py = s.baseY - s.height * (0.20 + 0.66 * CGFloat(v))
                let r = s.height * (0.016 + 0.014 * CGFloat(noise(j, seed + 7.1)))
                let twinkle = 0.55 + 0.45 * CGFloat(sin(t * 0.9 + seed))
                let op = 0.62 * twinkle * s.alpha * global
                ctx.fill(starPath(cx: px, cy: py, r: r),
                         with: .color(Color(hex: 0xFFE9B8).opacity(op)))
                ctx.fill(Path(ellipseIn: CGRect(x: px - r * 0.16, y: py - r * 0.16,
                                                width: r * 0.32, height: r * 0.32)),
                         with: .color(Color.white.opacity(op * 0.8)))
            }
        }
    }
}
