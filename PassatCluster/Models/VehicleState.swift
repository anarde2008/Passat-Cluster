import Foundation

/// 一条实时读数（带时间戳，用于判断数据是否“过期”）。
struct Sample: Equatable {
    let value: Double
    let time: Date
}

/// 标准 OBD-II 遥测聚合。只用真正从 ECU 读到的数据，没读到的就是 nil。
struct Telemetry: Equatable {
    var samples: [UInt8: Sample] = [:]
    /// 本次连接后由车速积分得到的行程（km），不是车机里程。
    var tripKm: Double = 0
    /// 本次行程累计用时（s），与 tripKm 一起用于平均车速。
    var tripSeconds: Double = 0

    /// 取一个仍然“新鲜”的读数；超过 fresh 秒未更新就当作无数据。
    func value(_ pid: UInt8, fresh: TimeInterval = 2.0, now: Date = Date()) -> Double? {
        guard let s = samples[pid] else { return nil }
        guard now.timeIntervalSince(s.time) <= fresh else { return nil }
        return s.value
    }

    /// 取最后一次成功读数，不做新鲜度判定（stale-while-revalidate）。
    /// UI 显示层用它保持"最后真实值"：真机 cycle ≈1~1.5s，若用 1.8s 的 fresh 门限，
    /// 偶发一次超时就会让时速在「0」和「—」之间跳一下 —— 即用户反馈的"数字闪烁"。
    /// 数据完整性不受影响：返回的确是 ECU 读到过的值；断连时 telemetry 会被整体清空。
    func last(_ pid: UInt8) -> Double? { samples[pid]?.value }

    func age(_ pid: UInt8, now: Date = Date()) -> TimeInterval? {
        guard let s = samples[pid] else { return nil }
        return now.timeIntervalSince(s.time)
    }

    var speed: Double? { value(0x0D) }
    var rpm: Double? { value(0x0C) }
    var coolant: Double? { value(0x05, fresh: 6) }
    var ambient: Double? { value(0x46, fresh: 15) }
    var fuelLevel: Double? { value(0x2F, fresh: 8) }
    var odometerKm: Double? { value(0xA6, fresh: 15) }

    // MARK: 标准 OBD 直接可得的状态（不是厂商信号）

    /// 故障灯 MIL（`01 01` 首字节 bit7）。样本 value 约定为原始首字节 A。
    var milOn: Bool? {
        guard let v = value(0x01, fresh: 8) else { return nil }
        return (Int(v) & 0x80) != 0
    }

    /// 已存的故障码数量（`01 01` 首字节低 7 位）。
    var dtcCount: Int? {
        guard let v = value(0x01, fresh: 8) else { return nil }
        return Int(v) & 0x7F
    }

    /// 冷却液温度是否过高（≥105°C 触发告警）。
    var coolantHigh: Bool? {
        coolant.map { $0 >= 105 }
    }
}

/// ACC 状态（来源：厂商专有信号；标准 OBD 没有）。
/// 注意：本车（豪华版）只有 ACC，没有车道居中（LCC），界面不做任何“居中/车道保持”表达。
enum ACCState: String, Equatable {
    case off = "关闭"
    case standby = "待机"
    case active = "介入"
}

/// 变速箱挡位 P/R/N/D（来源：厂商专有信号；标准 OBD 没有挡位 PID）。
/// D 挡下的数字挡位（1...6）另行由 `gearNumber` 给出，显示成 D1...D6。
enum GearPosition: String, Equatable {
    case P, R, N, D
}

/// 非标准 OBD 的车辆信号（转向灯 / ACC / 挡位 / 混动电量 / 灯光 / 告警等）。
/// 所有字段默认 nil = 尚未接入 / 未知。UI 规则：**未触发的指示灯不显示**，不编造、不显示成熄灭。
struct VendorSignals: Equatable {
    // ACC
    var acc: ACCState? = nil
    /// ACC 设定车速（km/h）
    var accSetSpeed: Double? = nil
    /// ACC 跟车距离档（1...5，1 最近）
    var accGapLevel: Int? = nil
    // 传动 / 混动
    /// 变速箱挡位 P/R/N/D（厂商信号，探测到后接入）
    var gearPosition: GearPosition? = nil
    /// D 挡下的数字挡位 1...6（模拟由车速推算；真车由厂商信号给出）
    var gearNumber: Int? = nil
    /// 倒车状态：用于无明确挡位信号时按状态推断 R 挡
    var isReversing: Bool? = nil
    /// 高压电池剩余电量 %
    var hvSoc: Double? = nil
    /// 纯电续航 km
    var elecRange: Double? = nil
    /// 燃油续航 km（仪表 22 1008 raw×670/563，随油量动态变化）
    var fuelRange: Double? = nil
    /// 自动驻车（Auto Hold）激活：停车保持时点亮，起步自动解除
    var autoHold: Bool? = nil
    /// 刹车踏板行程 0...100（7E0→7E8 22 105D 实车定表；nil 显示 —，不造假）
    var brakePedal: Double? = nil
    /// 方向盘转角（度，右为正；712→77C 22 1812 实车定表）
    var steeringAngle: Double? = nil

    static let unknown = VendorSignals()

    /// 中央挡位胶囊显示文本：
    /// - 明确挡位信号优先：P/R/N 显示字母，D 显示 D1...D6；
    /// - 无挡位信号但有倒车信号 → R；
    /// - 都没有 → nil（UI 显示「—」，不编造）。
    var displayGear: String? {
        if let pos = gearPosition {
            switch pos {
            case .P, .R, .N: return pos.rawValue
            case .D: return gearNumber.map { "D\($0)" } ?? "D"
            }
        }
        if isReversing == true { return "R" }
        return gearNumber.map { "D\($0)" }
    }
}

struct DiscoveredDevice: Identifiable, Equatable, Sendable {
    let id: UUID
    let name: String
    let rssi: Int
    let isLikely: Bool
}
