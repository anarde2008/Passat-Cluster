import Foundation
import SwiftUI
import Combine
import CoreBluetooth
import UIKit
import MediaPlayer

// MARK: - 排版验收测试包开关（当前为正式版：isOn = false）

/// `isOn = true` 编译出来的是「固定虚拟数据」测试包：
/// 启动即把仪表盘上每一个显示槽位填满，数值恒定不变，方便截图核对
/// 「下状态栏文字是否同大小 / 尾缀与总里程有没有被裁」。
/// 不扫描蓝牙、不启动 ELM327 轮询、不刷新手机电量与媒体信息，
/// 因此画面不会因为真值变化而闪烁，也不会出现偶然的「—」。
/// 当前正式版 `isOn = false`：正常扫描 / 连接蓝牙、启动 ELM327 轮询、读取真实车辆数据。
private enum DemoBuild {
    static let isOn = false

    /// 总里程：用户指定值，显示为 "147,500 km"，用于验证 8.5fs 槽宽是否裁字。
    static let odoKm: Double = 147500

    /// 标准 PID 槽位（key = PID，value = 解码后的物理量）。
    /// 0x01 故意给 0x82：MIL 亮 + 2 个故障码 → 左下指示灯有文字，
    /// 可与两枚胶囊、总里程直接比字号（指示灯是下状态栏统一字号体系的一环）。
    static func samples() -> [UInt8: Double] {
        [
            0x01: 0x82,      // 故障灯：MIL 亮 + 2 个故障码
            0x0D: 68,        // 车速 km/h
            0x0C: 2380,      // 转速 rpm
            0x2F: 90.58,     // 油量 %（45.29L ÷ 50L 口径）
            0x46: 8,         // 车外温度 °C
            0xA6: odoKm      // 总里程 km
        ]
    }

    /// 厂商信号：两枚胶囊的数值 + 尾缀。
    /// 左尾缀 "42 Km"、右尾缀 "670 Km"（最长尾缀），一起压满 4.0fs 槽宽验收裁切。
    static func vendor() -> VendorSignals {
        var v = VendorSignals()
        v.gearPosition = .D
        v.gearNumber = 4            // 表盘显示 D4
        v.hvSoc = 78               // 电量胶囊 "78%" / 尾缀 "42 Km"
        v.elecRange = 42
        v.fuelRange = 670          // 油量胶囊取 0x2F → "91%" / 尾缀 "670 Km"
        v.autoHold = false
        return v
    }

    static func phone() -> PhoneStatus {
        PhoneStatus(batteryPercent: 87, isCharging: false, isLowPower: false)
    }

    /// -55 dBm → 蓝牙信号格 4 格满格，方便看颜色与阶梯设计。
    static let rssi = -55

    static func nowPlaying() -> NowPlayingInfo {
        NowPlayingInfo(title: "晴天", artist: "周杰伦", album: "叶惠美",
                       lyricLine: "说不上为什么", artwork: nil, isPlaying: true)
    }

    static func telemetry() -> Telemetry {
        let now = Date()
        var t = Telemetry()
        for (pid, value) in samples() {
            t.samples[pid] = Sample(value: value, time: now)
        }
        return t
    }
}

@MainActor
final class AppModel: ObservableObject {

    enum Mode: Equatable {
        case idle
        case connecting
        case real
        case mock
        case failed(String)

        var label: String {
            switch self {
            case .idle: return "未连接"
            case .connecting: return "连接中…"
            case .real: return "已连接"
            case .mock: return "演示模式（模拟数据）"
            case .failed(let msg): return "异常：\(msg)"
            }
        }
    }

    // 运行状态
    @Published private(set) var mode: Mode = .idle
    @Published private(set) var telemetry = Telemetry()
    @Published private(set) var vendor = VendorSignals.unknown
    @Published private(set) var vin: String?
    @Published private(set) var adapterInfo = ""
    @Published private(set) var supportedPIDs: Set<UInt8> = []
    @Published private(set) var rateHz: Double = 0
    @Published private(set) var lastError: String?

    // 设备侧状态（手机电量/充电态、BLE 信号强度、指令往返延迟）
    @Published private(set) var phone = PhoneStatus.snapshot()
    @Published private(set) var rssi: Int?
    @Published private(set) var linkLatency: TimeInterval?
    /// 系统 Now Playing（MediaRemote 优先：CarPlay 下 Everplay 等任意播放器；回退系统「音乐」App）
    @Published private(set) var nowPlaying = NowPlayingInfo.empty
    /// 媒体链路诊断（连接页可见）：区分"第三方 App 没上报 Now Playing"与"我们 key 解析失败"。
    @Published private(set) var mediaDiagnostic = "MediaRemote：尚未查询"

