import Foundation
import Combine
import CoreBluetooth

/// Vgate iCar Pro 2S（广播名 "IOS-Vlink"）的 BLE 链路。
/// 社区实测的 GATT：Service 18F0 / Notify(Read) 2AF0 / Write 2AF1。
/// 为了兼容同系列不同固件，这里优先匹配已知 UUID，同时支持“任意带 write+notify 的服务”自动探测。
@MainActor
final class BLEOBDTransport: NSObject, ObservableObject, OBDByteLink {

    @Published private(set) var bleState: CBManagerState = .unknown
    @Published private(set) var devices: [DiscoveredDevice] = []
    @Published private(set) var isConnected = false
    @Published private(set) var connectedName: String?
    /// 连接后的 BLE 信号强度（dBm），每秒读一次；断开为 nil。
    @Published private(set) var rssi: Int?
    @Published var lastError: String?

    var onData: (@MainActor (Data) -> Void)?
    var onUnexpectedDisconnect: (@MainActor () -> Void)?

    private var central: CBCentralManager?
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var deviceRecords: [UUID: DiscoveredDevice] = [:]

    private var peripheral: CBPeripheral?
    private var writeChar: CBCharacteristic?
    private var notifyChar: CBCharacteristic?

    private var connectCont: CheckedContinuation<Void, Error>?
    private var connectTimeoutTask: Task<Void, Never>?
    private var rssiTask: Task<Void, Never>?
    private var pendingServiceCount = 0
    private var chosenWrite: CBCharacteristic?
    private var chosenNotify: CBCharacteristic?
    private var userInitiatedDisconnect = false

    // MARK: - 生命周期

    func activate() {
        if central == nil {
            // queue = nil -> BLE 回调固定投递到主队列，MainActor.assumeIsolated 安全。
            central = CBCentralManager(delegate: self, queue: nil)
        }
    }

    // MARK: - 扫描

    func startScan() {
        activate()
        guard let central else { return }
        guard central.state == .poweredOn else {
            lastError = "蓝牙未就绪：\(Self.stateText(central.state))"
            return
        }
        lastError = nil
        central.stopScan()
        devices = []
        deviceRecords = [:]
        peripherals = [:]
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
    }

    func stopScan() {
        central?.stopScan()
    }

    // MARK: - 连接

