import SwiftUI
import UIKit

/// 主仪表盘（横屏，基准 1132×520）。v3 布局：
/// - 正中：转速表 + 车速/挡位（绝对居中；配色每日随机，轻点圆盘手动换下一个；底部大众标）
/// - 圆盘上方两侧：转向灯箭头（仅亮起时显示）
/// - 顶部三区（统一字号）：左=日期 / 内嵌百分比的电池图标，中=时间（主题色），右=蓝牙信号格 / 车外温度
/// - 左中：媒体卡（正方形 0.523h，居于左边界与圆盘正中；封面 → 歌名 → 歌手 → 歌词；默认占位 简单爱 / 周杰伦 / 说不上为什么）
/// - 右中：ACC 示意动画（正方形 0.523h，居于圆盘与右边界正中；FSD 彩虹路，ACC 激活时点亮，无车道居中）
/// - 表盘下方：细发光分割线（向上发散、跟随主题色、两端渐隐）
/// - 底栏三区（统一字号）：左=灯光/警示图标（只显示已触发的），中=电量条+油量条，右=总里程
/// - 底部中间的连接/探测按钮与状态文字已移除；**长按圆盘 0.6s 打开连接页并自动连接 IOS-Vlink**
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

            ZStack {
                // 背景：中心偏主题色的极淡光
                RadialGradient(colors: [palette.plateCore.opacity(0.16), Color.black],
                               center: .center, startRadius: 0, endRadius: max(w, h) * 0.62)
                    .ignoresSafeArea()

                // 分割线：距界面底部固定 60pt（见 dividerY）；状态栏中心距底 30pt。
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
                    // 长按圆盘 0.6s：打开连接页 + 自动扫描并连接 IOS-Vlink（用户定稿入口）。
                    // 顶栏时间的双击手势已移除，时间回归纯展示。
                    .onLongPressGesture(minimumDuration: 0.6) { model.startAutoConnectFlow() }

                // 顶部信息条（日期 / BLE 信号 / 手机电量 + 车外温度 / 时间）—— 字号放大 160%，容器同步增高
                // 整体下移 ≈12px（设计基准 520）：与 HTML 预览 top 10→22 同步，真机此前视觉偏高
                TopBarView(now: now, phone: model.phone, rssi: model.rssi, ambient: ambient,
                           palette: palette)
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
                            fuelRange: v.fuelRange)
                    .frame(width: w * 0.958, height: bottomBarHeight)
                    // 底栏整体正中位于分割线与界面底部之间。
                    .position(x: w * 0.5, y: bottomBarCenterY)
            }
            .frame(width: w, height: h)
            .coordinateSpace(name: "PassatDashboard")
        }
    }

    /// 指示灯装配：**只把“已触发”的灯放进数组**（未触发 / 未接入都不出现在界面）。
    /// 用户 2026-12-21 明确不需要水温 → 冷却液温度（PID 0x05）从 UI 到采集全链路删除，
    /// 现在仅剩标准 OBD 可得的故障灯（PID 01）。
    /// 转向灯 / 灯光 / 胎压 / 安全带 / 车门 / 手刹 / 双闪等厂商信号经实车验证 OBD 口不可得，
    /// 已从 UI 与数据模型移除；ACC 卡与音乐卡作为装饰保留（不显示状态真假）。
    private var telltales: [Telltale] {
        let t = model.telemetry
        var list: [Telltale] = []

        if t.milOn == true {
            let n = t.dtcCount ?? 0
            list.append(Telltale(key: "mil", text: n > 0 ? "故障 \(n)" : "故障灯", color: ClusterTheme.amber))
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

// MARK: - 底栏：电量胶囊 | 油量胶囊（中轴镜像），两端为指示灯 / 总里程

/// 两枚能量胶囊**唯一共用**的胶囊外壳（用户定稿：统一用电量/油量那套样式）。
/// 三层玻璃渐变 + 1px 外描边 + 0.6px 内高光。
/// 2026-12-21 方向盘/油门/刹车三信号已按用户要求整体删除，侧边两枚胶囊与对应
/// UI 源文件一并移除，此处只剩两枚能量胶囊，居中且关于屏幕中轴严格镜像。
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

/// 底栏布局（2026-12-21 最终态）：两枚能量胶囊关于屏幕中轴绝对镜像定位，
/// 左端指示灯、右端总里程；不再有方向盘 / 踏板侧件（三信号已删）。
///
/// 「高级感」在这里 = 一套视觉语法，而不是各自为政的补丁：
/// 同高、同圆角、同玻璃渐变、同 1px 内高光、同字号体系、唯一强调色、无呼吸/闪烁动画。
///
/// 所有几何只由**单一 `fs`** 推导，且全栏文字都用这一个字号：
/// 先按底栏高度给自然字号，再按"整行总共需要多少个 fs"用可用宽度反算上限，取两者较小值。
/// 于是窄屏时是**整栏同步缩放**，绝不会出现以前那种
/// 「里程缩到 0.72、胶囊内缩到 0.82、指示灯另算一套」的混杂字号。
/// 尾缀/里程显示不全的根治办法是给足固定槽宽，不是事后缩字。
struct BottomStats: View {
    let items: [Telltale]
    let odoKm: Double?
    let fuelLevel: Double?
    let hvSoc: Double?
    let elecRange: Double?
    let fuelRange: Double?

    var body: some View {
        GeometryReader { geo in
            let h = geo.size.height
            let W = geo.size.width
            // ── 全栏唯一字号 ──
            // 高度上限：字号 24px（原 15×1.6），按放大后底栏高度(≈47)反算系数 0.51。
            // 宽度上限：把整行占宽写成 fs 的倍数后反推，保证窄屏时全栏一起缩、不裁字。
            //   指示灯 6.6 + 里程 8.5 + 两胶囊 (11.4×2 + 间隙 0.42) = 38.32 fs
            let heightFs = max(14, h * 0.51)
            let totalUnits: CGFloat = 6.6 + 8.5 + 11.4 * 2 + 0.42   // = 38.32
            let fs = min(heightFs, W / totalUnits)
            // 用户 2026-12-21：下状态栏**所有文字**统一缩到当前大小的 90%。
            // 只缩字号、不动几何：胶囊宽高 / 槽宽 / 指示条仍按 fs 推导，
            // 于是文字余量更大、更不容易裁，且指示灯/百分比/尾缀/里程依旧严格同字号。
            let textFs = fs * 0.90
            let chipH = fs * 1.40
            let gapMain = fs * 0.42     // 两能量胶囊之间
            let energyW = fs * 11.4
            let dE = gapMain / 2 + energyW / 2
            ZStack {
                // 左：指示灯（只显示已触发的，贴左边界；字号由外部统一注入）
                TelltaleArea(items: items, fontSize: textFs, chipHeight: chipH)
                    .frame(width: fs * 6.6, height: h)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)

                // 右：总里程（贴右边界）。8.5 fs 足够容纳 "147,536 km"，
                // 不再用 minimumScaleFactor 局部缩字号（那会让全栏字号不齐）。
                Text(odoKm.map { Self.km($0) } ?? "—")
                    .font(ClusterTheme.rounded(textFs, .heavy))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .frame(width: fs * 8.5, alignment: .trailing)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)

                // 中式对称美学：两枚胶囊以屏幕中轴为镜做绝对定位。
                energyChip(value: hvSoc.map { Int($0.rounded()) },
                           tail: elecRange.map { "\(Int($0.rounded())) Km" },
                           tint: ClusterTheme.green, fs: fs, textFs: textFs, chipH: chipH)
                    .position(x: W / 2 - dE, y: h / 2)

                energyChip(value: fuelLevel.map { Int($0.rounded()) },
                           tail: fuelRange.map { "\(Int($0.rounded())) Km" },
                           tint: Color(red: 1.0, green: 0.35, blue: 0.28), fs: fs, textFs: textFs, chipH: chipH)
                    .position(x: W / 2 + dE, y: h / 2)
            }
        }
        .lineLimit(1)
    }

    /// 一条电量/油量：数值 + 渐变条 + 续航尾缀。
    /// **左右两段严格等宽（各 4.0 fs）、文字段内居中、字号与全栏一致为 `fs`**：
    /// 内容总宽 4.0 + 0.24 + 1.9 + 0.24 + 4.0 = 10.38 fs，
    /// 在 11.4 fs 的壳内由 frame 自动居中留白 0.51 fs，于是指示条中心
    /// 恰好落在胶囊中心（0.51 + 4.0 + 0.24 + 1.9/2 = 5.70 = 11.4/2）。
    /// 4.0 fs 的槽宽按 "670 Km" / "100%" 的实际字宽给足，故不需要局部缩字号。
    private func energyChip(value: Int?, tail: String?, tint: Color,
                            fs: CGFloat, textFs: CGFloat, chipH: CGFloat) -> some View {
        return ClusterChipShell(width: fs * 11.4, height: chipH) {
            HStack(spacing: fs * 0.24) {
                Text(value.map { "\($0)%" } ?? "—")
                    .font(ClusterTheme.rounded(textFs, .heavy))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .frame(width: fs * 4.0, alignment: .center)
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
                    .frame(width: fs * 4.0, alignment: .center)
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

