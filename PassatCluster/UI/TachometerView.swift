import SwiftUI

/// 转速表 + 中央圆盘（车速 / 挡位），配色由 `DialPalette` 决定（每日随机）。
///
/// 质感分层（由下到上）：
/// 主题光晕 → 表盘底 5 档径向渐变 → CD 同心细纹 → 底部环境反光 → 边缘内阴影 → 顶部玻璃反射 →
/// 48 段 conic 拉丝金属表圈（外亮线 / 内暗线）→ 主题内细环 → 刻度轨 → 红区（辉光 + 渐变带）→
/// 微 / 中 / 主三级刻度 → 带投影的数字 → 剑形发光刀锋指针（左亮右暗双面 + 玻璃亮边 + 白热灯芯 + 针尖光点 + 世界坐标落影）→
/// 金属环中央盘（速度弧 + 盘面渐变 + 高光 + 内阴影 + 渐变数字 + 挡位胶囊）
struct TachometerView: View {
    let rpm: Double?
    let speed: Int?
    let gear: String?
    /// 自动驻车（Auto Hold）激活：点亮圆盘内速度上方的 (A) 指示灯
    let autoHold: Bool
    let palette: DialPalette

    private let maxRpm: Double = 8000
    private let redline: Double = 6000
    private let startAngle: Double = 135
    private let sweep: Double = 270

    private var needleAngle: Double {
        let v = min(max((rpm ?? 0) / maxRpm, 0), 1)
        return startAngle + sweep * v
    }

    /// 内圈弧与指针同源：fraction = rpm / maxRpm，端点始终落在指针上（不再按时速绘制）
    private var rpmFraction: Double {
        min(max((rpm ?? 0) / maxRpm, 0), 1)
    }

