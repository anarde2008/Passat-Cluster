import SwiftUI
import UIKit

/// 主仪表盘（横屏，基准 1132×520）。v3 布局：
/// - 正中：转速表 + 车速/挡位（绝对居中；配色每日随机，轻点圆盘手动换下一个；底部大众标）
/// - 圆盘上方两侧：转向灯箭头（仅亮起时显示）
/// - 顶部三区（统一字号）：左=日期 / 手机电量 / 车外温度，中=时间，右=蓝牙信号强度
/// - 左中：媒体卡（正方形 0.523h，居于左边界与圆盘正中；封面 → 歌名 → 歌手 → 歌词；默认占位 简单爱 / 周杰伦 / 说不上为什么）
/// - 右中：ACC 示意动画（正方形 0.523h，居于圆盘与右边界正中；FSD 彩虹路，ACC 激活时点亮，无车道居中）
/// - 表盘下方：细发光分割线（向上发散、跟随主题色、两端渐隐）
/// - 底栏三区（统一字号）：左=灯光/警示图标（只显示已触发的），中=电量条+油量条，右=总里程
/// - 底部中间的连接/探测按钮与状态文字已移除；**长按圆盘 0.6s 打开连接面板**
struct DashboardView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            ZStack {
                Color.black.ignoresSafeArea()
                if w >= h {
                    landscape(w: w, h: h)
                } else {
                    portraitHint
                }
            }
        }
        .background(Color.black.ignoresSafeArea())
    }

    private var portraitHint: some View {
        VStack(spacing: 12) {
            Image(systemName: "rotate.right")
                .font(.system(size: 34, weight: .medium))
                .foregroundStyle(ClusterTheme.green)
            Text("请横屏使用")
                .font(ClusterTheme.rounded(20, .bold))
                .foregroundStyle(.white)
            Text("仪表盘为横屏布局")
                .font(ClusterTheme.rounded(13, .medium))
                .foregroundStyle(ClusterTheme.textDim)
        }
    }

    /// 屏幕物理高度（pt，横屏下为短边）。
    /// GeometryReader 的 h 排除了底部 home-indicator 安全区（iPhone Air 约 20pt），
    /// 而底部分割线/状态栏要求相对「屏幕物理底」定位，因此必须以屏幕真实高度为基准，
    /// 否则距离会凭空多出一个安全区高度（此前 40pt 实际显示成 60pt 的根因）。
    private static func physicalScreenHeight(fallback h: CGFloat) -> CGFloat {
        for scene in UIApplication.shared.connectedScenes {
            guard let ws = scene as? UIWindowScene else { continue }
            for win in ws.windows where win.isKeyWindow {
                var sh = win.bounds.height
                if sh > win.bounds.width { sh = win.bounds.width } // 取横屏短边
                return sh
            }
        }
        let s = UIScreen.main.bounds
        return min(s.width, s.height) > 0 ? min(s.width, s.height) : h
    }

    private func landscape(w: CGFloat, h: CGFloat) -> some View {
        TimelineView(.periodic(from: .now, by: 0.25)) { timeline in
            let now = timeline.date
            let d = min(h * 0.84, w * 0.40) * 0.9
            let bottomBarHeight = h * 0.090

            // 底部分割线与状态栏位置：以「屏幕物理底」为基准硬定死。
            // 用屏幕真实高度作基准，避免 h 少算底部安全区导致距离凭空变大。
            let screenH = Self.physicalScreenHeight(fallback: h)
            let dividerY = screenH - 60            // 分割线中心线：距屏幕底固定 60
            let bottomBarCenterY = screenH - 30    // 状态栏整体中心：距屏幕底固定 30

            // 分割线容器容纳向上辉光，线体仍严格固定在容器几何中心（dividerY）。
            // 辉光高度相对上一版精确 ×4；表盘/卡片/胶囊在上层绘制，自动遮挡辉光。
            let dividerBand = max(88, h * 0.20)
            // 两侧卡片：正方形（宽=高=0.523h≈272），分别居于「左边界—圆盘」与「圆盘—右边界」正中
            let cardSide = h * 0.523
            let cardX = (w * 0.5 - d * 0.5) * 0.5
            let v = model.vendor
            let palette = model.palette(for: now)

            // 显示层统一用 last()：保持「最后一次真实读数」，不再用 fresh 门限判 nil。
            // 真机 cycle ≈1~1.5s，1.8s 门限会让偶发一次超时就把时速刷成「—」再刷回来，
            // 即用户反馈的"数字每隔几秒闪一下"。断连时 AppModel 会整体清空 telemetry，
            // 因此这里保持最后值不会残留陈旧数据。
            let speed = model.telemetry.last(0x0D).map { Int($0.rounded()) }
            let rpm = model.telemetry.last(0x0C)
            let fuel = model.telemetry.last(0x2F)
            let ambient = model.telemetry.last(0x46)
            let odo = model.telemetry.last(0xA6)
            // 油门踏板（PID 0x49）/ 刹车踏板（7E0 105D）/ 方向盘角度（712 1812）均已实车定表。
            let throttle = model.telemetry.last(0x49)
            let brake = v.brakePedal

            ZStack {
                // 背景：中心偏主题色的极淡光
                RadialGradient(colors: [palette.plateCore.opacity(0.16), Color.black],
                               center: .center, startRadius: 0, endRadius: max(w, h) * 0.62)
                    .ignoresSafeArea()

                // 分割线：距界面底部固定 40pt（见 dividerY）。
                // 放在表盘/卡片/胶囊下层：辉光向上延伸时会被这些元素自然遮挡，实现“遇到障碍物自动避让”。
                GlowDivider()
                    .frame(width: w * 0.894, height: dividerBand)
                    .position(x: w * 0.5, y: dividerY)

                // 中央转速表（绝对居中；轻点圆盘切换当日配色；底部大众标）
                TachometerView(rpm: rpm, speed: speed, gear: v.displayGear, autoHold: v.autoHold == true, palette: palette)
                    .frame(width: d, height: d)
                    .position(x: w * 0.5, y: h * 0.5)
                    .contentShape(Circle())
                    .onTapGesture { model.cyclePalette(for: now) }
                    // 底部连接/状态条已移除：长按圆盘 0.6s 打开连接面板（探测台在面板内进入）
                    .onLongPressGesture(minimumDuration: 0.6) { model.showConnectSheet = true }

                // 顶部信息条（日期 / BLE 信号 / 手机电量 + 车外温度 / 时间）—— 字号放大 160%，容器同步增高
                // 整体下移 ≈12px（设计基准 520）：与 HTML 预览 top 10→22 同步，真机此前视觉偏高
                TopBarView(now: now, phone: model.phone, rssi: model.rssi, ambient: ambient,
                           palette: palette,
                           onTimeDoubleTap: { model.startAutoConnectFlow() })
                    .frame(width: w * 0.958, height: h * 0.081)
                    .position(x: w * 0.5, y: h * 0.089)

                // 左中：媒体卡（正方形，居于左边界与圆盘正中；无在播时显示默认占位：简单爱 / 周杰伦 / 说不上为什么）
                MediaCard(info: model.nowPlaying, palette: palette)
                    .frame(width: cardSide, height: cardSide)
                    .position(x: cardX, y: h * 0.5)

                // 右中：ACC 示意动画（正方形，居于圆盘与右边界正中，与左侧媒体卡左右对称；无状态文字）
                AccRoadView(palette: palette)
                    .frame(width: cardSide, height: cardSide)
                    .position(x: w - cardX, y: h * 0.5)

                // 底栏三区：左=灯光/警示图标，中=电量条+油量条，右=总里程 —— 字号放大 160%，容器同步增高
                BottomStats(items: telltales,
                            odoKm: odo,
                            fuelLevel: fuel,
                            hvSoc: v.hvSoc,
                            elecRange: v.elecRange,
                            fuelRange: v.fuelRange,
                            steeringAngle: v.steeringAngle,
                            throttle: throttle,
                            brake: brake,
                            palette: palette)
                    .frame(width: w * 0.958, height: bottomBarHeight)
                    // 底栏整体正中位于分割线与界面底部之间。
                    .position(x: w * 0.5, y: bottomBarCenterY)
            }
            .frame(width: w, height: h)
            .coordinateSpace(name: "PassatDashboard")
        }
    }

    /// 指示灯装配：**只把“已触发”的灯放进数组**（未触发 / 未接入都不出现在界面）。
    /// 仅保留标准 OBD 可得两项：故障灯（PID 01）、冷却液高温（PID 05，≥105°C）。
    /// 转向灯 / 灯光 / 胎压 / 安全带 / 车门 / 手刹 / 双闪等厂商信号经实车验证 OBD 口不可得，
    /// 已从 UI 与数据模型移除；ACC 卡与音乐卡作为装饰保留（不显示状态真假）。
    private var telltales: [Telltale] {
        let t = model.telemetry
        var list: [Telltale] = []

        if t.milOn == true {
            let n = t.dtcCount ?? 0
            list.append(Telltale(key: "mil", text: n > 0 ? "故障 \(n)" : "故障灯", color: ClusterTheme.amber))
        }
        if let c = t.coolant, c >= 105 {
            list.append(Telltale(key: "coolant", text: "水温 \(Int(c.rounded()))°C", color: ClusterTheme.red))
        }
        return list
    }
}

