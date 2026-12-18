import Foundation

struct PIDDef {
    let pid: UInt8
    let name: String
    let unit: String
    let bytes: Int
    let decode: ([UInt8]) -> Double
    let format: (Double) -> String
}

/// SAE J1979 Mode 01 标准 PID 目录（只收录本仪表盘会用到的，足够覆盖 2020 款主流燃油/PHEV 车）。
enum PIDCatalog {
    private static func b(_ a: [UInt8]) -> (Double) {
        guard let f = a.first else { return 0 }
        return Double(f)
    }

    static let defs: [PIDDef] = [
        PIDDef(pid: 0x01, name: "监控状态（MIL/故障码数）", unit: "", bytes: 4,
               // 样本 value 约定 = 首字节 A 原值：bit7 = 故障灯 MIL，低 7 位 = 已存 DTC 数量
               decode: { Double($0[0]) },
               format: { v in "MIL \((Int(v) & 0x80) != 0 ? "亮" : "灭") · \(Int(v) & 0x7F) 码" }),
        PIDDef(pid: 0x04, name: "发动机负荷", unit: "%", bytes: 1,
               decode: { Double($0[0]) * 100 / 255 }, format: { String(format: "%.0f", $0) }),
        PIDDef(pid: 0x05, name: "冷却液温度", unit: "°C", bytes: 1,
               decode: { Double($0[0]) - 40 }, format: { String(format: "%.0f", $0) }),
        PIDDef(pid: 0x0B, name: "进气歧管压力", unit: "kPa", bytes: 1,
               decode: { Double($0[0]) }, format: { String(format: "%.0f", $0) }),
        PIDDef(pid: 0x0C, name: "发动机转速", unit: "rpm", bytes: 2,
               decode: { (Double($0[0]) * 256 + Double($0[1])) / 4 }, format: { String(format: "%.0f", $0) }),
        PIDDef(pid: 0x0D, name: "车速", unit: "km/h", bytes: 1,
               decode: { Double($0[0]) }, format: { String(format: "%.0f", $0) }),
        PIDDef(pid: 0x0F, name: "进气温度", unit: "°C", bytes: 1,
               decode: { Double($0[0]) - 40 }, format: { String(format: "%.0f", $0) }),
        PIDDef(pid: 0x10, name: "空气流量", unit: "g/s", bytes: 2,
               decode: { (Double($0[0]) * 256 + Double($0[1])) / 100 }, format: { String(format: "%.2f", $0) }),
        PIDDef(pid: 0x11, name: "节气门位置", unit: "%", bytes: 1,
               decode: { Double($0[0]) * 100 / 255 }, format: { String(format: "%.0f", $0) }),
        PIDDef(pid: 0x1C, name: "OBD 标准", unit: "", bytes: 1,
               decode: { Double($0[0]) }, format: { String(format: "%.0f", $0) }),
        PIDDef(pid: 0x1F, name: "发动机运行时间", unit: "s", bytes: 2,
               decode: { Double($0[0]) * 256 + Double($0[1]) }, format: { String(format: "%.0f", $0) }),
        PIDDef(pid: 0x21, name: "故障灯亮起后里程", unit: "km", bytes: 2,
               decode: { Double($0[0]) * 256 + Double($0[1]) }, format: { String(format: "%.0f", $0) }),
        PIDDef(pid: 0x2F, name: "燃油液位", unit: "%", bytes: 1,
               decode: { Double($0[0]) * 100 / 255 }, format: { String(format: "%.0f", $0) }),
        PIDDef(pid: 0x31, name: "清除故障码后里程", unit: "km", bytes: 2,
               decode: { Double($0[0]) * 256 + Double($0[1]) }, format: { String(format: "%.0f", $0) }),
        PIDDef(pid: 0x33, name: "大气压力", unit: "kPa", bytes: 1,
               decode: { Double($0[0]) }, format: { String(format: "%.0f", $0) }),
        PIDDef(pid: 0x42, name: "控制模块电压", unit: "V", bytes: 2,
               decode: { (Double($0[0]) * 256 + Double($0[1])) / 1000 }, format: { String(format: "%.1f", $0) }),
        PIDDef(pid: 0x46, name: "环境温度", unit: "°C", bytes: 1,
               decode: { Double($0[0]) - 40 }, format: { String(format: "%.0f", $0) }),
        PIDDef(pid: 0x49, name: "油门踏板位置", unit: "%", bytes: 1,
               decode: { Double($0[0]) * 100 / 255 }, format: { String(format: "%.0f", $0) }),
        PIDDef(pid: 0x4D, name: "故障灯亮起后时间", unit: "min", bytes: 2,
               decode: { Double($0[0]) * 256 + Double($0[1]) }, format: { String(format: "%.0f", $0) }),
        PIDDef(pid: 0x51, name: "燃料类型", unit: "", bytes: 1,
               decode: { Double($0[0]) }, format: { fuelTypeName(Int($0)) }),
        PIDDef(pid: 0x5C, name: "机油温度", unit: "°C", bytes: 1,
               decode: { Double($0[0]) - 40 }, format: { String(format: "%.0f", $0) }),
        PIDDef(pid: 0xA6, name: "总里程（OBD）", unit: "km", bytes: 4,
               decode: {
                   (Double($0[0]) * 16777216 + Double($0[1]) * 65536 + Double($0[2]) * 256 + Double($0[3])) / 10
               },
               format: { String(format: "%.1f", $0) })
    ]

    static let byID: [UInt8: PIDDef] = {
        var d: [UInt8: PIDDef] = [:]
        for x in defs { d[x.pid] = x }
        return d
    }()

    /// 支持位图 PID（0x00 / 0x20 / ...）固定返回 4 字节。
    static let maskPIDs: Set<UInt8> = [0x00, 0x20, 0x40, 0x60, 0x80, 0xA0]

    static let dataLengths: [UInt8: Int] = {
        var d: [UInt8: Int] = [:]
        for (k, v) in byID { d[k] = v.bytes }
        for m in maskPIDs { d[m] = 4 }
        return d
    }()

    static func fuelTypeName(_ v: Int) -> String {
        switch v {
        case 1: return "汽油"
        case 2: return "甲醇"
        case 3: return "乙醇"
        case 4: return "柴油"
        case 5: return "LPG"
        case 6: return "CNG"
        case 7: return "丙烷"
        case 8: return "电力"
        case 9: return "双燃料-汽油"
        case 10: return "双燃料-甲醇"
        case 11: return "双燃料-乙醇"
        case 12: return "双燃料-LPG"
        case 13: return "双燃料-CNG"
        case 14: return "双燃料-丙烷"
        case 15: return "双燃料-电力"
        case 17: return "混合动力-汽油"
        case 18: return "混合动力-乙醇"
        case 19: return "混合动力-柴油"
        case 20: return "混合动力-电力"
        case 21: return "混合动力-混合"
        case 22: return "插电式混合动力"
        default: return "未知(\(v))"
        }
    }
}