    var body: some View {
        GeometryReader { geo in
            let s = min(geo.size.width, geo.size.height)
            ZStack {
                // 主题光晕：让表盘从黑底里浮出来
                Circle()
                    .fill(RadialGradient(
                        stops: [
                            .init(color: palette.halo.opacity(0.34), location: 0.0),
                            .init(color: palette.halo.opacity(0.14), location: 0.36),
                            .init(color: palette.halo.opacity(0.0), location: 0.68)
                        ],
                        center: .center, startRadius: s * 0.28, endRadius: s * 0.62))
                    .frame(width: s * 1.20, height: s * 1.20)
                    .blur(radius: s * 0.018)

                // 表圈底座 + 外投影：让金属圈从表盘上“凸”起来（3D 阴影）
                Circle()
                    .fill(Color.black)
                    .frame(width: s * 1.009, height: s * 1.009)
                    .shadow(color: .black.opacity(0.85), radius: s * 0.038, y: s * 0.030)
                    .shadow(color: .black.opacity(0.70), radius: s * 0.008, y: s * 0.006)

                DialBackplate(palette: palette, redline: redline, maxRpm: maxRpm,
                              startAngle: startAngle, sweep: sweep, rpm: rpm)
                    .frame(width: s, height: s)

                NeedleView(palette: palette, angle: needleAngle, dimmed: rpm == nil)
                    .frame(width: s, height: s)
                    .animation(.spring(response: 0.32, dampingFraction: 0.74), value: needleAngle)

                CenterDisc(palette: palette, speed: speed, gear: gear, fraction: rpmFraction, autoHold: autoHold)
                    .frame(width: s * 0.518, height: s * 0.518)

                // 表盘底部：发光大众标 + 两侧发光横线（官方路径，位置/尺寸与预览一致）
                // 用 ZStack 默认居中 + offsetY 定位，与 CenterDisc 同一坐标系。
                // 旧版用 .position(x: geo.size.width*0.5) 在真机上整体偏左 ~0.088s（截图实测），
                // 原因疑似 position 与外层 GeometryReader 提案尺寸口径不一致；改用居中对齐后
                // x 由 ZStack 中心保证（与已验证居中的 CenterDisc 同源），只剩垂直 offset。
                VWLogoView(palette: palette)
                    .frame(width: s * 0.0952, height: s * 0.0952)          // 0.119s × 80%
                    .offset(y: s * (0.8298 - 0.5))

                VWFlankLine(nearLeading: false, palette: palette)
                    .frame(width: s * 0.1514, height: max(1, s * 0.0032))
                    .offset(x: -s * (0.0476 + 0.0229 + 0.1514 / 2),
                            y: s * (0.8289 - 0.5))
                VWFlankLine(nearLeading: true, palette: palette)
                    .frame(width: s * 0.1514, height: max(1, s * 0.0032))
                    .offset(x: s * (0.0476 + 0.0229 + 0.1514 / 2),
                            y: s * (0.8289 - 0.5))
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }
}

// MARK: - 静态表盘（Canvas）

private struct DialBackplate: View {
    let palette: DialPalette
    let redline: Double
    let maxRpm: Double
    let startAngle: Double
    let sweep: Double
    /// 当前转速：用于把“已扫过”的刻度点亮（nil 时全部不点亮）
    let rpm: Double?

    var body: some View {
        Canvas { ctx, size in
            let s = min(size.width, size.height)
            let c = CGPoint(x: size.width / 2, y: size.height / 2)

            func pt(_ r: Double, _ deg: Double) -> CGPoint {
                let a = deg * .pi / 180
                return CGPoint(x: c.x + CGFloat(cos(a)) * r, y: c.y + CGFloat(sin(a)) * r)
            }
            func angle(forRpm v: Double) -> Double {
                startAngle + sweep * min(max(v / maxRpm, 0), 1)
            }
            func ring(_ r: Double) -> Path {
                Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
            }

            let platePath = ring(s * 0.486)

            // 1) 表盘底：5 档径向渐变（光源略偏上）
            ctx.fill(platePath, with: .radialGradient(
                Gradient(stops: [
                    .init(color: palette.plateCore, location: 0.0),
                    .init(color: palette.plateMid, location: 0.26),
                    .init(color: palette.plateDeep, location: 0.50),
                    .init(color: palette.plateEdge, location: 0.74),
                    .init(color: palette.plateVoid, location: 1.0)
                ]),
                center: CGPoint(x: c.x, y: c.y - s * 0.04),
                startRadius: 0, endRadius: s * 0.49))
            // 2) 圆内细节：CD 纹 → 底部环境反光 → 内阴影 → 顶部玻璃反射
            ctx.drawLayer { layer in
                layer.clip(to: platePath)

                // 2a) 底纹：放射状太阳纹（soleil 拉丝）—— 720 条细线（每 0.5°），
                //     两片受光亮叶与表圈金属高光同向（相对正上方 34.4° / 214.4°），
                //     亮叶处白线更亮、暗叶处黑线更沉，形成随光转动的丝缎感。
                let lobeCenter = (90.0 + 34.4) * Double.pi / 180   // SVG 角度（自 +x 轴顺时针）
                var ray = 0
                while ray < 720 {
                    let deg = Double(ray) * 0.5
                    let th = deg * Double.pi / 180
                    let lobe = pow(0.5 + 0.5 * cos(2 * (th - lobeCenter)), 1.7)
                    let n = sin(Double(ray) * 12.9898) * 43758.5453
                    let rnd = abs(n - floor(n))
                    let bright = ray % 2 == 0
                    let a = bright
                        ? (0.020 + 0.135 * lobe + 0.026 * rnd)
                        : (0.014 + 0.090 * lobe + 0.016 * rnd)
                    var p = Path()
                    p.move(to: pt(s * 0.105, deg))
                    p.addLine(to: pt(s * 0.4615, deg))
                    layer.stroke(p, with: .color(bright ? Color.white.opacity(a) : Color.black.opacity(a)),
                                 style: StrokeStyle(lineWidth: s * 0.0023))
                    ray += 1
                }

                // 2a2) 太阳纹受光扇面：两片亮叶与表圈金属高光同向（相对正上方 34.4° / 214.4°），
                //      让放射纹呈现随光转动的丝缎反光，而不是均匀的条纹。
                layer.fill(platePath, with: .conicGradient(
                    Gradient(stops: [
                        .init(color: .clear, location: 0.0),
                        .init(color: Color.white.opacity(0.055), location: 28.0 / 360.0),
                        .init(color: Color.white.opacity(0.012), location: 64.0 / 360.0),
                        .init(color: .clear, location: 104.0 / 360.0),
                        .init(color: .clear, location: 152.0 / 360.0),
                        .init(color: Color.white.opacity(0.038), location: 206.0 / 360.0),
                        .init(color: Color.white.opacity(0.010), location: 242.0 / 360.0),
                        .init(color: .clear, location: 282.0 / 360.0),
                        .init(color: .clear, location: 1.0)
                    ]),
                    center: c, angle: .degrees(-90)))

                // 底部环境反光（主题色，从底部往上淡出）
                layer.fill(platePath, with: .radialGradient(
                    Gradient(colors: [palette.halo.opacity(0.15), palette.halo.opacity(0)]),
                    center: CGPoint(x: c.x, y: c.y + s * 0.42),
                    startRadius: 0, endRadius: s * 0.40))

                // 内阴影：沿表圈内侧压暗
                layer.fill(platePath, with: .radialGradient(
                    Gradient(stops: [
                        .init(color: .clear, location: 0.0),
                        .init(color: .clear, location: 0.80),
                        .init(color: Color.black.opacity(0.55), location: 1.0)
                    ]),
                    center: c, startRadius: 0, endRadius: s * 0.486))

                // 2b) 烟熏暗角：底纹之上、刻度之下，让表盘边缘“沉”下去
                layer.fill(platePath, with: .radialGradient(
                    Gradient(stops: [
                        .init(color: .clear, location: 0.0),
                        .init(color: .clear, location: 0.70),
                        .init(color: Color.black.opacity(0.30), location: 0.88),
                        .init(color: Color.black.opacity(0.62), location: 1.0)
                    ]),
                    center: c, startRadius: 0, endRadius: s * 0.4615))

                // 顶部玻璃反射
                let topGlow = Path(ellipseIn: CGRect(x: c.x - s * 0.30, y: c.y - s * 0.47,
                                                     width: s * 0.60, height: s * 0.30))
                layer.fill(topGlow, with: .radialGradient(
                    Gradient(colors: [Color.white.opacity(0.085), Color.white.opacity(0)]),
                    center: CGPoint(x: c.x, y: c.y - s * 0.40), startRadius: 0, endRadius: s * 0.30))
            }

            // 3) 金属表圈（宽 0.025s）：主面 = 48 段 conic 拉丝渐变
            ctx.stroke(ring(s * 0.4735),
                       with: .conicGradient(palette.metalStops(base: 0.46, amp: 0.40),
                                            center: c, angle: .degrees(-90)),
                       style: StrokeStyle(lineWidth: s * 0.025))

            // 3b) 截面倒角明暗：内缘暗 → 内倒角亮 → 主面 → 外缘内侧暗 → 外缘亮 → 外轮廓暗
            ctx.stroke(ring(s * 0.4735),
                       with: .radialGradient(
                        Gradient(stops: [
                            .init(color: Color.black.opacity(0.62), location: 0.00),
                            .init(color: Color.white.opacity(0.16), location: 0.10),
                            .init(color: Color.clear, location: 0.26),
                            .init(color: Color.black.opacity(0.20), location: 0.72),
                            .init(color: Color.white.opacity(0.20), location: 0.92),
                            .init(color: Color.black.opacity(0.55), location: 1.00)
                        ]),
                        center: c, startRadius: s * 0.461, endRadius: s * 0.486),
                       style: StrokeStyle(lineWidth: s * 0.025))

            // 3c) 金属纹理：径向拉丝细纹（每 2°，确定性伪随机明暗）+ 同心车削细纹
            let rIn = s * 0.461, rOut = s * 0.486
            var li = 0
            while li < 180 {
                let deg = Double(li) * 2.0
                let n = sin(Double(li) * 12.9898) * 43758.5453
                let f = n - floor(n)
                let alpha = 0.030 + abs(f - 0.5) * 0.10
                var line = Path()
                line.move(to: pt(rIn, deg))
                line.addLine(to: pt(rOut, deg))
                ctx.stroke(line, with: .color(f > 0.5 ? Color.white.opacity(alpha) : Color.black.opacity(alpha)),
                           style: StrokeStyle(lineWidth: 0.7))
                li += 1
            }
            var rr = s * 0.4635
            while rr < s * 0.485 {
                ctx.stroke(ring(rr), with: .color(.white.opacity(0.045)), lineWidth: 0.8)
                rr += s * 0.0045
            }

            // 3d) 外缘高光线 / 内缘分隔暗线
            ctx.stroke(ring(s * 0.4855), with: .color(.white.opacity(0.42)), lineWidth: s * 0.0018)
            ctx.stroke(ring(s * 0.461), with: .color(.black.opacity(0.65)), lineWidth: s * 0.0022)

            // 主题色内细环
            ctx.stroke(ring(s * 0.440), with: .color(palette.accent2.opacity(0.34)), lineWidth: 1.2)

            // 4) 刻度轨
            var track = Path()
            track.addArc(center: c, radius: s * 0.385,
                         startAngle: .degrees(startAngle), endAngle: .degrees(startAngle + sweep), clockwise: false)
            ctx.stroke(track, with: .color(.white.opacity(0.12)),
                       style: StrokeStyle(lineWidth: s * 0.011, lineCap: .round))

            // 5) 红区：贴着外框的宽带 —— 外缘 0.46s（贴表圈内缘 0.461s），内缘 0.398s（与大刻度线内端齐平）
            //    即中心半径 0.429s、线宽 0.062s；主体透明度 15%，沿弧深红 → 亮红渐变，辉光极淡
            let redStart = angle(forRpm: redline)
            let redEnd = startAngle + sweep
            let redR = s * 0.429
            var redPath = Path()
            redPath.addArc(center: c, radius: redR,
                           startAngle: .degrees(redStart), endAngle: .degrees(redEnd), clockwise: false)
            ctx.drawLayer { layer in
                layer.addFilter(.blur(radius: s * 0.016))
                layer.stroke(redPath, with: .color(Color(red: 1.0, green: 0.16, blue: 0.16).opacity(0.05)),
                             style: StrokeStyle(lineWidth: s * 0.066, lineCap: .butt))
            }
            ctx.stroke(redPath,
                       with: .linearGradient(
                        Gradient(colors: [Color(red: 0.71, green: 0.07, blue: 0.10).opacity(0.15),
                                          Color(red: 0.88, green: 0.12, blue: 0.15).opacity(0.15),
                                          Color(red: 1.0, green: 0.29, blue: 0.24).opacity(0.15)]),
                        startPoint: pt(redR, redStart), endPoint: pt(redR, redEnd)),
                       style: StrokeStyle(lineWidth: s * 0.062, lineCap: .butt))

            // 5b) 径向增亮层：外缘浓、内缘淡 —— 红区是"光带"而不是平涂色块（高级感 + 更明显）
            let redGlow = Color(red: 1.0, green: 0.23, blue: 0.18)
            ctx.stroke(redPath,
                       with: .radialGradient(
                        Gradient(stops: [
                            .init(color: redGlow.opacity(0.00), location: 0.00),
                            .init(color: redGlow.opacity(0.06), location: 0.45),
                            .init(color: redGlow.opacity(0.20), location: 0.80),
                            .init(color: redGlow.opacity(0.40), location: 1.00)
                        ]),
                        center: c, startRadius: s * 0.398, endRadius: s * 0.46),
                       style: StrokeStyle(lineWidth: s * 0.062, lineCap: .butt))

            // 5c) 外缘细亮线（贴表圈的一道红光）+ 内缘收口细线
            var redRim = Path()
            redRim.addArc(center: c, radius: s * 0.4575,
                          startAngle: .degrees(redStart), endAngle: .degrees(redEnd), clockwise: false)
            ctx.drawLayer { l in
                l.addFilter(.blur(radius: s * 0.008))
                l.opacity = 0.30
                l.stroke(redRim, with: .color(Color(red: 1.0, green: 0.42, blue: 0.34)),
                         style: StrokeStyle(lineWidth: s * 0.006, lineCap: .butt))
            }
            ctx.stroke(redRim, with: .color(Color(red: 1.0, green: 0.48, blue: 0.38).opacity(0.55)),
                       style: StrokeStyle(lineWidth: s * 0.0032, lineCap: .butt))
            var redInner = Path()
            redInner.addArc(center: c, radius: s * 0.3995,
                            startAngle: .degrees(redStart), endAngle: .degrees(redEnd), clockwise: false)
            ctx.stroke(redInner, with: .color(Color(red: 1.0, green: 0.35, blue: 0.28).opacity(0.28)),
                       style: StrokeStyle(lineWidth: s * 0.0018, lineCap: .butt))

            // 5d) 红区终点亮珠（8 千转处一颗小灯珠 + 微光晕，作为红区的收尾）
            let tipC = pt(redR, redEnd)
            ctx.drawLayer { l in
                l.addFilter(.blur(radius: s * 0.010))
                l.opacity = 0.55
                l.fill(Path(ellipseIn: CGRect(x: tipC.x - s * 0.016, y: tipC.y - s * 0.016,
                                              width: s * 0.032, height: s * 0.032)),
                       with: .color(Color(red: 1.0, green: 0.30, blue: 0.22)))
            }
            ctx.fill(Path(ellipseIn: CGRect(x: tipC.x - s * 0.0055, y: tipC.y - s * 0.0055,
                                            width: s * 0.011, height: s * 0.011)),
                     with: .color(Color(red: 1.0, green: 0.80, blue: 0.70).opacity(0.92)))

            // 6) 刻度外缘基线：把三级刻度外端“锚”在一起
            var scaleEdge = Path()
            scaleEdge.addArc(center: c, radius: s * 0.4555,
                             startAngle: .degrees(startAngle), endAngle: .degrees(startAngle + sweep), clockwise: false)
            ctx.stroke(scaleEdge, with: .color(.white.opacity(0.16)),
                       style: StrokeStyle(lineWidth: s * 0.0016, lineCap: .round))

            // 6a) 刻度：从外缘 0.452s 向内，三级（微 250 / 中 500 / 主 1000），统一带投影
            //     已扫过（≤ 当前转速）的刻度用主题色点亮；红区刻度恒为红色
            let currentRpm = rpm ?? -1
            let redLit = Color(red: 1.0, green: 0.26, blue: 0.22)
            let redDim = Color(red: 1.0, green: 0.46, blue: 0.41)

            func tickSpec(_ i: Int) -> (value: Double, rIn: Double, width: Double, major: Bool, mid: Bool) {
                let value = Double(i) * 250
                let major = i % 4 == 0
                let mid = i % 2 == 0
                let rIn = major ? s * 0.398 : (mid ? s * 0.418 : s * 0.437)
                let w = major ? s * 0.0115 : (mid ? s * 0.0052 : s * 0.0024)
                return (value, rIn, w, major, mid)
            }

            ctx.drawLayer { layer in
                layer.addFilter(.shadow(color: .black.opacity(0.55), radius: 1.2, x: 0.8, y: 1.1))
                for i in 0...32 {
                    let t = tickSpec(i)
                    let a = angle(forRpm: t.value)
                    let lit = t.value <= currentRpm + 1
                    let color: Color
                    if t.value >= redline {
                        color = lit ? redLit : redDim.opacity(0.86)
                    } else if lit {
                        color = (t.major || t.mid) ? palette.accent2 : palette.accent2.opacity(0.62)
                    } else {
                        color = .white.opacity(t.major ? 0.95 : (t.mid ? 0.58 : 0.30))
                    }
                    var tick = Path()
                    tick.move(to: pt(s * 0.452, a))
                    tick.addLine(to: pt(t.rIn, a))
                    layer.stroke(tick, with: .color(color),
                                 style: StrokeStyle(lineWidth: t.width, lineCap: .round))
                }
            }

            // 6b) 点亮刻度的辉光（主/中刻度）
            ctx.drawLayer { layer in
                layer.addFilter(.blur(radius: s * 0.010))
                for i in 0...32 {
                    let t = tickSpec(i)
                    guard (t.major || t.mid), t.value <= currentRpm + 1 else { continue }
                    let a = angle(forRpm: t.value)
                    var tick = Path()
                    tick.move(to: pt(s * 0.452, a))
                    tick.addLine(to: pt(t.rIn, a))
                    let col = t.value >= redline ? Color(red: 1.0, green: 0.27, blue: 0.23) : palette.accent2
                    layer.stroke(tick, with: .color(col.opacity(0.55)),
                                 style: StrokeStyle(lineWidth: t.width * 1.75, lineCap: .round))
                }
            }

            // 7) 数字 0...8（带投影）
            for i in 0...8 {
                let a = angle(forRpm: Double(i) * 1000)
                let p = pt(s * 0.320, a)
                let isRed = Double(i) * 1000 >= redline
                ctx.drawLayer { layer in
                    layer.addFilter(.shadow(color: .black.opacity(0.75), radius: 1.6, x: 0, y: 1.2))
                    let text = layer.resolve(
                        Text("\(i)")
                            .font(.system(size: s * 0.073, weight: .bold, design: .rounded))
                            .foregroundColor(isRed ? Color(red: 1.0, green: 0.52, blue: 0.47) : .white)
                    )
                    layer.draw(text, at: p, anchor: .center)
                }
            }

            // 8) 小字：x1000 r/min
            let caption = ctx.resolve(
                Text("x1000 r/min")
                    .font(.system(size: s * 0.023, weight: .semibold, design: .rounded))
                    .foregroundColor(palette.accent.opacity(0.55))
            )
            ctx.draw(caption, at: CGPoint(x: c.x, y: c.y - s * 0.272), anchor: .center)
        }
    }
}

// MARK: - 指针（剑形发光刀锋：左亮右暗双面 + 玻璃亮边 + 白热灯芯 + 针尖光点）

/// 指针几何（相对表盘直径 s，与 HTML 预览一致）：
/// 圆头针尖 0.443s → 等宽针身（半宽 0.0066s，0.425s–0.335s）→ 肩部外扩（半宽 0.0138s @ 0.288s）→ 根部 0.0158s
private enum NeedleMetrics {
    static let tipR: CGFloat = 0.443
    static let bodyTopR: CGFloat = 0.425
    static let bodyBotR: CGFloat = 0.335
    static let shoulderR: CGFloat = 0.288
    static let rootR: CGFloat = 0.200
    static let halfBody: CGFloat = 0.0066
    static let halfShoulder: CGFloat = 0.0138
    static let halfRoot: CGFloat = 0.0158
    static let coreTopR: CGFloat = 0.434
    static let coreBotR: CGFloat = 0.268
    static let coreW: CGFloat = 0.0016
    static let tipGlowR: CGFloat = 0.008
    static let tipGlowCenterR: CGFloat = 0.438
    static let tipDotR: CGFloat = 0.0034
    static let tipDotCenterR: CGFloat = 0.4365
}

private struct NeedleView: View {
    let palette: DialPalette
    let angle: Double
    let dimmed: Bool

    var body: some View {
        GeometryReader { geo in
            let s = min(geo.size.width, geo.size.height)
            let c = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            let wc = s * NeedleMetrics.coreW
            let coreTop = c.y - s * NeedleMetrics.coreTopR
            let coreBot = c.y - s * NeedleMetrics.coreBotR

            ZStack {
                // 刀身：左半受光（亮红橙）/ 右半背光（深红），中缝即棱线
                NeedleHalfShape(side: -1)
                    .fill(LinearGradient(
                        stops: [
                            .init(color: Color(hex: 0xFF8A60), location: 0.0),
                            .init(color: Color(hex: 0xFF4433), location: 0.22),
                            .init(color: Color(hex: 0xF01E20), location: 0.62),
                            .init(color: Color(hex: 0xC01018), location: 1.0)
                        ],
                        startPoint: .top, endPoint: .bottom))
                NeedleHalfShape(side: 1)
                    .fill(LinearGradient(
                        stops: [
                            .init(color: Color(hex: 0xE02C24), location: 0.0),
                            .init(color: Color(hex: 0xB8181C), location: 0.22),
                            .init(color: Color(hex: 0x8C0C12), location: 0.62),
                            .init(color: Color(hex: 0x5A060A), location: 1.0)
                        ],
                        startPoint: .top, endPoint: .bottom))

                // 玻璃亮边（轮廓细描边，根部亮 → 尖端淡）
                NeedleOutlineShape()
                    .stroke(LinearGradient(
                        stops: [
                            .init(color: Color(hex: 0xFFF0E8).opacity(0.10), location: 0.0),
                            .init(color: Color(hex: 0xFFD0BC).opacity(0.34), location: 0.35),
                            .init(color: Color(hex: 0xFF8060).opacity(0.22), location: 1.0)
                        ],
                        startPoint: .top, endPoint: .bottom),
                        lineWidth: s * 0.0010)

                // 灯芯光晕（暖红，向外散开）
                Capsule()
                    .fill(LinearGradient(
                        stops: [
                            .init(color: Color(hex: 0xFFE0D0).opacity(0.77), location: 0.0),
                            .init(color: Color(hex: 0xFF7A55).opacity(0.59), location: 0.5),
                            .init(color: Color(hex: 0xFF3A28).opacity(0.0), location: 1.0)
                        ],
                        startPoint: .top, endPoint: .bottom))
                    .frame(width: wc * 2.8, height: coreBot - coreTop)
                    .blur(radius: s * 0.0042)
                    .position(x: c.x, y: (coreTop + coreBot) / 2)

                // 灯芯：白热细线（根部渐隐）
                Capsule()
                    .fill(LinearGradient(
                        stops: [
                            .init(color: .white, location: 0.0),
                            .init(color: Color(hex: 0xFFF2EA).opacity(0.95), location: 0.42),
                            .init(color: Color(hex: 0xFFB49C).opacity(0.70), location: 0.82),
                            .init(color: Color(hex: 0xFF6A4A).opacity(0.12), location: 1.0)
                        ],
                        startPoint: .top, endPoint: .bottom))
                    .frame(width: wc, height: coreBot - coreTop)
                    .position(x: c.x, y: (coreTop + coreBot) / 2)

                // 针尖光点：柔光晕 + 白热灯珠
                Circle()
                    .fill(RadialGradient(
                        stops: [
                            .init(color: .white, location: 0.0),
                            .init(color: Color(hex: 0xFFE4D8).opacity(0.80), location: 0.30),
                            .init(color: Color(hex: 0xFF5A3C).opacity(0.0), location: 1.0)
                        ],
                        center: .center, startRadius: 0, endRadius: s * NeedleMetrics.tipGlowR))
                    .frame(width: s * NeedleMetrics.tipGlowR * 2, height: s * NeedleMetrics.tipGlowR * 2)
                    .position(x: c.x, y: c.y - s * NeedleMetrics.tipGlowCenterR)
                Circle()
                    .fill(Color.white.opacity(0.95))
                    .frame(width: s * NeedleMetrics.tipDotR * 2, height: s * NeedleMetrics.tipDotR * 2)
                    .position(x: c.x, y: c.y - s * NeedleMetrics.tipDotCenterR)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .rotationEffect(.degrees(angle + 90), anchor: .center)
            .opacity(dimmed ? 0.22 : 1)
            // 落影 + 红晕：加在旋转之后 → 方向固定为屏幕坐标（光从上方来），与预览 drop-shadow 一致
            .shadow(color: .black.opacity(dimmed ? 0 : 0.62), radius: s * 0.006, x: s * 0.0041, y: s * 0.0078)
            .shadow(color: Color(hex: 0xFF3D2E).opacity(dimmed ? 0 : 0.55), radius: s * 0.018)
        }
    }
}

/// 指针单侧刀身（side: -1 左半亮面 / +1 右半暗面），s×s 坐标，中心在 rect 中点，竖直朝上
private struct NeedleHalfShape: Shape {
    let side: CGFloat

    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height)
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let tipY = c.y - s * NeedleMetrics.tipR
        let topY = c.y - s * NeedleMetrics.bodyTopR
        let botY = c.y - s * NeedleMetrics.bodyBotR
        let shoY = c.y - s * NeedleMetrics.shoulderR
        let rootY = c.y - s * NeedleMetrics.rootR
        let hb = s * NeedleMetrics.halfBody
        let hs = s * NeedleMetrics.halfShoulder
        let hr = s * NeedleMetrics.halfRoot
        func x(_ v: CGFloat) -> CGFloat { c.x + side * v }

        var p = Path()
        p.move(to: CGPoint(x: c.x, y: tipY))
        p.addQuadCurve(to: CGPoint(x: x(hb), y: topY),
                       control: CGPoint(x: x(hb * 0.85), y: tipY))
        p.addLine(to: CGPoint(x: x(hb * 1.04), y: botY))
        p.addQuadCurve(to: CGPoint(x: x(hs), y: shoY),
                       control: CGPoint(x: x(hb * 1.10), y: shoY + s * 0.012))
        p.addLine(to: CGPoint(x: x(hr), y: rootY))
        p.addLine(to: CGPoint(x: c.x, y: rootY))
        p.closeSubpath()
        return p
    }
}

/// 指针完整轮廓（亮边描边用）
private struct NeedleOutlineShape: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height)
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let tipY = c.y - s * NeedleMetrics.tipR
        let topY = c.y - s * NeedleMetrics.bodyTopR
        let botY = c.y - s * NeedleMetrics.bodyBotR
        let shoY = c.y - s * NeedleMetrics.shoulderR
        let rootY = c.y - s * NeedleMetrics.rootR
        let hb = s * NeedleMetrics.halfBody
        let hs = s * NeedleMetrics.halfShoulder
        let hr = s * NeedleMetrics.halfRoot

        var p = Path()
        // 左侧（由尖端向下）
        p.move(to: CGPoint(x: c.x, y: tipY))
        p.addQuadCurve(to: CGPoint(x: c.x - hb, y: topY),
                       control: CGPoint(x: c.x - hb * 0.85, y: tipY))
        p.addLine(to: CGPoint(x: c.x - hb * 1.04, y: botY))
        p.addQuadCurve(to: CGPoint(x: c.x - hs, y: shoY),
                       control: CGPoint(x: c.x - hb * 1.10, y: shoY + s * 0.012))
        p.addLine(to: CGPoint(x: c.x - hr, y: rootY))
        // 根部横线 → 右侧（向上回尖端）
        p.addLine(to: CGPoint(x: c.x + hr, y: rootY))
        p.addLine(to: CGPoint(x: c.x + hs, y: shoY))
        p.addQuadCurve(to: CGPoint(x: c.x + hb * 1.04, y: botY),
                       control: CGPoint(x: c.x + hb * 1.10, y: shoY + s * 0.012))
        p.addLine(to: CGPoint(x: c.x + hb, y: topY))
        p.addQuadCurve(to: CGPoint(x: c.x, y: tipY),
                       control: CGPoint(x: c.x + hb * 0.85, y: tipY))
        p.closeSubpath()
        return p
    }
}