    // BLE 扫描状态（由 ble 转发，供连接页直接观察）
    @Published private(set) var bleState: CBManagerState = .unknown
    @Published private(set) var devices: [DiscoveredDevice] = []
    @Published private(set) var bleError: String?
    @Published private(set) var bleConnectedName: String?
    @Published private(set) var isScanning = false

    // 页面开关
    @Published var showConnectSheet = false
    @Published var showProbe = false
    @Published var showSettings = false

    // 圆盘配色：默认按日期每日随机；当日手动换色后记住（跨日自动失效）
    @Published private(set) var themeOverrideIndex: Int?
    @Published private(set) var themeOverrideDay: Int = 0
    private static let themeOverrideKey = "dialThemeOverride"

    let ble = BLEOBDTransport()
    private(set) var session: ELM327Session?
    private let nowPlayingService = NowPlayingService()

    private var sim: SimulatedTransport?
    private var pollTask: Task<Void, Never>?
    private var vendorTask: Task<Void, Never>?
    private var scanTimeoutTask: Task<Void, Never>?
    private var phoneTask: Task<Void, Never>?
    /// 测试包专用：定时给静态样本续时间戳，避免 fresh 门限把已填的槽位刷成「—」。
    private var demoTask: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()
    private var isMock = false
    private var probePaused = false
    private var lastTripTime: Date?
    private var lastTripSpeed: Double = 0

    /// 长按圆盘触发的自动连接流程：扫描 → 发现 IOS-Vlink → 自动连接。
    private var autoConnectTask: Task<Void, Never>?
    private var autoConnectAttempted = false

    init() {
        ble.onUnexpectedDisconnect = { [weak self] in
            self?.handleUnexpectedDisconnect()
        }
        // Combine 的 $ Published.sink 订阅瞬间就会推送当前值（rssi = nil），
        // 且回调里用 Task 异步派发 —— 测试包 startDemoFill() 注入 -55 dBm 后会被这个
        // nil 覆盖，正是测试版「信号格全是灰的」根因。测试包统一忽略 BLE 状态转发。
        ble.$devices.sink { [weak self] list in
            guard !DemoBuild.isOn else { return }
            Task { @MainActor in
                guard let self else { return }
                self.devices = list
                self.autoConnectIfFound(in: list)
            }
        }.store(in: &cancellables)
        ble.$bleState.sink { [weak self] state in
            guard !DemoBuild.isOn else { return }
            Task { @MainActor in self?.bleState = state }
        }.store(in: &cancellables)
        ble.$lastError.sink { [weak self] err in
            guard !DemoBuild.isOn else { return }
            Task { @MainActor in self?.bleError = err }
        }.store(in: &cancellables)
        ble.$isConnected.sink { [weak self] connected in
            guard !DemoBuild.isOn else { return }
            Task { @MainActor in
                self?.bleConnectedName = connected ? self?.ble.connectedName : nil
            }
        }.store(in: &cancellables)
        ble.$rssi.sink { [weak self] value in
            guard !DemoBuild.isOn else { return }
            Task { @MainActor in self?.rssi = value }
        }.store(in: &cancellables)

        if let saved = UserDefaults.standard.dictionary(forKey: Self.themeOverrideKey) as? [String: Int],
           let day = saved["day"], let idx = saved["index"] {
            themeOverrideDay = day
            themeOverrideIndex = idx
        }
    }

    // MARK: - 圆盘配色（每日随机 / 当日手动切换）

    func palette(for date: Date) -> DialPalette {
        let key = DialPalette.dayKey(for: date)
        if let idx = themeOverrideIndex, themeOverrideDay == key {
            return DialPalette.all[idx % DialPalette.all.count]
        }
        return DialPalette.daily(for: date)
    }

    /// 轻点圆盘：切到下一个配色（只对当天生效，次日恢复按日期随机）
    func cyclePalette(for date: Date) {
        let key = DialPalette.dayKey(for: date)
        let next = (palette(for: date).id + 1) % DialPalette.all.count
        themeOverrideIndex = next
        themeOverrideDay = key
        UserDefaults.standard.set(["day": key, "index": next], forKey: Self.themeOverrideKey)
    }

