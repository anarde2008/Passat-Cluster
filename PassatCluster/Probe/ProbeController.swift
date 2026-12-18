import Foundation
import SwiftUI

struct BasicRow: Identifiable {
    let id = UUID()
    let key: String
    let value: String
}

struct PIDRow: Identifiable {
    let id = UUID()
    let pid: UInt8
    let name: String
    let cmd: String
    let response: String
    let decoded: String
    let ok: Bool
}

struct UDSRow: Identifiable {
    let id = UUID()
    let address: String
    let response: String
    let note: String
    let ok: Bool
}

struct CANPreset: Identifiable, Hashable {
    let id: String
    let label: String
}

struct TerminalEntry: Identifiable {
    let id = UUID()
    let command: String
    let response: String
}

/// 实车调试用的“协议探测台”。车上验证阶段全靠它产出事实数据：
/// 支持哪些 PID、网关后面有哪些模块、候选 CAN ID 上有没有我们想要的信号。
@MainActor
final class ProbeController: ObservableObject {

    static let canPresets: [CANPreset] = [
        CANPreset(id: "366", label: "转向灯候选 Blinkmodi_02"),
        CANPreset(id: "65A", label: "BCM_01（车身电脑）"),
        CANPreset(id: "122", label: "ACC_06（ACC 状态）"),
        CANPreset(id: "30C", label: "ACC_02（ACC 显示状态）"),
        CANPreset(id: "12B", label: "GRA_ACC_01（巡航开关）"),
        CANPreset(id: "0AD", label: "Getriebe_11（变速箱挡位）"),
        CANPreset(id: "128", label: "Getriebe_06（实际挡位）"),
        CANPreset(id: "394", label: "WBA_03（挡位/换挡）"),
        CANPreset(id: "65C", label: "BMS_Hybrid_01（高压电池）"),
        CANPreset(id: "3B1", label: "DC_Hybrid_01（DC/DC）")
    ]

    @Published var attached = false
    @Published var busy = false
    @Published var status = ""
    @Published var basicRows: [BasicRow] = []
    @Published var pidRows: [PIDRow] = []
    @Published var udsRows: [UDSRow] = []
    @Published var monitorID = "366"
    @Published var monitorRaw = ""
    @Published var monitorSummary = ""
    @Published var terminalInput = ""
    @Published var terminalLog: [TerminalEntry] = []

    private var session: ELM327Session?
    private weak var model: AppModel?

    // MARK: - 进入 / 退出

    func attach(_ model: AppModel) async {
        self.model = model
        if session == nil {
            session = await model.beginProbe()
        }
        attached = session != nil
        status = attached ? "已暂停轮询，独占会话" : "当前不是真实连接（演示模式下不能探测）"
    }

    func detach() {
        session = nil
        attached = false
        model?.endProbe()
        model = nil
    }

    // MARK: - 基础信息

    func runBasic() {
        guard !busy, let s = session else { return }
        busy = true
        status = "读取适配器信息…"
        Task { @MainActor in
            defer { self.busy = false }
            var rows: [BasicRow] = []
            for cmd in ["ATI", "ATRV", "ATDPN", "ATDP"] {
                let resp = (try? await s.send(cmd, timeout: 2.0)).map { ELMResponseParser.text($0) } ?? "超时"
                rows.append(BasicRow(key: cmd, value: resp.isEmpty ? "(空)" : resp))
            }
            if let raw = try? await s.send("0902", timeout: 5.0) {
                rows.append(BasicRow(key: "VIN (0902)", value: ELMResponseParser.parseMode09VIN(raw) ?? ELMResponseParser.text(raw)))
            } else {
                rows.append(BasicRow(key: "VIN (0902)", value: "无响应/超时"))
            }
            self.basicRows = rows
            self.status = "基础探测完成"
        }
    }

    // MARK: - PID 扫描

