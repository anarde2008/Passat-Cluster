import Foundation

/// 轮询调度 + 数据落地（主线程串行）。
/// 节奏：快速组（车速/转速）每轮都读；中速组 ~0.5s；慢速组 ~1s；超慢组 ~3s。
@MainActor
final class TelemetryService {

    static let shared = TelemetryService()
    private init() {}

    struct Config {
        var fast: [UInt8] = [0x0D, 0x0C]
        var medium: [UInt8] = [0x11, 0x04]
        var slow: [UInt8] = [0x01, 0x05, 0x46, 0x42, 0x2F]
        var verySlow: [UInt8] = [0x1F, 0x33, 0xA6]
        var mediumInterval: TimeInterval = 0.5
        var slowInterval: TimeInterval = 1.0
        var verySlowInterval: TimeInterval = 3.0
    }

    /// 用 0100 / 0120 / ... 位图问出 ECU 真正支持哪些 PID。
    func discoverSupported(session: ELM327Session) async -> Set<UInt8> {
        var result = Set<UInt8>()
        for base: UInt8 in [0x00, 0x20, 0x40, 0x60, 0x80, 0xA0] {
            if Task.isCancelled { return result }
            guard let raw = try? await session.send(String(format: "01%02X", base), timeout: 1.5) else { continue }
            if let set = ELMResponseParser.parseSupportedMask(raw, base: base) {
                result.formUnion(set)
            } else if base == 0x00 {
                // 第一条位图都拿不到：多半是适配器/协议有问题，直接交给上层报错
                return []
            }
        }
        return result
    }

    /// 持续轮询。返回 nil 表示被正常取消；返回 Error 表示链路连续失败，需要上层断开/重连。
    func poll(session: ELM327Session,
              supported: Set<UInt8>,
              config: Config = Config(),
              onSample: @escaping @MainActor (UInt8, Double, [UInt8]) -> Void,
              onCycle: @escaping @MainActor (TimeInterval) -> Void,
              onVendor: (@MainActor (VendorTelemetryService.Snapshot) -> Void)? = nil) async -> Error? {

        var lastMedium = Date.distantPast
        var lastSlow = Date.distantPast
        var lastVerySlow = Date.distantPast
        var consecutiveThrows = 0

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

            for pid in due {
                if Task.isCancelled { return nil }
                let cmd = String(format: "01%02X", pid)
                do {
                    let raw = try await session.send(cmd, timeout: 1.5)
                    consecutiveThrows = 0
                    if let dict = ELMResponseParser.parseMode01(raw, lengths: PIDCatalog.dataLengths),
                       let bytes = dict[pid],
                       let def = PIDCatalog.byID[pid] {
                        onSample(pid, def.decode(bytes), bytes)
                    }
                    // NO DATA / 7F / 解析不到：本次跳过，靠时间戳自然过期，UI 显示“—”
                } catch {
                    consecutiveThrows += 1
                    if consecutiveThrows >= 5 {
                        return error
                    }
                }
            }

            // 厂商 UDS DID：每轮串行读一个（内部累积快照），读完恢复功能寻址。
            // 不与标准 PID 并发，符合 ELM327Session 单 pending 约束。
            if let onVendor {
                let snap = await VendorTelemetryService.shared.readNext(session: session)
                await VendorTelemetryService.shared.restorePolling(session)
                onVendor(snap)
            }

            let spent = Date().timeIntervalSince(cycleStart)
            onCycle(max(spent, 0.001))
            if spent < 0.04 {
                try? await Task.sleep(nanoseconds: UInt64((0.04 - spent) * 1_000_000_000))
            }
        }
        return nil
    }
}
