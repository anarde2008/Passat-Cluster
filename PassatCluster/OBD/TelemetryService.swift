import Foundation

/// 轮询调度 + 数据落地（主线程串行）。
/// 节奏：快速组（车速/转速）每轮都读；中速组 ~0.5s；慢速组 ~1s；超慢组 ~3s。
@MainActor
final class TelemetryService {

    static let shared = TelemetryService()
    private init() {}

    struct Config {
        /// 用户 2026-12-21 删除油门/刹车/方向盘显示，0x49 油门 PID 同步移除，
        /// fast 组重新回到「一条批量命令拿车速+转速」的最小成本。
        var fast: [UInt8] = [0x0D, 0x0C]
        var medium: [UInt8] = [0x11, 0x04]
        /// 0x46 车外温度 / 0x2F 燃油液位由 UDS DID 写入同一槽位（applyVendor），
        /// 标准 PID 再读一遍纯属重复往返，删掉。
        /// 0x05 冷却液温度（水温）用户 2026-12-21 明确不需要，全链路删除，
        /// 慢组现在只剩故障灯 0x01，每轮又少一条往返。
        var slow: [UInt8] = [0x01]
        // 0xA6 总里程从 verySlow 抽出，改为独立直读（见 poll 里的 lastOdo），
        // 避免批量降级/分组把它挤掉导致「—」。
        var verySlow: [UInt8] = [0x1F, 0x33]
        /// 旧值 0.5/1/3 秒是假设 cycle <0.1s 定的；真机 cycle ≈1~1.5s 时，
        /// 所有分组每轮都到期，等于每轮读全部 PID —— 慢速分组完全没在降负载。
        /// 放大到 cycle 的 2~10 倍，让慢组真正错峰，每轮命令数从 ~4 降到 ~2。
        var mediumInterval: TimeInterval = 2.0
        var slowInterval: TimeInterval = 4.0
        var verySlowInterval: TimeInterval = 12.0
        /// 总里程独立直读间隔（秒）。里程变化极慢，UI 门限 90s，12s 一次足够。
        var odoInterval: TimeInterval = 12.0
    }

    /// 一轮采集的标准 PID 读数。轮末一次性落地，避免每个 PID 都触发一次 SwiftUI 刷新。
    struct SampleBatch {
        let pid: UInt8
        let value: Double
    }

    /// ISO-TP 单帧最多 7 个数据字节，扣掉响应模式字节 0x41，剩 6 字节给「PID 回显 + 数据」。
    private static let batchByteBudget = 6

    /// 按单帧字节预算把 PID 分组：一组一条 `01` 命令批量读。
    /// 例：fast [0D,0C] 成本 (1+1)+(1+2)=4 ≤6 → 一条 `010D0C` 拿回车速+转速。
    private static func chunkPIDs(_ pids: [UInt8]) -> [[UInt8]] {
        var groups: [[UInt8]] = []
        var current: [UInt8] = []
        var used = 0
        for pid in pids {
            let cost = 1 + (PIDCatalog.dataLengths[pid] ?? 1)
            if used + cost > batchByteBudget, !current.isEmpty {
                groups.append(current)
                current = []
                used = 0
            }
            current.append(pid)
            used += cost
        }
        if !current.isEmpty { groups.append(current) }
        return groups
    }

    /// 用 0100 / 0120 / ... 位图问出 ECU 真正支持哪些 PID。
    /// 位图最低位（对应 base+0x20）为 1 才继续下一段——车不支持的段不再白等 1.5s 超时。
    func discoverSupported(session: ELM327Session) async -> Set<UInt8> {
        var result = Set<UInt8>()
        for base: UInt8 in [0x00, 0x20, 0x40, 0x60, 0x80, 0xA0] {
            if Task.isCancelled { return result }
            guard let raw = try? await session.send(String(format: "01%02X", base), timeout: 1.5) else { continue }
            guard let set = ELMResponseParser.parseSupportedMask(raw, base: base) else {
                if base == 0x00 { return [] }   // 第一段就没响应：适配器/协议有问题，交给上层报错
                continue                        // 后续段解析失败只是跳过，不影响其它段
            }
            result.formUnion(set)
            // 唯一的安全截断信号：读到有效位图、且最低位为 0 → 没有下一段。
            // 超时/解析失败一律 continue，避免误丢后面真实支持的 PID。
            if !set.contains(base + 0x20) { break }
        }
        return result
    }

