import Foundation
import Combine

/// 模拟一台 2020 款帕萨特 PHEV + ELM327 适配器。
/// 作用：在没接车、甚至没有手机真机的早期阶段，用 iOS 模拟器就能把
/// “BLE 文本协议 → 解析 → 轮询调度 → 仪表盘 UI”整条链路跑通。
/// 它只在演示模式下使用，数据都是模拟值（UI 会明确标注“演示模式”）。
@MainActor
final class SimulatedTransport: NSObject, ObservableObject, OBDByteLink {

    var onData: (@MainActor (Data) -> Void)?
    @Published private(set) var vendor = VendorSignals.unknown
    private(set) var tripKm: Double = 0
    private(set) var tripSeconds: Double = 0

    private var timer: Task<Void, Never>?
    private var running = false
    private var elapsedTotal: Double = 0

    private var speed = 0.0
    private var rpm = 800.0
    private var gear = 1
    private var fuel = 66.0
    private var coolant = 52.0
    private var odoBaseKm = 43210.5

    private let vin = "LSVAA2187L2000001"
    private let gearRatios: [Double] = [0, 7.2, 12.4, 18.5, 25.6, 33.5, 42.0]
    private let supported: Set<UInt8> = [
        0x01, 0x04, 0x05, 0x0B, 0x0C, 0x0D, 0x0F, 0x10, 0x11, 0x1F, 0x21,
        0x2F, 0x33, 0x42, 0x46, 0x49, 0x4D, 0x51, 0x5C, 0xA6
    ]

    // MARK: - 生命周期