    func connect(to device: DiscoveredDevice) async throws {
        activate()
        guard let central else { throw OBDLinkError.bluetoothUnavailable("未初始化") }
        guard central.state == .poweredOn else {
            throw OBDLinkError.bluetoothUnavailable(Self.stateText(central.state))
        }
        guard let p = peripherals[device.id] else { throw OBDLinkError.connectFailed("设备已不在扫描列表，请重新扫描") }

        central.stopScan()
        if isConnected || peripheral != nil { disconnectInternal(userInitiated: true) }
        resetConnectionState()

        userInitiatedDisconnect = false
        peripheral = p
        p.delegate = self

        connectTimeoutTask?.cancel()
        connectTimeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 12_000_000_000)
            guard !Task.isCancelled else { return }
            self?.connectDidTimeout()
        }

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            self.connectCont = cont
            central.connect(p, options: nil)
        }
    }

    func disconnect() {
        disconnectInternal(userInitiated: true)
    }

    private func disconnectInternal(userInitiated: Bool) {
        userInitiatedDisconnect = userInitiated
        connectTimeoutTask?.cancel()
        connectTimeoutTask = nil

        if let cont = connectCont {
            connectCont = nil
            cont.resume(throwing: OBDLinkError.notConnected)
        }
        if let central, let p = peripheral {
            central.cancelPeripheralConnection(p)
        }
        peripheral = nil
        resetConnectionState()
        isConnected = false
        connectedName = nil
    }

    private func resetConnectionState() {
        rssiTask?.cancel()
        rssiTask = nil
        rssi = nil
        writeChar = nil
        notifyChar = nil
        chosenWrite = nil
        chosenNotify = nil
        pendingServiceCount = 0
    }

    /// 连接后每秒主动 readRSSI()（CoreBluetooth 连接建立后不会自动持续推送，需手动轮询）。
    private func startRSSIPolling() {
        rssiTask?.cancel()
        rssiTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, self.isConnected, let p = self.peripheral else { return }
                p.readRSSI()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    private func connectDidTimeout() {
        guard let cont = connectCont else { return }
        connectCont = nil
        connectTimeoutTask = nil
        if let central, let p = peripheral { central.cancelPeripheralConnection(p) }
        peripheral = nil
        resetConnectionState()
        cont.resume(throwing: OBDLinkError.connectTimeout)
    }

    // MARK: - 写数据

    func write(_ data: Data) async throws {
        guard isConnected, let p = peripheral, let ch = writeChar else {
            throw OBDLinkError.notConnected
        }
        let useWithResponse = ch.properties.contains(.write)
        let type: CBCharacteristicWriteType = useWithResponse ? .withResponse : .withoutResponse
        let negotiated = p.maximumWriteValueLength(for: type)
        let maxLen = max(20, negotiated)

        var offset = 0
        while offset < data.count {
            let end = min(offset + maxLen, data.count)
            let chunk = data.subdata(in: offset..<end)
            if type == .withoutResponse {
                var waitedMs = 0
                while !p.canSendWriteWithoutResponse && waitedMs < 600 {
                    try await Task.sleep(nanoseconds: 15_000_000)
                    waitedMs += 15
                }
            }
            p.writeValue(chunk, for: ch, type: type)
            offset = end
        }
    }

    // MARK: - 内部：发现与选择特征

    private func handleDiscovery(id: UUID, name: String, rssi: Int, serviceUUIDs: [String]) {
        guard !name.isEmpty else { return }
        let lower = name.lowercased()
        let likelyName = ["vlink", "vgate", "icar", "obd", "elm", "vlinker"].contains { lower.contains($0) }
        let likelyService = serviceUUIDs.contains { u in
            u.contains("18F0") || u.contains("FFE0") || u.contains("FFF0") || u.contains("FFE1")
        }
        let rec = DiscoveredDevice(id: id, name: name, rssi: rssi, isLikely: likelyName || likelyService)

        if let old = deviceRecords[id] {
            // 保持位置稳定，只更新 RSSI / 名称
            if old == rec { return }
        }
        deviceRecords[id] = rec
        devices = deviceRecords.values.sorted { a, b in
            if a.isLikely != b.isLikely { return a.isLikely }
            if a.rssi != b.rssi { return a.rssi > b.rssi }
            return a.name < b.name
        }
    }

    private func handleDidConnect(_ p: CBPeripheral) {
        guard p === peripheral else { return }
        p.delegate = self
        p.discoverServices(nil)
    }

    private func handleDiscoverServices(_ p: CBPeripheral, error: Error?) {
        guard p === peripheral else { return }
        if let error {
            failConnect(.connectFailed("发现服务失败：\(error.localizedDescription)"))
            return
        }
        let services = p.services ?? []
        guard !services.isEmpty else {
            failConnect(.connectFailed("设备没有 GATT 服务"))
            return
        }
        resetConnectionState()
        pendingServiceCount = services.count
        for s in services {
            p.discoverCharacteristics(nil, for: s)
        }
    }

    private static func scoreWrite(_ c: CBCharacteristic) -> Int {
        let u = c.uuid.uuidString.uppercased()
        var s = 0
        if u.contains("2AF1") || u.contains("FFF2") || u.contains("FFE1") { s += 100 }
        if u.contains("2AF0") || u.contains("FFF1") { s -= 20 }
        return s
    }

    private static func scoreNotify(_ c: CBCharacteristic) -> Int {
        let u = c.uuid.uuidString.uppercased()
        var s = 0
        if u.contains("2AF0") || u.contains("FFF1") || u.contains("FFE1") { s += 100 }
        if u.contains("2AF1") || u.contains("FFF2") { s -= 20 }
        return s
    }

    private func handleDiscoverCharacteristics(_ p: CBPeripheral, service: CBService, error: Error?) {
        guard p === peripheral else { return }
        if let chars = service.characteristics {
            for c in chars {
                let writable = c.properties.contains(.write) || c.properties.contains(.writeWithoutResponse)
                let notifiable = c.properties.contains(.notify) || c.properties.contains(.indicate)
                if writable {
                    if chosenWrite == nil || Self.scoreWrite(c) > Self.scoreWrite(chosenWrite!) { chosenWrite = c }
                }
                if notifiable {
                    if chosenNotify == nil || Self.scoreNotify(c) > Self.scoreNotify(chosenNotify!) { chosenNotify = c }
                }
            }
        }
        pendingServiceCount -= 1
        guard pendingServiceCount <= 0 else { return }

        guard let w = chosenWrite, let n = chosenNotify else {
            failConnect(.noWriteCharacteristic)
            return
        }
        writeChar = w
        notifyChar = n
        if n.isNotifying {
            completeConnect()
        } else {
            p.setNotifyValue(true, for: n)
        }
    }

    private func handleNotifyState(_ p: CBPeripheral, char: CBCharacteristic, error: Error?) {
        guard p === peripheral, char === notifyChar else { return }
        if let error {
            failConnect(.connectFailed("订阅通知失败：\(error.localizedDescription)"))
            return
        }
        completeConnect()
    }

    private func completeConnect() {
        guard let cont = connectCont else { return }
        connectCont = nil
        connectTimeoutTask?.cancel()
        connectTimeoutTask = nil
        isConnected = true
        connectedName = peripheral?.name ?? "OBD"
        lastError = nil
        startRSSIPolling()
        cont.resume()
    }

    private func failConnect(_ error: OBDLinkError) {
        if let cont = connectCont {
            connectCont = nil
            cont.resume(throwing: error)
        } else {
            lastError = error.localizedDescription
        }
        connectTimeoutTask?.cancel()
        connectTimeoutTask = nil
        if let central, let p = peripheral { central.cancelPeripheralConnection(p) }
        resetConnectionState()
        peripheral = nil
        isConnected = false
        connectedName = nil
    }

    private func handleDidDisconnect(_ p: CBPeripheral, error: Error?) {
        // 忽略已被替换掉的旧外设的迟到断开回调，避免误伤正在进行的新连接
        guard p === peripheral else { return }
        let wasConnected = isConnected
        let unexpected = wasConnected && !userInitiatedDisconnect
        resetConnectionState()
        peripheral = nil
        isConnected = false
        connectedName = nil

        if let cont = connectCont {
            connectCont = nil
            cont.resume(throwing: OBDLinkError.connectFailed(error?.localizedDescription ?? "连接中断"))
        }
        if unexpected {
            onUnexpectedDisconnect?()
        }
    }

    static func stateText(_ s: CBManagerState) -> String {
        switch s {
        case .poweredOn: return "已开启"
        case .poweredOff: return "系统蓝牙已关闭"
        case .unauthorized: return "未授权使用蓝牙（设置 → 隐私 → 蓝牙）"
        case .unsupported: return "设备不支持 BLE"
        case .resetting: return "蓝牙正在重置"
        case .unknown: return "正在初始化"
        @unknown default: return "未知状态"
        }
    }
}