    func onAppear() {
        // 测试包：只注入固定虚拟数据，不激活蓝牙、不申请媒体权限、不启动任何轮询。
        if DemoBuild.isOn {
            startDemoFill()
            return
        }
        ble.activate()
        UIDevice.current.isBatteryMonitoringEnabled = true
        phone = PhoneStatus.snapshot()
        // 实质修复（2026-12-21）：MediaRemote 框架能加载，但受 entitlement 门禁，
        // 实际拿不到第三方 App 的歌名；回退链路（系统「音乐」App）**必须**申请媒体库权限。
        // 旧代码只在框架加载失败时才申请，而框架一直加载成功 → 回退链路从未生效，
        // 音乐卡因此永远停在占位内容。
        if MPMediaLibrary.authorizationStatus() == .notDetermined {
            MPMediaLibrary.requestAuthorization { _ in }
        }
        if phoneTask == nil {
            phoneTask = Task { [weak self] in
                while !Task.isCancelled {
                    // 媒体信息 0.5s 一刷（原 1s）：切歌后更快反映到卡片上，成本仅一次私有 API 查询。
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    guard let self else { return }
                    self.phone = PhoneStatus.snapshot()
                    self.nowPlaying = await self.nowPlayingService.refresh()
                    self.mediaDiagnostic = self.nowPlayingService.diagnostic
                }
            }
        }
    }

    var isRealMode: Bool { mode == .real }
    var isMockMode: Bool { mode == .mock }
    var supportedDataPIDs: Set<UInt8> { supportedPIDs.subtracting(PIDCatalog.maskPIDs) }

    // MARK: - 扫描