// MARK: - 中央圆盘（金属环 + 速度弧 + 渐变数字 + 挡位胶囊）

/// 自动驻车（Auto Hold）指示灯：(A) 圆圈 + 两侧括号，绿色；仅激活时点亮，未激活隐藏。
private struct AutoHoldIcon: View {
    let on: Bool
    let width: CGFloat

    var body: some View {
        Canvas { ctx, sz in
            let w = sz.width, h = sz.height
            let green = Color(hex: 0x3AEB7A)
            let lw = max(1.2, w * 0.058)
            var p = Path()
            // 左括号
            p.move(to: CGPoint(x: w * 0.273, y: h * 0.17))
            p.addCurve(to: CGPoint(x: w * 0.273, y: h * 0.83),
                       control1: CGPoint(x: w * 0.147, y: h * 0.31),
                       control2: CGPoint(x: w * 0.147, y: h * 0.69))
            // 右括号
            p.move(to: CGPoint(x: w * 0.727, y: h * 0.17))
            p.addCurve(to: CGPoint(x: w * 0.727, y: h * 0.83),
                       control1: CGPoint(x: w * 0.853, y: h * 0.31),
                       control2: CGPoint(x: w * 0.853, y: h * 0.69))
            // 圆圈
            let r = min(w, h) * 0.275
            p.addEllipse(in: CGRect(x: w * 0.5 - r, y: h * 0.5 - r, width: r * 2, height: r * 2))
            // 字母 A
            p.move(to: CGPoint(x: w * 0.41, y: h * 0.71))
            p.addLine(to: CGPoint(x: w * 0.5, y: h * 0.28))
            p.addLine(to: CGPoint(x: w * 0.59, y: h * 0.71))
            p.move(to: CGPoint(x: w * 0.443, y: h * 0.585))
            p.addLine(to: CGPoint(x: w * 0.557, y: h * 0.585))
            ctx.stroke(p, with: .color(green),
                       style: StrokeStyle(lineWidth: lw, lineCap: .round, lineJoin: .round))
        }
        .frame(width: width, height: width * 20 / 30)
        .shadow(color: Color(hex: 0x3AEB7A).opacity(on ? 0.85 : 0), radius: width * 0.18)
        .opacity(on ? 1 : 0)
    }
}