    func runPIDScan() {
        guard !busy, let s = session else { return }
        busy = true
        status = "扫描支持的 PID…"
        Task { @MainActor in
            defer { self.busy = false }
            var supported = Set<UInt8>()
            for base: UInt8 in [0x00, 0x20, 0x40, 0x60, 0x80, 0xA0] {
                guard let raw = try? await s.send(String(format: "01%02X", base), timeout: 1.5) else { continue }
                if let set = ELMResponseParser.parseSupportedMask(raw, base: base) {
                    supported.formUnion(set)
                }
            }
            let sorted = supported.subtracting(PIDCatalog.maskPIDs).sorted()
            var rows: [PIDRow] = []
            for (idx, pid) in sorted.enumerated() {
                let cmd = String(format: "01%02X", pid)
                self.status = "测试 \(cmd)（\(idx + 1)/\(sorted.count)）"
                let raw = (try? await s.send(cmd, timeout: 1.2)) ?? ""
                let data = ELMResponseParser.parseMode01(raw, lengths: PIDCatalog.dataLengths)?[pid]
                let name = PIDCatalog.byID[pid]?.name ?? "未收录 PID"
                let decoded: String
                if let data, let def = PIDCatalog.byID[pid] {
                    decoded = "\(def.format(def.decode(data))) \(def.unit)"
                } else if let data {
                    decoded = data.map { String(format: "%02X", $0) }.joined(separator: " ")
                } else {
                    decoded = "无数据"
                }
                rows.append(PIDRow(pid: pid, name: name, cmd: cmd,
                                   response: ELMResponseParser.text(raw), decoded: decoded, ok: data != nil))
                self.pidRows = rows
            }
            self.status = "PID 扫描完成：支持 \(sorted.count) 项"
        }
    }

    // MARK: - UDS 模块探测

    private func tolerant(_ s: ELM327Session, _ cmd: String, _ timeout: TimeInterval = 1.0) async -> String {
        (try? await s.send(cmd, timeout: timeout)) ?? ""
    }

    private func restoreAfterUDS(_ s: ELM327Session) async {
        _ = await tolerant(s, "ATH0", 0.8)
        _ = await tolerant(s, "ATSH 7DF", 0.8)
        _ = await tolerant(s, "ATAR", 0.8)
        _ = await tolerant(s, "ATST 32", 0.8)
    }

    func runUDS() {
        guard !busy, let s = session else { return }
        busy = true
        status = "UDS 模块探测…"
        Task { @MainActor in
            defer { self.busy = false }
            _ = await self.tolerant(s, "ATSP6")
            _ = await self.tolerant(s, "ATH1")
            _ = await self.tolerant(s, "ATCAF1")
            _ = await self.tolerant(s, "ATST 32")
            _ = await self.tolerant(s, "ATSH 7DF")
            _ = await self.tolerant(s, "ATAR")

            var rows: [UDSRow] = []

            // 1) 功能广播：一次让所有在线模块报零件号
            var broadcast: [String] = []
            for _ in 0..<2 {
                let r = await self.tolerant(s, "22F187", 1.5)
                let t = ELMResponseParser.text(r)
                if !t.isEmpty { broadcast.append(t) }
            }
            rows.append(UDSRow(address: "广播 7DF", response: broadcast.joined(separator: "\n").isEmpty ? "无应答" : broadcast.joined(separator: "\n---\n"),
                               note: "22 F1 87 零件号（多模块应答）", ok: !broadcast.isEmpty))
            self.udsRows = rows

            // 2) 逐个物理地址探测（只读服务 0x22，不写、不清码、不进扩展会话）
            let candidates: [(String, String)] = [
                ("7E0", "7E8"), ("7E1", "7E9"), ("7E2", "7EA"), ("7E3", "7EB"),
                ("713", "77D"), ("712", "77C"), ("714", "77E"), ("715", "77F"),
                ("710", "77A"), ("711", "77B"), ("716", "780"),
                ("746", "7B0"), ("752", "7BC"), ("753", "7BD")
            ]
            for (tx, rx) in candidates {
                self.status = "探测 \(tx) → \(rx)…"
                _ = await self.tolerant(s, "ATSH \(tx)", 0.8)
                _ = await self.tolerant(s, "ATCRA \(rx)", 0.8)
                let raw = await self.tolerant(s, "22F187", 1.3)
                let text = ELMResponseParser.text(raw)
                let part = ELMResponseParser.extractPartNumber(raw)
                let note: String
                let ok: Bool
                if let part, !part.isEmpty {
                    note = "零件号 \(part)"
                    ok = true
                } else if text.isEmpty || text.uppercased().contains("NO DATA") || text.uppercased().contains("TIMEOUT") {
                    note = "无应答"
                    ok = false
                } else if text.uppercased().contains("7F") {
                    note = "有模块应答，但拒绝该 DID（7F）"
                    ok = true
                } else {
                    note = "有应答"
                    ok = true
                }
                rows.append(UDSRow(address: "\(tx) → \(rx)", response: text.isEmpty ? "超时" : text, note: note, ok: ok))
                self.udsRows = rows
            }
            await self.restoreAfterUDS(s)
            self.status = "模块探测完成"
        }
    }