// MARK: - 表盘下方发光分割线：细线 + 向上发散辉光（跟随主题色）+ 两端渐隐

struct GlowDivider: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.0)) { timeline in
            let rim = model.palette(for: timeline.date).rim
            let halo = model.palette(for: timeline.date).halo
            GeometryReader { geo in
                let w = geo.size.width
                let band = geo.size.height
                ZStack {
                    // 上半区辉光：中心最高，沿两端平滑降到 0；底边贴线体中心，只向上发散。
                    LinearGradient(colors: [halo.opacity(0.52), halo.opacity(0)],
                                   startPoint: .bottom, endPoint: .top)
                        .frame(width: w, height: band * 0.46)
                        .mask(
                            GlowEnvelopeShape()
                                .fill(LinearGradient(stops: [
                                    .init(color: .black.opacity(0), location: 0),
                                    .init(color: .black.opacity(0.65), location: 0.12),
                                    .init(color: .black, location: 0.5),
                                    .init(color: .black.opacity(0.65), location: 0.88),
                                    .init(color: .black.opacity(0), location: 1)
                                ], startPoint: .leading, endPoint: .trailing))
                        )
                        .position(x: w * 0.5, y: band * 0.27)
                        .blur(radius: max(1.5, band * 0.055))

                    // 线本体：严格位于容器几何中心（即 dividerY），下方不加 shadow。
                    LinearGradient(stops: [
                        .init(color: rim.opacity(0), location: 0),
                        .init(color: rim.opacity(0.55), location: 0.14),
                        .init(color: rim, location: 0.5),
                        .init(color: rim.opacity(0.55), location: 0.86),
                        .init(color: rim.opacity(0), location: 1)
                    ], startPoint: .leading, endPoint: .trailing)
                        .frame(width: w, height: 1.5)
                        .position(x: w * 0.5, y: band * 0.5)
                }
            }
        }
    }
}