    func startScan() {
        guard !DemoBuild.isOn else { return }   // 测试包不做任何蓝牙动作
        guard mode != .connecting else { return }
        ble.startScan()
        isScanning = true
        scanTimeoutTask?.cancel()
        scanTimeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 12_000_000_000)
            guard !Task.isCancelled else { return }
            self?.stopScan()
        }
    }

    func stopScan() {
        ble.stopScan()
        isScanning = false
        scanTimeoutTask?.cancel()
        scanTimeoutTask = nil
    }

    // MARK: - 长按圆盘：自动扫描并连接 IOS-Vlink

    /// 由圆盘长按 0.6s 触发：打开连接页 → 自动扫描 → 发现名为 IOS-Vlink 的适配器后自动连接。
    /// 已连接真实适配器时直接打开连接页查看，不重复连接。
    func startAutoConnectFlow() {
        showProbe = false
        showConnectSheet = true
        // 测试包里长按圆盘只打开连接页看诊断，不扫描、不自动连蓝牙。
        if DemoBuild.isOn { return }
        if isRealMode {
            // 已连着就只展示连接页，不做任何扫描/重连
            autoConnectTask?.cancel()
            autoConnectTask = nil
            return
        }
        autoConnectAttempted = false
        startScan()

        // 超时保护：与 startScan() 的 12s 自动停扫对齐（留 0.5s 让停扫先落地）。
        // 旧值 20s 会造成 8 秒空窗：扫描已停、连接页显示未扫描，错误提示却迟迟不来。
        // 连接页保持打开供手动选择。
        autoConnectTask?.cancel()
        autoConnectTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 12_500_000_000)
            guard !Task.isCancelled else { return }
            guard let self else { return }
            self.autoConnectTask = nil
            if !self.autoConnectAttempted {
                self.lastError = "没有发现名为 IOS-Vlink 的适配器，请确认已插好并通电"
            }
        }
    }

    /// 扫描设备列表变化时调用：发现名字含 "IOS-Vlink" 的设备即自动连接一次。
    private func autoConnectIfFound(in list: [DiscoveredDevice]) {
        guard autoConnectTask != nil, !autoConnectAttempted else { return }
        guard let target = list.first(where: {
            $0.name.localizedCaseInsensitiveContains("ios-vlink")
        }) else { return }

        autoConnectAttempted = true
        autoConnectTask?.cancel()
        autoConnectTask = nil
        connect(to: target)
        // 连接页无需停留：连接过程与结果都在仪表盘上体现。
        showConnectSheet = false
    }

    // MARK: - 真实适配器连接

    func connect(to device: DiscoveredDevice) {
        guard mode != .connecting else { return }
        stopScan()
        stopPolling()
        teardownLink()
        probePaused = false
        mode = .connecting
        lastError = nil
        Task { [weak self] in
            guard let self else { return }
            do {
                try await self.ble.connect(to: device)
                guard self.mode == .connecting else { return }
                self.mode = .real
                self.beginSession(link: self.ble, mock: false)
            } catch {
                guard self.mode == .connecting else { return }
                let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                self.mode = .failed(msg)
                self.lastError = msg
            }
        }
    }

    func disconnect() {
        // 测试包不允许被连接页的「断开当前连接」清空：重新填满，保证随时可看排版。
        if DemoBuild.isOn {
            startDemoFill()
            return
        }
        stopPolling()
        teardownLink()
        probePaused = false
        sim?.stop()
        sim = nil
        isMock = false
        mode = .idle
        vendor = .unknown
        linkLatency = nil
    }

    // MARK: - 演示模式 / 排版验收测试包

    /// 把仪表盘上所有显示槽位一次性填满固定虚拟数据（测试包专用）。
    /// 与 `startMock()` 的区别：后者跑 SimulatedTransport 动态驾驶曲线，数值一直在变，
    /// 无法稳定核对字号与裁切；这里所有数值恒定，且不使用蓝牙/ELM327 链路。
    private func startDemoFill() {
        demoTask?.cancel()
        demoTask = nil

        mode = .mock
        lastError = nil
        telemetry = DemoBuild.telemetry()
        vendor = DemoBuild.vendor()
        phone = DemoBuild.phone()
        rssi = DemoBuild.rssi
        nowPlaying = DemoBuild.nowPlaying()
        vin = "LSVAA2187L2000001"
        adapterInfo = "排版验收测试包 · 固定虚拟数据（未连接蓝牙）"
        supportedPIDs = Set(DemoBuild.samples().keys).union([0x00, 0x20, 0x40, 0x60, 0x80, 0xA0])
        rateHz = 2.4
        linkLatency = 0.12
        bleConnectedName = "IOS-Vlink（虚拟）"
        mediaDiagnostic = "测试包：媒体卡为固定虚拟数据；未连接蓝牙，也未查询 MediaRemote。"

        // Telemetry.value(_:fresh:) / 故障灯用时间戳判新鲜度，静态样本若不续期，
        // 8 秒后指示灯就会消失。每 0.5s 只刷新时间戳，数值一字不变。
        demoTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 500_000_000)
                guard let self, !Task.isCancelled else { return }
                self.telemetry = DemoBuild.telemetry()
            }
        }
    }

    func startMock() {
        if DemoBuild.isOn {
            startDemoFill()
            return
        }
        stopScan()
        stopPolling()
        teardownLink()
        probePaused = false

        let s = SimulatedTransport()
        sim = s
        s.start()
        mode = .mock
        lastError = nil
        beginSession(link: s, mock: true)

        vendorTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 70_000_000)
                guard let self, !Task.isCancelled else { return }
                if let s = self.sim {
                    self.vendor = s.vendor
                    self.telemetry.tripKm = s.tripKm
                    self.telemetry.tripSeconds = s.tripSeconds
                    self.telemetry.samples[0xA6] = Sample(value: 43210.5 + s.tripKm, time: Date())
                }
            }
        }
    }

    // MARK: - 会话

    private func beginSession(link: OBDByteLink, mock: Bool) {
        let s = ELM327Session(link: link)
        session = s
        isMock = mock
        telemetry = Telemetry()
        vendor = .unknown
        vin = nil
        adapterInfo = ""
        supportedPIDs = []
        rateHz = 0
        lastError = nil
        lastTripTime = nil
        lastTripSpeed = 0
        VendorTelemetryService.shared.reset()
        pollTask = Task { [weak self] in
            await self?.runSession(s)
        }
    }

    private func runSession(_ s: ELM327Session) async {
        do {
            try await s.initialize()
        } catch {
            if Task.isCancelled { return }
            failSession(error)
            return
        }
        if Task.isCancelled { return }
        adapterInfo = s.adapterVersion + " · " + s.protocolDescription

        if let raw = try? await s.send("0902", timeout: 4.0) {
            vin = ELMResponseParser.parseMode09VIN(raw)
        }
        if Task.isCancelled { return }

        let sup = await TelemetryService.shared.discoverSupported(session: s)
        if Task.isCancelled { return }
        guard !sup.isEmpty else {
            failSession(OBDLinkError.adapterInitFailed("车辆无 OBD 响应（0100 无数据）。请确认点火开关在 ON 且适配器插紧"))
            return
        }
        supportedPIDs = sup
        startPolling(s)
    }

    private func startPolling(_ s: ELM327Session) {
        let sup = supportedPIDs
        pollTask = Task { [weak self] in
            let fatal = await TelemetryService.shared.poll(
                session: s,
                supported: sup,
                onSamples: { [weak self] (samples: [TelemetryService.SampleBatch]) in
                    self?.handleSamples(samples)
                },
                onCycle: { [weak self] (dt: TimeInterval) in
                    guard let self else { return }
                    let hz = 1.0 / max(dt, 0.001)
                    self.rateHz = self.rateHz == 0 ? hz : (self.rateHz * 0.8 + hz * 0.2)
                    self.linkLatency = s.lastLatency
                },
                onVendor: { [weak self] (snap: VendorTelemetryService.Snapshot) in
                    self?.applyVendor(snap)
                }
            )
            if let fatal, !Task.isCancelled {
                self?.failSession(fatal)
            }
        }
    }

    /// 把 UDS 读到的厂商信号映射到 UI 已有字段。
    ///
    /// 新鲜度策略（2026-12-21 重构）：**慢信号不再用 fresh 门限判 nil**。
    /// 旧实现按"预计读取周期"给每个字段设死门限，一旦真机 cycle 变长或某轮读取失败，
    /// 字段就在有值和 nil 之间来回跳 —— 纯电续航空白、油量空白、数字闪烁都源于此。
    /// 现在慢信号直接消费累计快照的最后成功值（stale-while-revalidate），
    /// 只有断连/会话失败时整体清空 vendor+telemetry，才不会显示陈旧值。
    /// 实时信号（挡位/方向盘/刹车）保留宽松门限，避免链路异常时指针卡死。
    private func applyVendor(_ snap: VendorTelemetryService.Snapshot) {
        let now = Date()
        if let ambient = snap.ambientC {
            telemetry.samples[0x46] = Sample(value: ambient, time: now)
        }
        if let fuel = snap.fuelPct {
            telemetry.samples[0x2F] = Sample(value: fuel, time: now)
        }
        var v = vendor
        v.hvSoc = snap.hvSoc
        v.elecRange = snap.evRangeKm
        v.fuelRange = snap.fuelRangeKm
        // 挡位：隔轮读取，8s 门限容忍多次偶发失败，不闪断。
        v.gearPosition = snap.fresh("gear", within: 8, now: now) ? snap.gear : nil
        vendor = v
    }

    /// 一轮标准 PID 读数一次性落地：先在本地副本上算完，只触发一次 @Published 刷新。
    private func handleSamples(_ samples: [TelemetryService.SampleBatch]) {
        guard !samples.isEmpty else { return }
        let now = Date()
        var t = telemetry
        for s in samples {
            t.samples[s.pid] = Sample(value: s.value, time: now)
        }
        if let speed = samples.first(where: { $0.pid == 0x0D })?.value {
            if let last = lastTripTime {
                let dt = now.timeIntervalSince(last)
                if dt > 0, dt < 2.0 {
                    t.tripKm += (speed + lastTripSpeed) / 2.0 / 3600.0 * dt
                    t.tripSeconds += dt
                }
            }
            lastTripTime = now
            lastTripSpeed = speed
        }
        telemetry = t
    }

    private func failSession(_ error: Error) {
        let msg = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        stopPolling()
        session?.invalidate()
        session = nil
        if !isMock { ble.disconnect() }
        sim?.stop()
        sim = nil
        isMock = false
        mode = .failed(msg)
        lastError = msg
        linkLatency = nil
        // 慢信号改为保持最后成功值后，断连必须整体清空，否则界面会停在陈旧数据上。
        vendor = .unknown
        telemetry = Telemetry()
    }

    private func handleUnexpectedDisconnect() {
        guard mode == .real else { return }
        stopPolling()
        session?.invalidate()
        session = nil
        mode = .failed("适配器连接已断开")
        lastError = "适配器连接已断开"
        linkLatency = nil
        vendor = .unknown
        telemetry = Telemetry()
    }

    private func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
        vendorTask?.cancel()
        vendorTask = nil
    }

    private func teardownLink() {
        session?.invalidate()
        session = nil
        if let s = sim { s.stop() }
        sim = nil
        if ble.isConnected { ble.disconnect() }
    }

    // MARK: - 诊断探测（Probe）

    /// 暂停轮询并把会话交给探测页独占。返回 nil 表示当前不是真实连接或已在探测中。
    func beginProbe() async -> ELM327Session? {
        guard mode == .real, let s = session, !probePaused else { return nil }
        probePaused = true
        pollTask?.cancel()
        await pollTask?.value
        pollTask = nil
        guard mode == .real, session === s else {
            probePaused = false
            return nil
        }
        return s
    }

    /// 探测页关闭后恢复轮询。
    func endProbe() {
        guard probePaused else { return }
        probePaused = false
        guard mode == .real, let s = session, pollTask == nil else { return }
        startPolling(s)
    }
}