    /// 持续轮询。返回 nil 表示被正常取消；返回 Error 表示链路连续失败，需要上层断开/重连。
    /// 标准 PID 走多 PID 批量查询（失败自动降级逐条），厂商 UDS DID 仍每轮串行读一个。
    func poll(session: ELM327Session,
              supported: Set<UInt8>,
              config: Config = Config(),
              onSamples: @escaping @MainActor ([SampleBatch]) -> Void,
              onCycle: @escaping @MainActor (TimeInterval) -> Void,
              onVendor: (@MainActor (VendorTelemetryService.Snapshot) -> Void)? = nil) async -> Error? {

        var lastMedium = Date.distantPast
        var lastSlow = Date.distantPast
        var lastVerySlow = Date.distantPast
        var lastOdo = Date.distantPast
        var consecutiveThrows = 0
        var lastError: Error?
        /// 隔轮开关：厂商 UDS 只在偶数轮读，奇数轮完全留给标准 PID（车速/转速）。
        var cycleIndex = 0
        /// 批量查询是否可用。克隆固件若不支持多 PID，第一轮失败后永久降级为逐条。
        var batchEnabled = true

        while !Task.isCancelled {
            let cycleStart = Date()
            let now = Date()
            var due: [UInt8] = config.fast.filter { supported.contains($0) }
            if now.timeIntervalSince(lastMedium) >= config.mediumInterval {
                due += config.medium.filter { supported.contains($0) }
                lastMedium = now
            }
            if now.timeIntervalSince(lastSlow) >= config.slowInterval {
                due += config.slow.filter { supported.contains($0) }
                lastSlow = now
            }
            if now.timeIntervalSince(lastVerySlow) >= config.verySlowInterval {
                due += config.verySlow.filter { supported.contains($0) }
                lastVerySlow = now
            }

            var batch: [SampleBatch] = []

            func sendSingle(_ pid: UInt8) async throws {
                let cmd = String(format: "01%02X", pid)
                let raw = try await session.send(cmd, timeout: 1.5)
                consecutiveThrows = 0
                if let dict = ELMResponseParser.parseMode01(raw, lengths: PIDCatalog.dataLengths),
                   let bytes = dict[pid],
                   let def = PIDCatalog.byID[pid] {
                    batch.append(SampleBatch(pid: pid, value: def.decode(bytes)))
                }
                // NO DATA / 7F / 解析不到：本次跳过，靠时间戳自然过期，UI 显示「—」
            }

            for group in Self.chunkPIDs(due) {
                if Task.isCancelled { return nil }

                if group.count > 1 && batchEnabled {
                    let cmd = "01" + group.map { String(format: "%02X", $0) }.joined()
                    var batchOK = false
                    do {
                        let raw = try await session.send(cmd, timeout: 1.5)
                        consecutiveThrows = 0
                        if let dict = ELMResponseParser.parseMode01(raw, lengths: PIDCatalog.dataLengths),
                           !dict.isEmpty {
                            for (pid, bytes) in dict {
                                if let def = PIDCatalog.byID[pid] {
                                    batch.append(SampleBatch(pid: pid, value: def.decode(bytes)))
                                }
                            }
                            batchOK = true
                        }
                    } catch {
                        consecutiveThrows += 1
                        lastError = error
                    }
                    if !batchOK {
                        // 适配器不支持多 PID（或本轮批量无响应）：降级并逐条补发这一组
                        batchEnabled = false
                    }
                }

                if group.count == 1 || !batchEnabled {
                    for pid in group {
                        if Task.isCancelled { return nil }
                        do {
                            try await sendSingle(pid)
                        } catch {
                            consecutiveThrows += 1
                            lastError = error
                        }
                        if consecutiveThrows >= 5 { return lastError }
                    }
                }
            }

            // 总里程独立直读：不走批量分组，每 odoInterval 单条 `01A6`。
            // 实车报文 `41 A6 00 16 82 CE` → 147527.8km，单 ECU 单行应答，解析稳定。
            // **不检查 supported.contains(0xA6)**：本车 01A0 位图段未申报 A6（位图末位
            // 截断/网关不转发），但 01A6 命令本身实车能稳定读到 —— 旧代码被位图挡住
            // 从不发这条命令，正是「总里程一直显示 —」的根因。改为无条件直读，
            // 不支持的车最多每 12s 多一次 1.5s 超时，成本可忽略。
            if now.timeIntervalSince(lastOdo) >= config.odoInterval {
                lastOdo = now
                do {
                    let raw = try await session.send("01A6", timeout: 1.5)
                    consecutiveThrows = 0
                    if let dict = ELMResponseParser.parseMode01(raw, lengths: PIDCatalog.dataLengths),
                       let bytes = dict[0xA6], let def = PIDCatalog.byID[0xA6] {
                        batch.append(SampleBatch(pid: 0xA6, value: def.decode(bytes)))
                    }
                } catch {
                    consecutiveThrows += 1
                    lastError = error
                }
            }

            // 厂商 UDS DID：**隔轮才读**，另一轮只剩标准 PID 的 1~2 条命令。
            // 旧实现每轮固定 3~4 条 DID + 每条 2 条 AT 寻址 + 2 条 AT 恢复，
            // 一轮 15+ 次 BLE 往返 ≈ 2s，正是用户实测的延迟来源。
            // 不与标准 PID 并发，符合 ELM327Session 单 pending 约束。
            if let onVendor, cycleIndex % 2 == 0 {
                let snap = await VendorTelemetryService.shared.readNext(session: session)
                await VendorTelemetryService.shared.restorePolling(session)
                onVendor(snap)
            }
            cycleIndex += 1

            // 轮末一次性落地：把一轮 N 个 PID 的 @Published 刷新合并为 1 次。
            onSamples(batch)
            let spent = max(Date().timeIntervalSince(cycleStart), 0.001)
            onCycle(spent)
            if spent < 0.04 {
                try? await Task.sleep(nanoseconds: UInt64((0.04 - spent) * 1_000_000_000))
            }
        }
        return nil
    }
}
