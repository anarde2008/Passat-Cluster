import Foundation

/// 厂商 UDS DID 读取服务（只读）。
///
/// 数据字典见 docs/信号定表_实车验证_20261219.md，均为实车验证过的信号：
/// - SOC        BEM  7E5→7ED  22 028C   单字节 ×100/255
/// - 挡位主      TCM  7E1→7E9  22 3816   00=P 0C=R 02=D（N 按 P 处理，用户不用 N）
/// - 挡位校验    ECM  7E0→7E8  22 14CB   00=P FF=R 01=D
/// - 车外温度    仪表 714→77E  22 220C   x/2 − 50
/// - 燃油/续航   仪表 714→77E  22 1008   16bit 大端；油量%=raw×90.58/563，续航km=raw×670/563（锚点=45.29L÷50L）
/// - 纯电续航    网关 710→77A  22 2AB4   ISO-TP 多帧，位16-31 = 0x0028（km）
/// - 12V 电压   网关 710→77A  22 2A07   16bit /1000 + 4
///
/// 关键约束：ELM327Session 单 pending，绝不能并发发指令。本服务不做自调度，
/// 而是由 TelemetryService.poll 在每轮末尾串行调用 readNext()，一次只读一个 DID，
/// 内部累积成快照返回，避免一次读 8 个 DID 阻塞车速/转速轮询数秒。
@MainActor
final class VendorTelemetryService {

    static let shared = VendorTelemetryService()
    private init() {}

    /// 累计的厂商信号快照（供 UI 直接消费；未读到的字段保持 nil）。
    struct Snapshot: Equatable {
        var hvSoc: Double?          // %
        var gear: GearPosition?     // 主信号 3816
        var gearCheck: GearPosition? // 校验 14CB
        var ambientC: Double?
        var fuelPct: Double?
        var fuelRangeKm: Double?
        var evRangeKm: Double?      // 纯电续航
        var battery12V: Double?
        var steeringAngle: Double?  // 方向盘转角（度，右为正）
    }

    private(set) var snapshot = Snapshot()

    func reset() {
        snapshot = Snapshot()
        cursor = 0
        multiframeConfigured = false
    }

    private enum DIDKind: CaseIterable {
        case soc, gear, gearCheck, ambient, fuel, evRange, battery12V
        // 方向盘转角候选 DID 直接展开成独立 case：每轮推进一个，覆盖更快。
        // 真车定表后收敛为单一 case（见 steering_probe.py 说明）。
        case steering0, steering1, steering2, steering3, steering4
    }

    private var cursor = 0
    private var multiframeConfigured = false

    /// 读下一个 DID（轮转），返回当前累计快照。由 poll 每轮调用一次，全程串行。
    func readNext(session: ELM327Session) async -> Snapshot {
        let all = DIDKind.allCases
        let kind = all[cursor % all.count]
        cursor += 1
        switch kind {
        case .soc:        await readSOC(session)
        case .gear:       await readGear(session)
        case .gearCheck:  await readGearCheck(session)
        case .ambient:    await readAmbient(session)
        case .fuel:       await readFuel(session)
        case .evRange:    await readEV(session)
        case .battery12V: await read12V(session)
        case .steering0:  await readSteering(0, session)
        case .steering1:  await readSteering(1, session)
        case .steering2:  await readSteering(2, session)
        case .steering3:  await readSteering(3, session)
        case .steering4:  await readSteering(4, session)
        }
        return snapshot
    }

    // MARK: - 底层：物理寻址 + DID 读取

    /// 配置成向某模块发物理寻址（会改变会话状态；调用方每轮读完后由 restorePolling 复原）。
    private func address(_ tx: String, rx: String, session: ELM327Session) async {
        await sendTolerant("ATSH " + tx, session)
        await sendTolerant("ATCRA " + rx, session)
    }

    private func sendTolerant(_ cmd: String, _ s: ELM327Session) async {
        _ = try? await s.send(cmd, timeout: 0.8)
    }

    private func readSingle(_ tx: String, _ rx: String, _ did: String, _ s: ELM327Session) async -> [UInt8]? {
        await address(tx, rx: rx, session: s)
        guard let raw = try? await s.send("22" + did, timeout: 1.5) else { return nil }
        return ELMResponseParser.parseUDSData(raw, did: did)
    }

    /// ISO-TP 多帧：克隆 ELM327 不自动发流控，须先配 ATFC（本轮实车验证方案）。
    private func readMulti(_ tx: String, _ rx: String, _ did: String, _ s: ELM327Session) async -> [UInt8]? {
        await sendTolerant("ATST FF", s)
        await sendTolerant("ATAT 0", s)
        await sendTolerant("ATFC SH " + tx, s)
        await sendTolerant("ATFC SD 30 00 00", s)
        await sendTolerant("ATFC SM 1", s)
        await address(tx, rx: rx, session: s)

        guard let raw = try? await s.send("22" + did, timeout: 3.0) else {
            await closeFlowControl(s)
            return nil
        }
        await closeFlowControl(s)
        return ELMResponseParser.parseUDSData(raw, did: did)
    }