    // MARK: - CAN 监听

    func runMonitor() {
        guard !busy, let s = session else { return }
        var id = monitorID.uppercased().trimmingCharacters(in: .whitespaces)
        if id.hasPrefix("0X") { id.removeFirst(2) }
        guard id.count == 3, id.allSatisfy({ $0.isHexDigit }) else {
            monitorSummary = "请输入 3 位十六进制 CAN ID，例如 366"
            return
        }
        busy = true
        monitorRaw = ""
        monitorSummary = "正在监听 0x\(id) 共 5 秒…请配合操作转向灯 / 开启 ACC"
        Task { @MainActor in
            defer { self.busy = false }
            do {
                let raw = try await s.monitor(canID: id, duration: 5.0)
                let lines = raw.split(whereSeparator: { $0 == "\r" || $0 == "\n" })
                    .map { String($0).trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty && $0 != ">" }
                self.monitorRaw = lines.suffix(160).joined(separator: "\n")
                let frames = ELMResponseParser.parseCANFrames(raw)
                var summary = ELMResponseParser.summarizeCANFrames(frames)
                if !frames.isEmpty { summary = "ID 0x\(id)   " + summary }
                self.monitorSummary = summary
            } catch {
                self.monitorSummary = "错误：\((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)"
            }
        }
    }

    // MARK: - 原始终端

    func sendTerminal() {
        guard !busy, let s = session else { return }
        let cmd = terminalInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cmd.isEmpty else { return }
        if cmd.uppercased().hasPrefix("ATMA") {
            append(cmd: cmd, resp: "请到「CAN 监听」页发送 ATMA（终端里发会一直等不到提示符）")
            return
        }
        terminalInput = ""
        busy = true
        Task { @MainActor in
            defer { self.busy = false }
            do {
                let raw = try await s.send(cmd, timeout: 3.0)
                let lines = raw.split(whereSeparator: { $0 == "\r" || $0 == "\n" })
                    .map { String($0).trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty && $0 != ">" }
                self.append(cmd: cmd, resp: lines.isEmpty ? "(空)" : lines.joined(separator: "\n"))
            } catch {
                self.append(cmd: cmd, resp: "[错误] \((error as? LocalizedError)?.errorDescription ?? error.localizedDescription)")
            }
        }
    }

    private func append(cmd: String, resp: String) {
        terminalLog.append(TerminalEntry(command: cmd, response: resp))
        if terminalLog.count > 80 { terminalLog.removeFirst(terminalLog.count - 80) }
    }

    /// 生成一份纯文本报告，便于复制发给别人（或 AI）做离线分析。
    func buildReport() -> String {
        var out = "=== Passat Cluster Probe Report ===\n"
        if let m = model {
            let pidList = m.supportedDataPIDs.sorted().map { String(format: "%02X", $0) }.joined(separator: " ")
            let vinText = m.vin ?? "-"
            out += "adapter: \(m.adapterInfo)\nVIN: \(vinText)\nPIDs: \(pidList)\n"
        }
        out += "\n[Basic]\n"
        for r in basicRows { out += "\(r.key): \(r.value)\n" }
        out += "\n[PID Scan]\n"
        for r in pidRows { out += "\(r.cmd) \(r.name): \(r.ok ? r.decoded : "无数据")  raw=[\(r.response)]\n" }
        out += "\n[UDS]\n"
        for r in udsRows { out += "\(r.address): \(r.note)  raw=[\(r.response.replacingOccurrences(of: "\n", with: " / "))]\n" }
        if !monitorSummary.isEmpty {
            out += "\n[CAN Monitor 0x\(monitorID)]\n\(monitorSummary)\nSample:\n\(monitorRaw)\n"
        }
        return out
    }
}
