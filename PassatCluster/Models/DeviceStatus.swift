import UIKit

/// 手机侧状态（不是车的数据，但仪表盘本身跑在手机上，断电/没电=仪表失效，所以必须可见）。
struct PhoneStatus: Equatable {
    /// 0...100；模拟器读不到时为 nil（界面显示 "—"）
    var batteryPercent: Int?
    var isCharging = false
    var isLowPower = false

    static func snapshot() -> PhoneStatus {
        let d = UIDevice.current
        let lvl = d.batteryLevel
        let st = d.batteryState
        return PhoneStatus(
            batteryPercent: lvl >= 0 ? Int((lvl * 100).rounded()) : nil,
            isCharging: st == .charging || st == .full,
            isLowPower: ProcessInfo.processInfo.isLowPowerModeEnabled
        )
    }
}

/// BLE 链路信号强度分档（只做显示，不参与任何驾驶判断）。
enum LinkQuality {
    /// RSSI(dBm) → 0...4 格。阈值按 BLE 常见经验：-58 以内满格，-80 以下 1 格。
    static func bars(_ rssi: Int?) -> Int {
        guard let r = rssi else { return 0 }
        if r >= -58 { return 4 }
        if r >= -69 { return 3 }
        if r >= -80 { return 2 }
        return 1
    }
}