// MARK: - CBCentralManagerDelegate

extension BLEOBDTransport: CBCentralManagerDelegate {

    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        MainActor.assumeIsolated {
            self.bleState = central.state
            if central.state != .poweredOn {
                self.lastError = "蓝牙未就绪：\(Self.stateText(central.state))"
            }
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager,
                                    didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any],
                                    rssi RSSI: NSNumber) {
        let name = peripheral.name ?? (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? ""
        let services = (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? [])
            .map { $0.uuidString.uppercased() }
        let rssi = RSSI.intValue
        let id = peripheral.identifier
        MainActor.assumeIsolated {
            self.peripherals[id] = peripheral
            self.handleDiscovery(id: id, name: name, rssi: rssi, serviceUUIDs: services)
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        MainActor.assumeIsolated { self.handleDidConnect(peripheral) }
    }

    nonisolated func centralManager(_ central: CBCentralManager,
                                    didFailToConnect peripheral: CBPeripheral,
                                    error: Error?) {
        let msg = error?.localizedDescription ?? "未知原因"
        MainActor.assumeIsolated {
            guard peripheral === self.peripheral else { return }
            self.failConnect(.connectFailed(msg))
        }
    }

    nonisolated func centralManager(_ central: CBCentralManager,
                                    didDisconnectPeripheral peripheral: CBPeripheral,
                                    error: Error?) {
        MainActor.assumeIsolated { self.handleDidDisconnect(peripheral, error: error) }
    }
}

// MARK: - CBPeripheralDelegate

extension BLEOBDTransport: CBPeripheralDelegate {

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated { self.handleDiscoverServices(peripheral, error: error) }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral,
                                didDiscoverCharacteristicsFor service: CBService,
                                error: Error?) {
        MainActor.assumeIsolated {
            if let error {
                self.failConnect(.connectFailed("发现特征失败：\(error.localizedDescription)"))
                return
            }
            self.handleDiscoverCharacteristics(peripheral, service: service, error: error)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral,
                                didUpdateNotificationStateFor characteristic: CBCharacteristic,
                                error: Error?) {
        MainActor.assumeIsolated {
            self.handleNotifyState(peripheral, char: characteristic, error: error)
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
        guard error == nil else { return }
        let v = RSSI.intValue
        // 127 / 正数是“读不到”的占位值
        guard v < 0 else { return }
        MainActor.assumeIsolated {
            guard peripheral === self.peripheral else { return }
            self.rssi = v
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral,
                                didUpdateValueFor characteristic: CBCharacteristic,
                                error: Error?) {
        guard error == nil, let data = characteristic.value else { return }
        MainActor.assumeIsolated { self.onData?(data) }
    }
}
