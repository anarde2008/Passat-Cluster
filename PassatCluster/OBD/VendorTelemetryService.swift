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
/// - 方向盘角度  ABS 712→77C  22 1812   有符号16bit ÷8°（2026-12-20 实车定表，动态验证通过）
/// - 刹车踏板    ECM 7E0→7E8  22 105D   ×12207÷1e6 %，需 10 03 扩展会话，FFFF=0%（实车定表）
/// - 网关电气组  710→77A  2A07电压/2A09电流/2A1C发电机电流/2A0A电池温度（实车验证对上 Car Scanner）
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
        var steeringAngle: Double?  // 方向盘转角（度，右为正；712→77C 22 1812）
        var brakePedal: Double?     // 刹车踏板 0...100（7E0→7E8 22 105D）
        var batteryCurrentA: Double? // 12V 电池电流 A（710→77A 2A09）
        var generatorCurrentA: Double? // 发电机电流 A（710→77A 2A1C）
        var batteryTempC: Double?   // 电池温度 °C（710→77A 2A0A）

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
        ecmExtended = false
    }

    /// 只放**慢信号** DID。实时信号（挡位/刹车/方向盘）每轮必读，不进此轮转。
    private enum DIDKind: CaseIterable {
        case soc, gearCheck, ambient, fuel, battery12V, current, generator, batteryTemp
    }

    private var cursor = 0
    /// 低频计数：evRange 多帧每 12 轮读一次。
    private var slowTick = 0
    /// ECM 是否已进入扩展会话（刹车 105D 需要）。会话按 ECU 保持，断连 reset 时清零。
    private var ecmExtended = false

    /// 读下一个 DID（轮转），返回当前累计快照。由 poll 每轮调用一次，全程串行。
    ///
    /// 实时性分层：
    /// - 挡位：每轮必读。刹车/方向盘：隔轮交替（各 <1s 延迟，省一半指令）。
    /// - 其余慢信号（SOC/油量/温度/电气）：8 类轮转。
    /// - evRange(多帧)：每 6 轮一次。
    func readNext(session: ELM327Session) async -> Snapshot {
        // ── 实时信号：错峰读取，控制每轮指令数（= 低延迟 + 低功耗）──
        // 挡位每轮必读（换挡要即时）；刹车/方向盘隔轮交替，各自延迟 < 1s 足够，
        // 每轮只多 3 条指令而不是 6 条，cycle 更短、车速/转速更跟手。
        await readGear(session)        // 7E1→7E9 3816，每轮
        if slowTick % 2 == 0 {
            await readSteering(session) // 712→77C 1812，偶数轮
        } else {
            await readBrake(session)    // 7E0→7E8 105D，奇数轮（内部管理扩展会话）
        }

        // ── 慢信号轮转 ──
        let all = DIDKind.allCases
        let kind = all[cursor % all.count]
        cursor += 1
        switch kind {
        case .soc:         await readSOC(session)
        case .gearCheck:   await readGearCheck(session)
        case .ambient:     await readAmbient(session)
        case .fuel:        await readFuel(session)
        case .battery12V:  await read12V(session)
        case .current:     await readBatteryCurrent(session)
        case .generator:   await readGeneratorCurrent(session)
        case .batteryTemp: await readBatteryTemp(session)
        }

        // 低频：纯电续航多帧（读一次管 6 轮）。批量改造后每轮 cycle 变长，
        // 原来 12 轮 × cycle 可能超过 AppModel 的 30s 新鲜度门限导致显示「—」，
        // 收敛到 6 轮一次，确保刷新间隔 < 门限。
        slowTick += 1
        if slowTick % 6 == 0 {
            await readEV(session)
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

    // MARK: - 实车定表的实时信号（2026-12-20）

    /// 方向盘角度：712→77C 22 1812，有符号 16bit ÷8°（cargeek + 实车动态验证）。
    /// 默认会话可读，无需扩展会话。合理性闸门 |角|≤720°，挡掉解析噪声。
    private func readSteering(_ s: ELM327Session) async {
        guard let d = await readSingle("712", "77C", "1812", s), d.count >= 2 else { return }
        let raw = Int(d[0]) * 256 + Int(d[1])
        let signed = raw >= 0x8000 ? raw - 0x10000 : raw
        let deg = Double(signed) / 8.0
        guard abs(deg) <= 720 else { return }
        snapshot.steeringAngle = round(deg * 10) / 10
        snapshot.touch("steeringAngle")
    }

    /// 刹车踏板：7E0→7E8 22 105D，×12207÷1e6 %，**必须扩展会话**。
    /// 实车：默认会话返回 FFFF（无效），10 03 后踩住=0624→19.2%、松开=FFFF→0%。
    /// 会话按 ECU 保持（ecmExtended），断连 reset 清零；保活靠每轮读取，超时会自动重进。
    private func readBrake(_ s: ELM327Session) async {
        await address("7E0", rx: "7E8", session: s)
        if !ecmExtended {
            _ = try? await s.send("1003", timeout: 1.0)
            ecmExtended = true
        }
        guard let raw = try? await s.send("22105D", timeout: 1.2),
              let d = ELMResponseParser.parseUDSData(raw, did: "105D"), d.count >= 2 else { return }
        let v = Int(d[0]) * 256 + Int(d[1])
        // FFFF = 踏板未踩（哨兵值），按 0% 处理；其余按官方公式，夹到 0...100。
        let pct = v == 0xFFFF ? 0.0 : Double(v) * 12207.0 / 1_000_000.0
        guard pct >= 0, pct <= 100 else { return }
        snapshot.brakePedal = round(pct * 10) / 10
        snapshot.touch("brakePedal")
    }

    /// 12V 电池电流：710→77A 2A09，有符号 32bit ÷1000 A（bit0-31）。
    private func readBatteryCurrent(_ s: ELM327Session) async {
        guard let d = await readSingle("710", "77A", "2A09", s), d.count >= 4 else { return }
        let raw = (Int(d[0]) << 24) | (Int(d[1]) << 16) | (Int(d[2]) << 8) | Int(d[3])
        let signed = raw >= 0x80000000 ? raw - 0x100000000 : raw
        let amp = Double(signed) / 1000.0
        guard abs(amp) <= 1000 else { return }
        snapshot.batteryCurrentA = round(amp * 10) / 10
        snapshot.touch("batteryCurrentA")
    }

    /// 发电机电流：710→77A 2A1C，×1 ÷10 +9？——实车 `00 A0`=160→25A 对上 Car Scanner 26A，
    /// 公式按 cargeek `x ÷10 + 9`（16bit，bit0-15）。
    private func readGeneratorCurrent(_ s: ELM327Session) async {
        guard let d = await readSingle("710", "77A", "2A1C", s), d.count >= 2 else { return }
        let raw = Int(d[0]) * 256 + Int(d[1])
        let amp = Double(raw) / 10.0 + 9.0
        guard amp >= 0, amp <= 300 else { return }
        snapshot.generatorCurrentA = round(amp * 10) / 10
        snapshot.touch("generatorCurrentA")
    }

    /// 电池温度：710→77A 2A0A，×1 −40 °C（8bit）。
    private func readBatteryTemp(_ s: ELM327Session) async {
        guard let d = await readSingle("710", "77A", "2A0A", s), let b = d.first else { return }
        let t = Double(b) - 40.0
        guard t >= -50, t <= 100 else { return }
        snapshot.batteryTempC = round(t)
        snapshot.touch("batteryTempC")
    }
}