    private func closeFlowControl(_ s: ELM327Session) async {
        await sendTolerant("ATFC SM 0", s)
        await sendTolerant("ATST 20", s)
        await sendTolerant("ATAT 1", s)
    }

    /// 每轮 UDS 读取后恢复功能寻址，供标准 PID 轮询继续。
    func restorePolling(_ s: ELM327Session) async {
        await closeFlowControl(s)
        await sendTolerant("ATCRA", s)
        await sendTolerant("ATSH 7DF", s)
        await sendTolerant("ATAR", s)
    }

    // MARK: - 各信号解码

    private func readSOC(_ s: ELM327Session) async {
        guard let d = await readSingle("7E5", "7ED", "028C", s), let b = d.first else { return }
        snapshot.hvSoc = round(Double(b) * 100.0 / 255.0 * 10) / 10
    }

    private func readGear(_ s: ELM327Session) async {
        guard let d = await readSingle("7E1", "7E9", "3816", s), let b = d.first else { return }
        // P/N 均为 00，用户不用 N，按 P 处理
        let map: [UInt8: GearPosition] = [0x00: .P, 0x0C: .R, 0x02: .D]
        snapshot.gear = map[b]
    }

    private func readGearCheck(_ s: ELM327Session) async {
        guard let d = await readSingle("7E0", "7E8", "14CB", s), let b = d.first else { return }
        let map: [UInt8: GearPosition] = [0x00: .P, 0xFF: .R, 0x01: .D]
        snapshot.gearCheck = map[b]
    }

    private func readAmbient(_ s: ELM327Session) async {
        guard let d = await readSingle("714", "77E", "220C", s), let b = d.first else { return }
        snapshot.ambientC = round((Double(b) / 2.0 - 50.0) * 10) / 10
    }

    private func readFuel(_ s: ELM327Session) async {
        guard let d = await readSingle("714", "77E", "1008", s), d.count >= 2 else { return }
        let raw = Int(d[0]) * 256 + Int(d[1])
        snapshot.fuelPct = round(Double(raw) * 90.58 / 563.0 * 10) / 10
        snapshot.fuelRangeKm = round(Double(raw) * 670.0 / 563.0)
    }

    private func readEV(_ s: ELM327Session) async {
        guard let d = await readMulti("710", "77A", "2AB4", s), d.count >= 4 else { return }
        // cargeek: 2AB4 位16-31 = Estimated electric power reserve (km)
        let km = Int(d[2]) * 256 + Int(d[3])
        if km <= 1000 { snapshot.evRangeKm = Double(km) }  // 合理上限，挡掉解析噪声
    }

    private func read12V(_ s: ELM327Session) async {
        guard let d = await readSingle("710", "77A", "2A07", s), d.count >= 2 else { return }
        let raw = Int(d[0]) * 256 + Int(d[1])
        snapshot.battery12V = round((Double(raw) / 1000.0 + 4.0) * 100) / 100
    }

    /// 方向盘转角（G85 / EPS，控制单元 44）。MQB 上转角有两条路径：
    ///   - 周期报文 LWI_01(0x086)、LH_EPS_03(0x09F)：OBD 口不转发，实测已排除。
    ///   - UDS 物理寻址读 DID：Car Scanner 能读到，故必有对应 DID。
    /// 本车 DID 尚未实车定表，按候选逐一轮试；只读到合理值（|角|≤720°、非全 0/0xFF）才写入，
    /// 读不到保持 nil（顶栏显示 —°），绝不编造。地址/DID 可用 tools/steering_probe.py 一次定表。
    private static let steeringCandidates: [(tx: String, rx: String, did: String)] = [
        ("713", "77D", "08CA"),   // ABS/ESP 物理寻址，G85 常见 DID
        ("709", "789", "08CA"),   // EPS(44) 经网关常见寻址
        ("714", "77E", "08CA"),   // 仪表转发
        ("713", "77D", "088A"),
        ("709", "789", "088A"),
    ]
    private func readSteering(_ index: Int, _ s: ELM327Session) async {
        let c = Self.steeringCandidates[index]
        guard let d = await readSingle(c.tx, c.rx, c.did, s), d.count >= 2 else { return }
        // 大端有符号 16bit，0.1°/bit（VAG Lenkradwinkel 通用标度）
        let raw = Int(d[0]) * 256 + Int(d[1])
        let signed = raw >= 0x8000 ? raw - 0x10000 : raw
        let deg = Double(signed) * 0.1
        // 合理性闸门：全 0 / 全 1 多为未接入或无效应答，超物理极限为解析噪声，宁缺毋滥。
        guard raw != 0, raw != 0xFFFF, abs(deg) <= 720 else { return }
        snapshot.steeringAngle = round(deg * 10) / 10
    }
}
