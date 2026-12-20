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
    /// 每个字段带最后成功读取时间：读失败或断连时按 fresh 判定写 nil，
    /// 避免用旧值冒充实时数据（尤其挡位/SOC，断连瞬间显示陈旧值很危险）。
    struct Snapshot: Equatable {
        /// 字段最后成功读取时间，键与字段名一致。
        var stamps: [String: Date] = [:]

        var hvSoc: Double?          // %
        var gear: GearPosition?     // 主信号 3816
        var gearCheck: GearPosition? // 校验 14CB
        var ambientC: Double?
        var fuelPct: Double?
        var fuelRangeKm: Double?
        var evRangeKm: Double?      // 纯电续航
        var battery12V: Double?
        var steeringAngle: Double?  // 方向盘转角（度，右为正）

        /// 字段是否仍然新鲜。
        func fresh(_ key: String, within seconds: TimeInterval, now: Date = Date()) -> Bool {
            guard let t = stamps[key] else { return false }
            return now.timeIntervalSince(t) <= seconds
        }

        /// 记录某字段成功读取。
        mutating func touch(_ key: String, at: Date = Date()) { stamps[key] = at }
    }

    private(set) var snapshot = Snapshot()

    func reset() {
        snapshot = Snapshot()
        cursor = 0
        slowTick = 0
    }

    /// 只放**慢信号** DID。挡位已提到每轮必读（见 readNext），多帧 evRange 与
    /// 未定表的方向盘候选不进主轮转，避免拖长 cycle 导致车速/转速延迟。
    private enum DIDKind: CaseIterable {
        case soc, gearCheck, ambient, fuel, battery12V
    }

    private var cursor = 0
    /// 低频计数：evRange 多帧每 12 轮读一次；方向盘候选每 20 轮探一个。
    private var slowTick = 0

    /// 读下一个 DID（轮转），返回当前累计快照。由 poll 每轮调用一次，全程串行。
    ///
    /// 实时性分层：挡位每轮必读（原来 6 轮一轮 ≈ 实测 4 秒延迟）；其余慢信号 5 轮一轮；
    /// evRange(多帧,3s) 每 12 轮一次、方向盘候选(未定表)每 20 轮一个。
    /// 配合 restorePolling 精简（6 条 AT → 2 条），每轮总指令数反而下降。
    func readNext(session: ELM327Session) async -> Snapshot {
        // 挡位每轮都读：唯一需要实时性的厂商信号。多读一个 DID 只多 3 条指令，
        // 但 restorePolling 省下 4 条，净省 1 条，且挡位刷新从 6 轮提到 1 轮。
        await readGear(session)

        // 其余慢信号轮转
        let all = DIDKind.allCases
        let kind = all[cursor % all.count]
        cursor += 1
        switch kind {
        case .soc:        await readSOC(session)
        case .gearCheck:  await readGearCheck(session)
        case .ambient:    await readAmbient(session)
        case .fuel:       await readFuel(session)
        case .battery12V: await read12V(session)
        }

        // 低频：纯电续航多帧（读一次管 12 轮，避免每轮卡 3 秒）
        slowTick += 1
        if slowTick % 12 == 0 {
            await readEV(session)
        }
        // 低频：方向盘候选 DID（真车未定表，降低空耗；定表后收敛为单一 DID）
        if slowTick % 20 == 0 {
            await readSteering((slowTick / 20) % 5, session)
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
        // AT 配置指令正常响应 <100ms；0.8s 超时会让偶发无应答白白吃掉 0.8 秒。
        // 缩到 0.25s 不影响可靠性（ELM327Session 超时后会自行 resync）。
        _ = try? await s.send(cmd, timeout: 0.25)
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
    /// 只发必需的 2 条：ATCRA 清响应过滤、ATSH 7DF 回功能寻址。
    /// ATFC/ATST/ATAT 只由 readMulti 改动，且它内部 closeFlowControl 已复原；
    /// ATAR 在 initialize 时已开启、全程未关。原先每轮 6 条 AT 正是延迟的主因。
    func restorePolling(_ s: ELM327Session) async {
        await sendTolerant("ATCRA", s)
        await sendTolerant("ATSH 7DF", s)
    }

    // MARK: - 各信号解码

    private func readSOC(_ s: ELM327Session) async {
        guard let d = await readSingle("7E5", "7ED", "028C", s), let b = d.first else { return }
        snapshot.hvSoc = round(Double(b) * 100.0 / 255.0 * 10) / 10
        snapshot.touch("hvSoc")
    }

    private func readGear(_ s: ELM327Session) async {
        guard let d = await readSingle("7E1", "7E9", "3816", s), let b = d.first else { return }
        // P/N 均为 00，用户不用 N，按 P 处理
        let map: [UInt8: GearPosition] = [0x00: .P, 0x0C: .R, 0x02: .D]
        // 未知字节保留上一次有效挡位，不要写 nil 造成每轮闪一下「—」。
        guard let g = map[b] else { return }
        snapshot.gear = g
        snapshot.touch("gear")
    }

    private func readGearCheck(_ s: ELM327Session) async {
        guard let d = await readSingle("7E0", "7E8", "14CB", s), let b = d.first else { return }
        let map: [UInt8: GearPosition] = [0x00: .P, 0xFF: .R, 0x01: .D]
        snapshot.gearCheck = map[b]
        snapshot.touch("gearCheck")
    }

    private func readAmbient(_ s: ELM327Session) async {
        guard let d = await readSingle("714", "77E", "220C", s), let b = d.first else { return }
        snapshot.ambientC = round((Double(b) / 2.0 - 50.0) * 10) / 10
        snapshot.touch("ambientC")
    }

    private func readFuel(_ s: ELM327Session) async {
        guard let d = await readSingle("714", "77E", "1008", s), d.count >= 2 else { return }
        let raw = Int(d[0]) * 256 + Int(d[1])
        snapshot.fuelPct = round(Double(raw) * 90.58 / 563.0 * 10) / 10
        snapshot.fuelRangeKm = round(Double(raw) * 670.0 / 563.0)
        snapshot.touch("fuelPct")
        snapshot.touch("fuelRangeKm")
    }

    private func readEV(_ s: ELM327Session) async {
        guard let d = await readMulti("710", "77A", "2AB4", s), d.count >= 4 else { return }
        // 原始字节写进收发日志：上车一次即可判定是流控失败还是解析偏移问题。
        s.trafficLogger?("UDS", "2AB4 data: " + d.map { String(format: "%02X", Int($0)) }.joined(separator: " "))
        // cargeek: 2AB4 位16-31 = Estimated electric power reserve (km)
        // parseUDSData 已剥掉 62/DID 回显，d[2]/d[3] 正是位16-31。
        // 2026-12-20 实车确认：2AB4 多帧10字节 `02 92 00 26 00 00 00 00 00 18`，
        //   d[2:3]=0x0026=38km（当时真实纯电续航），偏移与解析均正确。
        // 旧包显示 0km 的根因 = 流控失败时 km=0 被当成有效值写入，下面 km>0 闸门专治此症。
        // 0.25s/0.6s 两种 AT 超时实车均读到 38km，故当前 0.25s 超时安全。
        let km = Int(d[2]) * 256 + Int(d[3])
        // 关键闸门：km=0 多为流控失败/无效应答。旧包正是把 0 写进快照显示成「0km」。
        // 宁可显示「—」也不显示误导性的 0（数据完整性铁律）。
        guard km > 0, km <= 1000 else { return }
        snapshot.evRangeKm = Double(km)
        snapshot.touch("evRangeKm")
    }

    private func read12V(_ s: ELM327Session) async {
        guard let d = await readSingle("710", "77A", "2A07", s), d.count >= 2 else { return }
        let raw = Int(d[0]) * 256 + Int(d[1])
        snapshot.battery12V = round((Double(raw) / 1000.0 + 4.0) * 100) / 100
        snapshot.touch("battery12V")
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
        snapshot.touch("steeringAngle")
    }
}