/// 辉光高度包络：两端高度为 0，中心达到最大高度，使用平滑贝塞尔曲线过渡。
private struct GlowEnvelopeShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let bottom = rect.maxY
        path.move(to: CGPoint(x: rect.minX, y: bottom))
        path.addCurve(to: CGPoint(x: rect.midX, y: rect.minY),
                      control1: CGPoint(x: rect.minX + rect.width * 0.28, y: bottom),
                      control2: CGPoint(x: rect.midX - rect.width * 0.16, y: rect.minY))
        path.addCurve(to: CGPoint(x: rect.maxX, y: bottom),
                      control1: CGPoint(x: rect.midX + rect.width * 0.16, y: rect.minY),
                      control2: CGPoint(x: rect.maxX - rect.width * 0.28, y: bottom))
        path.addLine(to: CGPoint(x: rect.minX, y: bottom))
        path.closeSubpath()
        return path
    }
}

// MARK: - 底栏：方向盘胶囊 | 电量胶囊 | 油量胶囊 | 踏板双条，两端为指示灯 / 总里程

/// 四件元素（方向盘 / 电量 / 油量 / 踏板）**唯一共用**的胶囊外壳。
/// 三层玻璃渐变 + 1px 外描边 + 0.6px 内高光，即电量/油量原先那套样式。
/// 壳与内容分离：无数据时只让内容降透明度，边框仍是同一条轮廓线，
/// 四枚胶囊在任何数据状态下看起来都是一套仪表。
struct ClusterChipShell<Content: View>: View {
    let width: CGFloat
    let height: CGFloat
    let content: Content