private struct CenterDisc: View {
    let palette: DialPalette
    let speed: Int?
    let gear: String?
    let fraction: Double
    let autoHold: Bool

    var body: some View {
        GeometryReader { geo in
            let D = min(geo.size.width, geo.size.height)   // 外层（含速度弧）
            let d = D * 0.9115                              // 圆盘直径（206/226）

            ZStack {
                // 内圈弧：端点跟随指针（fraction = rpm / 8000，与指针同一角度），不会超过指针
                SpeedArcShape(fraction: fraction)
                    .stroke(palette.accent2.opacity(0.9),
                            style: StrokeStyle(lineWidth: D * 0.0124, lineCap: .round))
                    .shadow(color: palette.accent2.opacity(0.55), radius: D * 0.018)
                    .animation(.easeOut(duration: 0.25), value: fraction)

                // 金属环：48 段 conic 拉丝
                MetalRing(stops: palette.metalStops(base: 0.54, amp: 0.36),
                          lineWidth: D * 0.022)
                    .frame(width: D * 0.955, height: D * 0.955)

                // 盘面：4 档径向渐变 + 顶部高光 + 内阴影 + 主题细环
                Circle()
                    .fill(RadialGradient(
                        stops: [
                            .init(color: palette.discCore, location: 0.0),
                            .init(color: palette.discMid, location: 0.36),
                            .init(color: palette.discEdge, location: 0.72),
                            .init(color: palette.discVoid, location: 1.0)
                        ],
                        center: UnitPoint(x: 0.5, y: 0.40),
                        startRadius: 0, endRadius: d * 0.52))
                    .overlay(
                        Circle().fill(RadialGradient(
                            colors: [Color.white.opacity(0.10), Color.white.opacity(0)],
                            center: UnitPoint(x: 0.5, y: 0.06),
                            startRadius: 0, endRadius: d * 0.42))
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(Color.black.opacity(0.55), lineWidth: d * 0.03)
                            .blur(radius: d * 0.02)
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(palette.rim.opacity(0.26), lineWidth: 1)
                            .padding(d * 0.043)
                    )
                    .frame(width: d, height: d)

                // 文字
                VStack(spacing: 0) {
                    // 自动驻车（Auto Hold）指示灯：琥珀色 (A)，仅激活时点亮（替代原 km/h 单位）
                    AutoHoldIcon(on: autoHold, width: d * 0.1584)
                        .padding(.top, d * 0.030)

                    Text(speedText)
                        .font(ClusterTheme.rounded(d * 0.4356, .heavy))
                        .monospacedDigit()
                        .foregroundStyle(
                            LinearGradient(colors: [.white, palette.accent.opacity(0.92)],
                                           startPoint: .top, endPoint: .bottom)
                        )
                        .shadow(color: palette.accent2.opacity(0.32), radius: d * 0.045)
                        .minimumScaleFactor(0.6)
                        .lineLimit(1)
                        // 不用 .contentTransition(.numericText())：每次数值刷新都会触发一次
                        // 数字翻滚动画，配合 0.25s 的 TimelineView 刷新会呈现"闪一下"的观感。
                        // 车速是仪表读数，应当静默、即时、稳定地换字。

                    Text(gear ?? "—")
                        .font(ClusterTheme.rounded(d * 0.092, .bold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, d * 0.058)
                        .padding(.vertical, d * 0.006)
                        .background(Capsule().fill(Color.white.opacity(0.055)))
                        .overlay(Capsule().stroke(palette.rim.opacity(0.30), lineWidth: 1))
                        .padding(.top, d * 0.028)
                }
                .padding(.horizontal, d * 0.10)
            }
            .frame(width: D, height: D)
        }
    }

    private var speedText: String {
        guard let speed else { return "—" }
        return "\(max(0, speed))"
    }
}

/// 中央圆盘的金属外环（conic 渐变描边）
private struct MetalRing: View {
    let stops: Gradient
    let lineWidth: CGFloat

    var body: some View {
        Canvas { ctx, size in
            let s = min(size.width, size.height)
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            let r = s / 2 - lineWidth / 2
            let path = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
            ctx.stroke(path,
                       with: .conicGradient(stops, center: c, angle: .degrees(-90)),
                       style: StrokeStyle(lineWidth: lineWidth))
        }
    }
}

/// 速度弧（135° 起，顺时针 270° × 车速比例）
private struct SpeedArcShape: Shape {
    var fraction: Double

    var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var p = Path()
        guard fraction > 0.004 else { return p }
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let r = min(rect.width, rect.height) * 0.4889
        let end = 135 + 270 * min(max(fraction, 0), 1)
        p.addArc(center: c, radius: r,
                 startAngle: .degrees(135), endAngle: .degrees(end), clockwise: false)
        return p
    }
}
