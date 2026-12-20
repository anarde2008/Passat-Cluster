import Foundation
import SwiftUI
import Combine
import CoreBluetooth
import UIKit
import MediaPlayer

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

    // BLE 扫描状态（由 ble 转发，供连接页直接观察）
    @Published private(set) var bleState: CBManagerState = .unknown
    @Published private(set) var devices: [DiscoveredDevice] = []
    @Published private(set) var bleError: String?
    @Published private(set) var bleConnectedName: String?
    @Published private(set) var isScanning = false

    // 页面开关
    @Published var showConnectSheet = false
    @Published var showProbe = false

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
    private var cancellables = Set<AnyCancellable>()
    private var isMock = false
    private var probePaused = false
    private var lastTripTime: Date?
    private var lastTripSpeed: Double = 0

    /// 双击时间触发的自动连接流程：扫描 → 发现 IOS-Vlink → 自动连接。
    private var autoConnectTask: Task<Void, Never>?
    private var autoConnectAttempted = false

    init() {
        ble.onUnexpectedDisconnect = { [weak self] in
            self?.handleUnexpectedDisconnect()
        }
        ble.$devices.sink { [weak self] list in
            Task { @MainActor in
                guard let self else { return }
                self.devices = list
                self.autoConnectIfFound(in: list)
            }
        }.store(in: &cancellables)
        ble.$bleState.sink { [weak self] state in
            Task { @MainActor in self?.bleState = state }
        }.store(in: &cancellables)
        ble.$lastError.sink { [weak self] err in
            Task { @MainActor in self?.bleError = err }
        }.store(in: &cancellables)
        ble.$isConnected.sink { [weak self] connected in
            Task { @MainActor in
                self?.bleConnectedName = connected ? self?.ble.connectedName : nil
            }
        }.store(in: &cancellables)
        ble.$rssi.sink { [weak self] value in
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
        ble.activate()
        UIDevice.current.isBatteryMonitoringEnabled = true
        phone = PhoneStatus.snapshot()
        // MediaRemote 可用时不需要媒体库权限；仅回退到系统「音乐」App 时才申请
        if nowPlayingService.needsMediaLibraryPermission {
            MPMediaLibrary.requestAuthorization { _ in }
        }
        if phoneTask == nil {
            phoneTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    guard let self else { return }
                    self.phone = PhoneStatus.snapshot()
                    self.nowPlaying = await self.nowPlayingService.refresh()
                }
            }
        }
    }

    var isRealMode: Bool { mode == .real }
    var isMockMode: Bool { mode == .mock }
    var supportedDataPIDs: Set<UInt8> { supportedPIDs.subtracting(PIDCatalog.maskPIDs) }

    // MARK: - 扫描

    func startScan() {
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

    // MARK: - 双击时间：自动扫描并连接 IOS-Vlink

    /// 由顶栏时间双击触发：打开连接页 → 自动扫描 → 发现名为 IOS-Vlink 的适配器后自动连接。
    /// 已连接真实适配器时直接打开连接页查看，不重复连接。
    func startAutoConnectFlow() {
        showProbe = false
        showConnectSheet = true
        if isRealMode {
            // 已连着就只展示连接页，不做任何扫描/重连
            autoConnectTask?.cancel()
            autoConnectTask = nil
            return
        }
        autoConnectAttempted = false
        startScan()

        // 超时保护：20 秒内没扫到就停止自动搜索，连接页保持打开供手动选择。
        autoConnectTask?.cancel()
        autoConnectTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 20_000_000_000)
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

    // MARK: - 演示模式

    func startMock() {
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
    /// - 车外温度 / 燃油液位：本车不支持标准 PID 0146/012F，用 UDS DID 值填入对应 samples 槽位，
    ///   UI 现有的 `telemetry.value(0x46/0x2F)` 无需改动即可显示真值。
    /// - SOC / 挡位 / 纯电续航：写入 vendor（VendorSignals），UI 直接消费。
    /// - 未读到的字段保持 nil，UI 继续显示「—」，不造假。
    private func applyVendor(_ snap: VendorTelemetryService.Snapshot) {
        let now = Date()
        // 新鲜度阈值按各字段读取节奏设定（见 VendorTelemetryService.readNext 的轮转频率）：
        // 挡位每轮读→4s；SOC/温度/油量/12V 五轮一轮→15s；纯电续航12轮→30s；方向盘20轮→45s。
        // 读失败或断连时超时写 nil，UI 显示「—」，绝不用旧值冒充实时数据。
        if let ambient = snap.ambientC, snap.fresh("ambientC", within: 15, now: now) {
            telemetry.samples[0x46] = Sample(value: ambient, time: now)
        }
        if let fuel = snap.fuelPct, snap.fresh("fuelPct", within: 15, now: now) {
            telemetry.samples[0x2F] = Sample(value: fuel, time: now)
        }
        var v = vendor
        v.hvSoc = snap.fresh("hvSoc", within: 15, now: now) ? snap.hvSoc : nil
        v.gearPosition = snap.fresh("gear", within: 4, now: now) ? snap.gear : nil
        v.elecRange = snap.fresh("evRangeKm", within: 45, now: now) ? snap.evRangeKm : nil
        v.fuelRange = snap.fresh("fuelRangeKm", within: 15, now: now) ? snap.fuelRangeKm : nil
        // 实时信号：每轮必读，门限放宽到 6s（容忍个别轮读取失败，不闪断）。
        v.steeringAngle = snap.fresh("steeringAngle", within: 6, now: now) ? snap.steeringAngle : nil
        v.brakePedal = snap.fresh("brakePedal", within: 6, now: now) ? snap.brakePedal : nil
        // 电气组：8 轮一轮，门限 15s。
        v.batteryCurrentA = snap.fresh("batteryCurrentA", within: 15, now: now) ? snap.batteryCurrentA : nil
        v.generatorCurrentA = snap.fresh("generatorCurrentA", within: 15, now: now) ? snap.generatorCurrentA : nil
        v.batteryTempC = snap.fresh("batteryTempC", within: 15, now: now) ? snap.batteryTempC : nil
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
    }

    private func handleUnexpectedDisconnect() {
        guard mode == .real else { return }
        stopPolling()
        session?.invalidate()
        session = nil
        mode = .failed("适配器连接已断开")
        lastError = "适配器连接已断开"
        linkLatency = nil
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