    init(width: CGFloat, height: CGFloat, @ViewBuilder content: () -> Content) {
        self.width = width
        self.height = height
        self.content = content()
    }

    var body: some View {
        content
            .frame(width: width, height: height)
            .background(
                LinearGradient(colors: [Color.white.opacity(0.085), Color.white.opacity(0.035), Color.black.opacity(0.26)],
                               startPoint: .top, endPoint: .bottom)
            )
            .overlay(
                Capsule().stroke(Color.white.opacity(0.20), lineWidth: 1)
                    .overlay(Capsule().stroke(Color.white.opacity(0.09), lineWidth: 0.6).padding(0.5))
            )
            .clipShape(Capsule())
    }
}

/// 底栏布局（2026-12-21 按用户手稿重排）：
/// 方向盘转角移到电量胶囊**左侧**，油门/刹车移到油量胶囊**右侧**。
///
/// 「高级感」在这里 = 四件元素共用一套视觉语法，而不是四个各自为政的补丁：
/// 同高、同圆角、同玻璃渐变、同 1px 内高光、同字号体系、唯一强调色、无呼吸/闪烁动画。
///
/// 所有几何只由 `fs = h * 0.51` 单一尺度推导，不再混用 `W * 比例` + `.fixedSize()`：
/// 旧实现用 `chipW = W * 0.197` 定死外壳、内部却靠文字 `.fixedSize()` 撑开，
/// 尾缀 "670 Km" 一出现就把内容挤出胶囊被 clipShape 裁掉 —— 即"胶囊尺寸变形"。
/// 现在数值/条/尾缀三段宽度全部固定，有值无值只换文字、绝不换外形。
struct BottomStats: View {
    let items: [Telltale]
    let odoKm: Double?
    let fuelLevel: Double?
    let hvSoc: Double?
    let elecRange: Double?
    let fuelRange: Double?
    let steeringAngle: Double?
    let throttle: Double?
    let brake: Double?
    let palette: DialPalette

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let W = geo.size.width
            // 字号 24px（原 15×1.6）：按放大后底栏高度(≈47)反算系数 0.51
            let fs = max(14, h * 0.51)
            let chipH = fs * 1.40
            let gapMain = fs * 0.42     // 两能量胶囊之间
            let gapSide = fs * 0.34     // 侧件与胶囊之间
            let energyW = fs * 8.8
            // 外侧两枚等宽（方向盘与踏板），才能与内侧两枚能量胶囊一起构成完全镜像。
            let sideW = fs * 4.48
            // 各胶囊中心到屏幕中轴的距离：内侧 dE、外侧 dS，左右取 ± 即为镜像。
            let dE = gapMain / 2 + energyW / 2
            let dS = dE + energyW / 2 + gapSide + sideW / 2
            ZStack {
                // 左：指示灯（只显示已触发的，贴左边界）
                TelltaleArea(items: items)
                    .frame(width: W * 0.14, height: h)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)

