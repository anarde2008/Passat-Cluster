import Foundation

enum OBDLinkError: LocalizedError, Equatable {
    case bluetoothUnavailable(String)
    case notConnected
    case connectTimeout
    case connectFailed(String)
    case noWriteCharacteristic
    case writeFailed(String)
    case commandTimeout(String)
    case protocolError(String)
    case adapterInitFailed(String)

    var errorDescription: String? {
        switch self {
        case .bluetoothUnavailable(let s): return "蓝牙不可用（\(s)）"
        case .notConnected: return "适配器未连接"
        case .connectTimeout: return "连接超时（请确认适配器已插入 OBD 口、车辆已上电）"
        case .connectFailed(let s): return "连接失败：\(s)"
        case .noWriteCharacteristic: return "该设备没有可写的 GATT 特征，可能不是 ELM327 适配器"
        case .writeFailed(let s): return "写入失败：\(s)"
        case .commandTimeout(let c): return "指令超时：\(c)"
        case .protocolError(let s): return "协议错误：\(s)"
        case .adapterInitFailed(let s): return "适配器初始化失败：\(s)"
        }
    }
}

/// 字节链路抽象：真实 BLE 适配器与模拟器都实现它，上层 ELM327Session 不关心底层。
@MainActor
protocol OBDByteLink: AnyObject {
    var onData: (@MainActor (Data) -> Void)? { get set }
    func write(_ data: Data) async throws
}