    func start() {
        guard !running else { return }
        running = true
        elapsedTotal = 0
        speed = 0; rpm = 800; gear = 1; tripKm = 0; tripSeconds = 0; coolant = 52; fuel = 66
        timer = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 50_000_000)
                self?.tick()
            }
        }
    }

    func stop() {
        running = false
        timer?.cancel()
        timer = nil
    }

    // MARK: - OBDByteLink

    func write(_ data: Data) async throws {
        let cmd = String(decoding: data, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty else { return }
        try await Task.sleep(nanoseconds: 22_000_000)
        let resp = respond(to: cmd.uppercased().replacingOccurrences(of: " ", with: ""))
        onData?(Data((resp + "\r\r>").utf8))
    }

    // MARK: - 模拟驾驶曲线（周期 50 秒）

    private struct Profile {
        var targetSpeed: Double
        var acc: ACCState = .off
        var accSetSpeed: Double? = nil
        var accGapLevel: Int? = nil
        // 挡位（演示循环里覆盖 P/R/N/D，与车辆状态一致）
        var gearPosition: GearPosition? = nil
        var isReversing = false
        var autoHold = false
    }

    private func ease(_ k: Double) -> Double {
        let c = min(max(k, 0), 1)
        return c * c * (3 - 2 * c)
    }

    private func profile(at t: Double) -> Profile {
        let x = t.truncatingRemainder(dividingBy: 50)
        var p = Profile(targetSpeed: 0)
        p.autoHold = x < 3 || (x >= 45.8 && x < 47.5)
        switch x {
        case 0..<3:
            p.targetSpeed = 0
        case 3..<12:
            p.targetSpeed = 54 * ease((x - 3) / 9)
        case 12..<22:
            p.targetSpeed = 54
        case 22..<31:
            p.targetSpeed = 54 + 34 * ease((x - 22) / 9)
            if x >= 23.0 { p.acc = .standby }
            if x >= 25.0 { p.acc = .active }
        case 31..<39:
            p.targetSpeed = 88
            p.acc = .active
        case 39..<47:
            p.targetSpeed = 88 * (1 - ease((x - 39) / 8))
            p.acc = x < 40.5 ? .active : .off
        default:
            p.targetSpeed = 0
        }
        if p.acc != .off { p.accSetSpeed = 80 }
        if p.acc == .active { p.accGapLevel = 3 }

        // 挡位演示（覆盖 P/R/N/D）：停车起步前 P → 短暂倒车 R → 空挡 N → 前进 D → 减速停稳 N → 手刹驻车 P
        if x < 1.2 {
            p.gearPosition = .P
        } else if x < 2.4 {
            p.gearPosition = .R
            p.isReversing = true
            p.targetSpeed = 5                 // 缓慢倒车
        } else if x < 3.0 {
            p.gearPosition = .N
        } else if x < 46.0 {
            p.gearPosition = .D
        } else if x < 47.5 {
            p.gearPosition = .N
        } else {
            p.gearPosition = .P
        }
        return p
    }

    private func tick() {
        guard running else { return }
        let dt = 0.05
        elapsedTotal += dt
        tripSeconds = elapsedTotal
        let p = profile(at: elapsedTotal)

        let prev = speed
        let k = p.targetSpeed > speed ? 0.16 : 0.20
        speed += (p.targetSpeed - speed) * k
        if abs(p.targetSpeed - speed) < 0.12 { speed = p.targetSpeed }
        speed = max(0, speed)

        switch speed {
        case ..<14: gear = 1
        case ..<26: gear = 2
        case ..<40: gear = 3
        case ..<54: gear = 4
        case ..<68: gear = 5
        default: gear = 6
        }

        let accel = (speed - prev) / dt // km/h per s
        var targetRpm: Double
        if speed < 0.8 {
            targetRpm = 800
        } else {
            let base = speed / gearRatios[gear] * 1000
            targetRpm = min(4300, max(950, base + max(0, accel) * 55))
        }
        rpm += (targetRpm - rpm) * 0.22

        coolant = min(90, 52 + elapsedTotal * 0.75)
        tripKm += speed / 3600.0 * dt
        fuel = max(8, 66 - tripKm * 0.035)

        var v = VendorSignals()
        v.autoHold = p.autoHold
        v.acc = p.acc
        v.accSetSpeed = p.accSetSpeed
        v.accGapLevel = p.accGapLevel
        v.gearPosition = p.gearPosition
        v.isReversing = p.isReversing
        v.gearNumber = p.gearPosition == .D ? gear : nil
        v.hvSoc = max(12, 78 - tripKm * 0.35)
        v.elecRange = max(0, 19 - tripKm * 0.12)
        vendor = v
    }

    // MARK: - ELM327 模拟应答

    private func hex2(_ b: UInt8) -> String { String(format: "%02X", b) }
    private func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double { min(max(v, lo), hi) }

    private func respond(to cmd: String) -> String {
        if cmd.hasPrefix("AT") { return respondAT(cmd) }
        if cmd == "0902" { return vinResponse() }
        if cmd.hasPrefix("01") { return respondMode01(cmd.dropFirst(2)) }
        return "?"
    }

    private func respondAT(_ cmd: String) -> String {
        switch cmd {
        case "ATI", "ATZ": return "ELM327 v2.3"
        case "ATDPN": return "A6"
        case "ATDP": return "ISO 15765-4 (CAN 11/500)"
        case "ATRV": return "14.1V"
        default: return "OK"
        }
    }

    private func respondMode01(_ hex: Substring) -> String {
        guard hex.count >= 2, hex.count % 2 == 0 else { return "?" }
        var pids: [UInt8] = []
        var i = hex.startIndex
        while i < hex.endIndex {
            let j = hex.index(i, offsetBy: 2)
            guard let v = UInt8(hex[i..<j], radix: 16) else { return "?" }
            pids.append(v)
            i = j
        }

        // 支持位图
        if pids.count == 1, let base = pids.first, PIDCatalog.maskPIDs.contains(base) {
            var mask: UInt32 = 0
            for k in 0..<32 {
                let pid16 = UInt16(base) + 1 + UInt16(k)
                guard pid16 <= 0xFF else { continue }
                let pid = UInt8(pid16)
                var isSup = supported.contains(pid)
                if k == 31, (0x20...0xA0).contains(pid) {
                    let hasMore = supported.contains { $0 > pid && ($0 & 0xE0) == pid }
                    if hasMore { isSup = true }
                }
                if isSup { mask |= (1 << (31 - k)) }
            }
            return "41 \(hex2(base)) \(hex2(UInt8((mask >> 24) & 0xFF))) \(hex2(UInt8((mask >> 16) & 0xFF))) \(hex2(UInt8((mask >> 8) & 0xFF))) \(hex2(UInt8(mask & 0xFF)))"
        }

        var body = "41"
        var any = false
        for pid in pids {
            guard let data = liveData(pid) else { continue }
            any = true
            body += " " + hex2(pid) + " " + data.map { hex2($0) }.joined(separator: " ")
        }
        return any ? body : "NO DATA"
    }

    private func liveData(_ pid: UInt8) -> [UInt8]? {
        guard supported.contains(pid) else { return nil }
        switch pid {
        case 0x01:
            return [0x00, 0x07, 0x65, 0x00] // MIL 灭，0 个故障码
        case 0x04:
            return [UInt8(clamp((14 + rpm / 95).rounded(), 0, 255))]
        case 0x05:
            return [UInt8(clamp((coolant + 40).rounded(), 0, 255))]
        case 0x0B:
            return [UInt8(clamp((32 + rpm / 130).rounded(), 0, 255))]
        case 0x0C:
            let v = Int(clamp((rpm * 4).rounded(), 0, 65535))
            return [UInt8(v >> 8), UInt8(v & 0xFF)]
        case 0x0D:
            return [UInt8(clamp(speed.rounded(), 0, 255))]
        case 0x0F:
            return [68] // 28°C
        case 0x10:
            let v = Int(clamp(((3.2 + rpm * 0.0045) * 100).rounded(), 0, 65535))
            return [UInt8(v >> 8), UInt8(v & 0xFF)]
        case 0x11:
            return [UInt8(clamp((6 + speed * 0.55 + rpm / 160).rounded(), 0, 255))]
        case 0x1F:
            let v = Int(elapsedTotal + 600) & 0xFFFF
            return [UInt8(v >> 8), UInt8(v & 0xFF)]
        case 0x21:
            return [0x00, 0x00]
        case 0x2F:
            return [UInt8(clamp((fuel * 255 / 100).rounded(), 0, 255))]
        case 0x33:
            return [101]
        case 0x42:
            let v = Int(((14.15 + (speed < 1 ? -0.05 : 0)) * 1000).rounded())
            return [UInt8(v >> 8), UInt8(v & 0xFF)]
        case 0x46:
            return [58] // 18°C
        case 0x49:
            return [UInt8(clamp((8 + speed * 0.6 + rpm / 150).rounded(), 0, 255))]
        case 0x4D:
            return [0x00, 0x0A]
        case 0x51:
            return [1] // 汽油
        case 0x5C:
            return [UInt8(clamp((coolant + 5 + 40).rounded(), 0, 255))]
        case 0xA6:
            let v = Int(((odoBaseKm + tripKm) * 10).rounded()) & 0xFFFFFFFF
            return [UInt8((v >> 24) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)]
        default:
            return nil
        }
    }

    private func vinResponse() -> String {
        let bytes: [UInt8] = [0x49, 0x02, 0x01] + Array(vin.utf8)
        var lines: [String] = []
        var idx = 0
        var frame = 0
        while idx < bytes.count {
            let end = min(idx + 5, bytes.count)
            let part = bytes[idx..<end].map { hex2($0) }.joined(separator: " ")
            lines.append("\(String(frame, radix: 16).uppercased()): " + part)
            idx = end
            frame += 1
        }
        return lines.joined(separator: "\r")
    }
}
