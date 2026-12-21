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
/// - 方向盘角度  ABS 712→77C  22 1812   有符号16bit ÷8°（2026-12-20 实车定表，动态验证通过）
/// - 刹车踏板    ECM 7E0→7E8  22 105D   ×12207÷1e6 %，需 10 03 扩展会话，FFFF=0%（实车定表）
///
/// 注：网关电气组（2A07 电压 / 2A09 电流 / 2A1C 发电机 / 2A0A 电池温度）用户明确不关注，
///     2026-12-20 从 APP 整体移除：不再轮询、不再入快照，每轮少 4 条 UDS 指令。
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
        var steeringAngle: Double?  // 方向盘转角（度，右为正；712→77C 22 1812）
        var brakePedal: Double?     // 刹车踏板 0...100（7E0→7E8 22 105D）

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
        case soc, gearCheck, ambient, fuel
    }

    private var cursor = 0
    /// 低频计数：evRange 多帧每 12 轮读一次。
    private var slowTick = 0
    /// ECM 是否已进入扩展会话（刹车 105D 需要）。会话按 ECU 保持，断连 reset 时清零。
    private var ecmExtended = false

    /// 读下一个 DID（轮转），返回当前累计快照。由 poll 每轮调用一次，全程串行。
    ///
    /// 实时性分层（每轮串行指令数直接决定端到端延迟，故按「轮」错峰而非按秒）：
    /// - 挡位：每轮必读；刹车/方向盘隔轮交替，两者始终保持跟手。
    /// - 慢信号（SOC/挡位校验/车外温度/油量）：只在奇数轮读一次，4 类轮转 → 8 轮一循环。
    ///   这几项变化极慢，隔轮读不影响观感，但每轮少 3 条指令（含 2 条 AT 寻址）。
    /// - evRange(多帧)：每 6 轮一次。
    func readNext(session: ELM327Session) async -> Snapshot {
        let tick = slowTick
        await readGear(session)        // 7E1→7E9 3816，每轮
        if tick % 2 == 0 {
            await readSteering(session) // 712→77C 1812，偶数轮
        } else {
            await readBrake(session)    // 7E0→7E8 105D，奇数轮（内部管理扩展会话）
            // ── 慢信号轮转：只占奇数轮，压低每轮平均指令数 ──
            let all = DIDKind.allCases
            let kind = all[cursor % all.count]
            cursor += 1
            switch kind {
            case .soc:         await readSOC(session)
            case .gearCheck:   await readGearCheck(session)
            case .ambient:     await readAmbient(session)
            case .fuel:        await readFuel(session)
            }
        }

        // 低频：纯电续航多帧（读一次管 6 轮），门限 45s 远大于 6×cycle。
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
        // AT 配置指令正常响应 <100ms；超时绝不走 resync（否则一次白等 ~0.8s，整轮延迟爆炸）。
        await s.sendQuiet(cmd, timeout: 0.25)
    }

    private func readSingle(_ tx: String, _ rx: String, _ did: String, _ s: ELM327Session) async -> [UInt8]? {
        await address(tx, rx: rx, session: s)
        guard let raw = try? await s.send("22" + did, timeout: 1.5) else { return nil }
        return ELMResponseParser.parseUDSData(raw, did: did)
    }

    /// ISO-TP 多帧：克隆 ELM327 不自动发流控，须先配 ATFC。
    ///
    /// **必须 ATH1**（显示 CAN 头）：车旁稳定读到 2AB4 的 `evrange_probe.py` 用的就是
    /// `ATH1 + ATCAF1 + ATST 32 + ATFC`，每行形如 `77A 10 0E 62 2A B4 ...` / `77A 21 ...`，
    /// 解析时可按 PCI 首字节区分首帧与连续帧。APP 的 initialize 全局是 ATH0，
    /// 多帧会退化成带行号的 `0: / 1:` 无头格式，`parseUDSData` 的连续帧分支认不出来，
    /// 数据只剩 3 字节 → `d.count >= 4` 失败 → 纯电续航永远空白。这是续航不显示的根因。
    private func readMulti(_ tx: String, _ rx: String, _ did: String, _ s: ELM327Session) async -> [UInt8]? {
        await sendTolerant("ATH1", s)
        await sendTolerant("ATST FF", s)
        await sendTolerant("ATAT 0", s)
        await sendTolerant("ATFC SH " + tx, s)
        await sendTolerant("ATFC SD 30 00 00", s)
        await sendTolerant("ATFC SM 1", s)
        await address(tx, rx: rx, session: s)

        let raw = try? await s.send("22" + did, timeout: 3.0)
        await closeFlowControl(s)
        // 原始报文留痕：下次上车一眼能判定是流控没起来、还是解析偏移问题。
        if let raw {
            s.trafficLogger?("UDS", "22\(did) raw: " + ELMResponseParser.lines(raw).joined(separator: " | "))
        } else {
            s.trafficLogger?("UDS", "22\(did) raw: TIMEOUT")
        }
        guard let raw else { return nil }
        return ELMResponseParser.parseUDSData(raw, did: did)
    }

    private func closeFlowControl(_ s: ELM327Session) async {
        await sendTolerant("ATFC SM 0", s)
        await sendTolerant("ATST 20", s)
        await sendTolerant("ATAT 1", s)
        await sendTolerant("ATH0", s)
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

}