                // 右：总里程（贴右边界）
                Text(odoKm.map { Self.km($0) } ?? "—")
                    .font(ClusterTheme.rounded(fs, .heavy))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .frame(width: W * 0.13, alignment: .trailing)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)

                // 中式对称美学：四枚胶囊逐一以屏幕中轴为镜做绝对定位，不用 HStack 流式排版。
                // 旧 HStack 因外侧两件宽度不等（4.48 vs 3.4），整组「看起来居中」其实
                // 电量/油量相对中轴偏了 0.54fs，方向盘/踏板中心也完全不镜像。
                SteeringChip(angle: steeringAngle, palette: palette, fontSize: fs)
                    .position(x: W / 2 - dS, y: h / 2)

                energyChip(value: hvSoc.map { Int($0.rounded()) },
                           tail: elecRange.map { "\(Int($0.rounded())) Km" },
                           tint: ClusterTheme.green, fs: fs, chipH: chipH)
                    .position(x: W / 2 - dE, y: h / 2)

                energyChip(value: fuelLevel.map { Int($0.rounded()) },
                           tail: fuelRange.map { "\(Int($0.rounded())) Km" },
                           tint: Color(red: 1.0, green: 0.35, blue: 0.28), fs: fs, chipH: chipH)
                    .position(x: W / 2 + dE, y: h / 2)

                PedalIndicators(throttle: throttle, brake: brake, fontSize: fs)
                    .position(x: W / 2 + dS, y: h / 2)
            }
        }
        .lineLimit(1)
    }

    /// 一条电量/油量：数值 + 渐变条 + 续航尾缀。
    /// **左右两段严格等宽（各 2.4 fs）、文字段内居中**：整组内容居中，且指示条中心
    /// 恰好落在胶囊中心（0.81 + 2.4 + 0.24 + 1.9/2 = 4.40 = 8.8/2）。
    /// 旧版左 2.0 / 右 2.6 不对称，条心偏左 0.3fs，在暗底上非常显眼。
    private func energyChip(value: Int?, tail: String?, tint: Color, fs: CGFloat, chipH: CGFloat) -> some View {
        let textFs = fs * 0.72
        return ClusterChipShell(width: fs * 8.8, height: chipH) {
            HStack(spacing: fs * 0.24) {
                Text(value.map { "\($0)%" } ?? "—")
                    .font(ClusterTheme.rounded(textFs, .heavy))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .frame(width: fs * 2.4, alignment: .center)
                ZStack(alignment: .leading) {
                    // 满量程槽底：同色 24% + 细描边，填充占比一眼可辨
                    Capsule()
                        .fill(tint.opacity(0.24))
                        .overlay(Capsule().stroke(tint.opacity(0.55), lineWidth: 0.8))
                    if let v = value {
                        GeometryReader { g in
                            Capsule()
                                .fill(LinearGradient(colors: [tint.opacity(0.55), tint],
                                                     startPoint: .leading, endPoint: .trailing))
                                .frame(width: g.size.width * CGFloat(min(max(v, 0), 100)) / 100.0)
                        }
                    }
                }
                .frame(width: fs * 1.9, height: fs * 0.40)
                Text(tail ?? "—")
                    .font(ClusterTheme.rounded(textFs, .heavy))
                    .monospacedDigit()
                    .foregroundStyle(tail == nil ? ClusterTheme.textDim.opacity(0.55) : ClusterTheme.green)
                    .frame(width: fs * 2.4, alignment: .center)
            }
        }
    }

    static func km(_ v: Double) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        f.groupingSeparator = ","
        let s = f.string(from: NSNumber(value: v)) ?? String(format: "%.0f", v)
        return s + " km"
    }
}

