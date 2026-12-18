import Foundation

/// ELM327 文本响应的纯函数解析（不依赖 UIKit / CoreBluetooth，方便单元测试与复用）。
enum ELMResponseParser {

    // MARK: - 基础整理

    /// 按 CR/LF 拆行，去掉空行、单独的回显提示符 ">"，并 trim。
    static func lines(_ raw: String) -> [String] {
        raw.split(whereSeparator: { $0 == "\r" || $0 == "\n" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && $0 != ">" }
    }

    /// 纯文本类 AT 指令响应的可读形式（多行用 " | " 连接）。
    static func text(_ raw: String) -> String {
        let ls = lines(raw)
        if ls.isEmpty { return "" }
        // 过滤掉 ELM 的进度噪声
        let filtered = ls.filter { !$0.uppercased().hasPrefix("SEARCHING") }
        let joined = (filtered.isEmpty ? ls : filtered).joined(separator: " | ")
        return joined.trimmingCharacters(in: CharacterSet(charactersIn: "> "))
    }

    static func isNoData(_ raw: String) -> Bool {
        let u = raw.uppercased()
        return u.contains("NO DATA") || u.contains("UNABLE TO CONNECT") || u.contains("CAN ERROR")
            || u.contains("BUS ERROR") || u.contains("BUS INIT") || u.contains("STOPPED")
            || u.contains("ERROR") || u.contains("?")
    }

    static func isHexToken(_ t: String) -> Bool {
        !t.isEmpty && t.allSatisfy { $0.isHexDigit }
    }

    /// 去掉多帧行号标签，例如 "0: 49 02 01" -> "49 02 01"。
    static func stripLineLabel(_ line: String) -> String {
        let chars = Array(line)
        if chars.count >= 2, chars[1] == ":" {
            return String(chars.dropFirst(2)).trimmingCharacters(in: .whitespaces)
        }
        return line
    }

    // MARK: - 十六进制数据提取

    /// 把所有“数据行”转成字节。忽略 SEARCHING... / BUS INIT 等噪声行。
    /// 若响应是 NO DATA / 错误文本则返回 nil。
    static func dataBytes(_ raw: String) -> [UInt8]? {
        let ls = lines(raw)
        if ls.isEmpty { return nil }
        var out: [UInt8] = []
        var sawData = false
        for line in ls {
            let body = stripLineLabel(line)
            let tokens = body.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            guard !tokens.isEmpty else { continue }
            // 一行必须全部是 2 位十六进制 token 才算数据行（兼容 ATS0 无空格写法）
            let compact = tokens.joined()
            if tokens.allSatisfy({ isHexToken($0) && $0.count % 2 == 0 }) || (tokens.count == 1 && isHexToken(compact) && compact.count % 2 == 0) {
                if compact.count % 2 != 0 { continue }
                var ok = true
                var bytes: [UInt8] = []
                var i = compact.startIndex
                while i < compact.endIndex {
                    let j = compact.index(i, offsetBy: 2)
                    guard let b = UInt8(compact[i..<j], radix: 16) else { ok = false; break }
                    bytes.append(b)
                    i = j
                }
                if ok { out.append(contentsOf: bytes); sawData = true }
            }
        }
        return sawData ? out : nil
    }

    // MARK: - Mode 01

    /// 解析 Mode 01 响应（支持单 PID 与多 PID，例如 "410D00" 或 "41 0D 00 0C 1A F3"）。
    /// 返回 pid -> 数据字节（不含 PID 本身）。负响应（7F）或无法解析返回 nil。
    static func parseMode01(_ raw: String, lengths: [UInt8: Int]) -> [UInt8: [UInt8]]? {
        guard let bytes = dataBytes(raw), bytes.count >= 3 else { return nil }
        if bytes[0] == 0x7F { return nil }
        guard bytes[0] == 0x41 else { return nil }
        var result: [UInt8: [UInt8]] = [:]
        var i = 1
        while i < bytes.count {
            let pid = bytes[i]
            guard let n = lengths[pid] else { break }
            guard i + 1 + n <= bytes.count else { break }
            result[pid] = Array(bytes[(i + 1)..<(i + 1 + n)])
            i += 1 + n
        }
        return result.isEmpty ? nil : result
    }

    /// 解析 0100 / 0120 / ... 支持位图，返回该段内被置位的 PID 集合。
    static func parseSupportedMask(_ raw: String, base: UInt8) -> Set<UInt8>? {
        guard let bytes = dataBytes(raw), bytes.count >= 6 else { return nil }
        guard bytes[0] == 0x41, bytes[1] == base else { return nil }
        let mask = (UInt32(bytes[2]) << 24) | (UInt32(bytes[3]) << 16) | (UInt32(bytes[4]) << 8) | UInt32(bytes[5])
        var set = Set<UInt8>()
        for i in 0..<32 {
            if (mask >> (31 - i)) & 1 == 1 {
                let pid = UInt16(base) + 1 + UInt16(i)
                if pid <= 0xFF { set.insert(UInt8(pid)) }
            }
        }
        return set
    }

    // MARK: - Mode 09 (VIN)

    /// 解析 0902 的 VIN（多帧时带 "0: / 1:" 行号）。取末尾 17 位字母数字。
    static func parseMode09VIN(_ raw: String) -> String? {
        guard let bytes = dataBytes(raw) else { return nil }
        // 49 02 01 <17 bytes VIN>
        guard bytes.count >= 4, bytes[0] == 0x49, bytes[1] == 0x02 else { return nil }
        let payload = bytes.dropFirst(3).filter { $0 >= 0x20 && $0 <= 0x7E }
        guard let s = String(bytes: payload, encoding: .ascii) else { return nil }
        let cleaned = s.filter { $0.isLetter || $0.isNumber }
        guard cleaned.count >= 11 else { return nil }
        return cleaned.count > 17 ? String(cleaned.suffix(17)) : cleaned
    }

    // MARK: - UDS ReadDataByIdentifier (service 22)

    /// 解析 UDS `22 xxxx` 读出的 DID 数据字节（不含 62 / DID 回显）。
    /// 兼容单帧（ATH0 下 `62 DID ...`）与 ISO-TP 多帧（首帧 `10 LL 62 DID ...` + 连续帧 `21 ...`）。
    /// 负响应（7F）、DID 不匹配、无数据均返回 nil。
    static func parseUDSData(_ raw: String, did: String) -> [UInt8]? {
        guard did.count == 4,
              let d0 = UInt8(String(did.prefix(2)), radix: 16),
              let d1 = UInt8(String(did.suffix(2)), radix: 16) else { return nil }
        if raw.uppercased().contains("NO DATA") { return nil }

        var payload: [UInt8] = []
        for line in lines(raw) {
            let body = stripLineLabel(line)
            let toks = body.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
            var bytes: [UInt8] = []
            for t in toks where t.count == 2 {
                if let b = UInt8(t, radix: 16) { bytes.append(b) }
            }
            guard let first = bytes.first else { continue }
            if (first & 0xF0) == 0x10 {
                // ISO-TP 首帧：10 LL 62 DID ...，跳 PCI 2 字节，保留 62+DID
                payload.append(contentsOf: bytes.dropFirst(2))
            } else if (first & 0xF0) == 0x20 {
                // ISO-TP 连续帧：21 ...，跳 PCI 1 字节
                payload.append(contentsOf: bytes.dropFirst(1))
            } else if let sidx = bytes.firstIndex(of: 0x62) {
                // 单帧（ATH0 的 `62 DID ...` 或 ATH1 带 DLC 的 `04 62 DID ...`）
                payload.append(contentsOf: bytes[sidx...])
            }
        }
        guard let idx = payload.firstIndex(of: 0x62),
              idx + 2 < payload.count,
              payload[idx + 1] == d0, payload[idx + 2] == d1,
              payload.count > idx + 3 else { return nil }
        return Array(payload[(idx + 3)...])
    }

    // MARK: - 诊断仪辅助

    /// 从带头的 UDS 响应里尽力抽取零件号 ASCII（22 F1 87 → 62 F1 87 <ascii>）。
    static func extractPartNumber(_ raw: String) -> String? {
        let tokens = raw.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard let i = tokens.firstIndex(of: "62"), tokens.count > i + 3,
              tokens[i + 1].uppercased() == "F1", tokens[i + 2].uppercased() == "87" else { return nil }
        var bytes: [UInt8] = []
        for t in tokens[(i + 3)...] {
            guard t.count == 2, let b = UInt8(t, radix: 16) else { continue }
            bytes.append(b)
        }
        let ascii = bytes.filter { $0 >= 0x20 && $0 <= 0x7E }
        guard let s = String(bytes: ascii, encoding: .ascii), !s.isEmpty else { return nil }
        return s.trimmingCharacters(in: .whitespaces)
    }

    /// 解析 ELM327 CAN 监听帧：形如 "366 8 00 11 22 33 44 55 66 77"（ATH1 + ATCRA）。
    static func parseCANFrames(_ raw: String) -> [(id: String, data: [UInt8])] {
        var frames: [(id: String, data: [UInt8])] = []
        for line in lines(raw) {
            let tokens = line.split(whereSeparator: { $0.isWhitespace }).map {
                $0.trimmingCharacters(in: CharacterSet(charactersIn: ":"))
            }
            guard tokens.count >= 3 else { continue }
            let id = tokens[0].uppercased()
            guard isHexToken(id), id.count == 3 else { continue }
            // 第二个 token 通常是 DLC(8)，如果它是 "8" 就跳过
            var rest = Array(tokens.dropFirst())
            if let first = rest.first, first == "8" || first == "7" || first == "6" { rest.removeFirst() }
            var data: [UInt8] = []
            for t in rest {
                if t.count == 2, let b = UInt8(t, radix: 16) { data.append(b) }
            }
            if !data.isEmpty { frames.append((id, data)) }
        }
        return frames
    }

    /// 对监听到的帧做逐字节变化统计，帮用户快速定位“哪一位在随转向灯/ACC 变化”。
    static func summarizeCANFrames(_ frames: [(id: String, data: [UInt8])]) -> String {
        guard !frames.isEmpty else { return "没有捕获到该 ID 的帧。" }
        let maxLen = frames.map { $0.data.count }.max() ?? 0
        var out = "帧数：\(frames.count)   最大数据长度：\(maxLen) 字节\n"
        out += "字节位  不同取值数  最小~最大\n"
        for i in 0..<maxLen {
            let values = frames.compactMap { i < $0.data.count ? $0.data[i] : nil }
            let uniq = Set(values)
            let mn = values.min() ?? 0, mx = values.max() ?? 0
            let mark = uniq.count > 1 ? "  <-- 变化" : ""
            out += String(format: "  D%d      %2d         0x%02X~0x%02X%@\n", i, uniq.count, mn, mx, mark)
        }
        return out
    }
}
