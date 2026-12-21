import Foundation

/// 把“字节链路”包装成 ELM327 的“发一条命令 → 等到 > 提示符”的串行会话。
/// 所有方法都在主线程（MainActor）串行执行，绝不并发发两条指令。
@MainActor
final class ELM327Session {

    private let link: OBDByteLink
    private var buffer = ""
    private var pending: CheckedContinuation<String, Error>?
    private var timeoutTask: Task<Void, Never>?
    private var needsResync = false
    private var isMonitoring = false

    private(set) var isReady = false
    private(set) var adapterVersion = ""
    private(set) var protocolNumber = ""          // 例如 "6"（ISO 15765-4 CAN 11/500）
    private(set) var protocolDescription = ""
    /// 上一条指令的往返耗时（写 → 收到 ">"），供界面显示链路延迟（ms）。
    private(set) var lastLatency: TimeInterval?

    /// 原始收发日志（方向, 文本），供“调试日志”用。
    var trafficLogger: ((String, String) -> Void)?

    init(link: OBDByteLink) {
        self.link = link
        link.onData = { [weak self] data in
            self?.handleIncoming(data)
        }
    }

    func invalidate() {
        timeoutTask?.cancel()
        timeoutTask = nil
        let cont = pending
        pending = nil
        cont?.resume(throwing: OBDLinkError.notConnected)
        link.onData = nil
    }

    // MARK: - 数据入口

    private func handleIncoming(_ data: Data) {
        let chunk = String(decoding: data, as: UTF8.self)
        buffer += chunk

        // 监听模式下（ATMA）不主动截断：让 buffer 一直累积；但一旦我们在等停止后的提示符（pending 不为空），照常结算。
        if isMonitoring && pending == nil { return }

        guard buffer.contains(">") else { return }
        let response = extractPromptResponse()
        if let cont = pending {
            pending = nil
            timeoutTask?.cancel()
            timeoutTask = nil
            cont.resume(returning: response ?? "")
        }
        // pending 为空时（例如超时后的迟到响应 / 残余提示符）：直接丢弃，避免污染下一条命令。
    }

    /// 取出到第一个 '>' 为止的响应，并清空缓冲。
    private func extractPromptResponse() -> String? {
        guard let idx = buffer.firstIndex(of: ">") else { return nil }
        let resp = String(buffer[..<idx])
        buffer = ""
        return resp
    }

    // MARK: - 收发原语

    private func awaitPrompt(timeout: TimeInterval, command: String) async throws -> String {
        if let r = extractPromptResponse() { return r }
        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<String, Error>) in
            self.pending = cont
            self.timeoutTask?.cancel()
            self.timeoutTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(max(0.05, timeout) * 1_000_000_000))
                guard !Task.isCancelled else { return }
                self?.timeoutFired(command: command)
            }
        }
    }

    private func timeoutFired(command: String) {
        guard let cont = pending else { return }
        pending = nil
        timeoutTask = nil
        needsResync = true
        cont.resume(throwing: OBDLinkError.commandTimeout(command))
    }

    /// 超时后链路里可能还有迟到的响应/残余提示符；发一个空行把状态拉回同步。
    private func resync() async {
        needsResync = false
        buffer = ""
        try? await link.write(Data("\r".utf8))
        _ = try? await awaitPrompt(timeout: 0.7, command: "resync")
        try? await Task.sleep(nanoseconds: 60_000_000)
        needsResync = false
        buffer = ""
    }

    /// 发送一条 ELM327 指令并返回 ">" 之前的原始文本。
    @discardableResult
    func send(_ command: String, timeout: TimeInterval = 2.5) async throws -> String {
        if needsResync { await resync() }
        buffer = ""
        trafficLogger?("TX", command)
        let sentAt = Date()
        do {
            try await link.write(Data((command + "\r").utf8))
        } catch {
            throw error
        }
        let resp = try await awaitPrompt(timeout: timeout, command: command)
        lastLatency = Date().timeIntervalSince(sentAt)
        trafficLogger?("RX", resp)
        return resp
    }

    /// 容错发送：不关心返回内容（AT 配置指令用），超时也不抛。
    private func sendTolerant(_ command: String, timeout: TimeInterval = 1.0) async {
        _ = try? await send(command, timeout: timeout)
    }

    /// AT 配置指令专用：超时**不触发重量级 resync**。
    ///
    /// 克隆 ELM327 对 AT 指令偶发不回 `>` 是常态。走普通 `send` 时 `timeoutFired`
    /// 会置 `needsResync`，导致下一条指令先执行 `resync()`（发空行 + 等 0.7s + 60ms），
    /// 一次就白吃近 0.8 秒，且会连锁拖慢整轮 —— 这是「延迟降不下来」的隐藏主因。
    /// AT 指令不改变链路状态，超时只需清缓冲，无需 resync。
    func sendQuiet(_ command: String, timeout: TimeInterval = 0.25) async {
        buffer = ""
        trafficLogger?("TX", command)
        do {
            try await link.write(Data((command + "\r").utf8))
            let resp = try await awaitPrompt(timeout: timeout, command: command)
            trafficLogger?("RX", resp)
        } catch {
            buffer = ""
            needsResync = false
        }
    }

    // MARK: - 初始化

    /// 连接后的初始化。
    /// 注意：故意不发 ATZ —— 部分 BLE 版 ELM327 收到 ATZ 会重启蓝牙导致断连；
    /// 用 ATE0/ATL0/ATH0/ATCAF1/ATSH 7DF/ATAR/ATSP0 已足够把适配器拉到已知状态。
    func initialize() async throws {
        isReady = false
        _ = try await send("ATE0", timeout: 2.0)
        await sendTolerant("ATL0")
        await sendTolerant("ATH0")
        await sendTolerant("ATCAF1")
        await sendTolerant("ATSH 7DF")
        await sendTolerant("ATAR")
        await sendTolerant("ATSP0")

        let ver = try await send("ATI", timeout: 2.0)
        adapterVersion = ELMResponseParser.text(ver)
        if adapterVersion.isEmpty { adapterVersion = "ELM327" }

        // 第一条 OBD 请求会触发自动协议搜索，给足 10 秒。
        _ = try await send("0100", timeout: 10.0)

        // 读当前协议号：A6 = 自动识别到 6；6 = 已锁定 6
        if let raw = try? await send("ATDPN", timeout: 1.5) {
            var p = ELMResponseParser.text(raw).uppercased().trimmingCharacters(in: .whitespaces)
            if p.hasPrefix("A") { p.removeFirst() }
            if !p.isEmpty, p.count <= 2, p.allSatisfy({ $0.isHexDigit }) {
                protocolNumber = p
                // 锁定协议，后续每条请求不用再自动搜索
                await sendTolerant("ATSP" + p)
            }
        }
        if let raw = try? await send("ATDP", timeout: 1.5) {
            protocolDescription = ELMResponseParser.text(raw)
        }
        if protocolDescription.isEmpty { protocolDescription = "自动识别 (ATSP0)" }
        isReady = true
    }

    // MARK: - CAN 监听（Signal Lab）

    /// 用 ATCRA 过滤单个 CAN ID 并 ATMA 监听指定秒数，返回捕获期间的原始文本。
    /// 注意：调用方必须先暂停轮询；本方法结束后会恢复 ATH0 / ATCAF1 / 自动接收。
    func monitor(canID: String, duration: TimeInterval) async throws -> String {
        let id = canID.uppercased().filter { $0.isHexDigit }
        guard id.count == 3 else { throw OBDLinkError.protocolError("CAN ID 需为 3 位十六进制，例如 366") }
        if needsResync { await resync() }

        await sendTolerant("ATSP6", timeout: 1.0)
        await sendTolerant("ATCAF0", timeout: 1.0)
        await sendTolerant("ATH1", timeout: 1.0)
        await sendTolerant("ATCRA" + id, timeout: 1.0)

        buffer = ""
        isMonitoring = true
        trafficLogger?("TX", "ATMA (filter \(id))")
        try await link.write(Data("ATMA\r".utf8))
        try await Task.sleep(nanoseconds: UInt64(max(0.2, duration) * 1_000_000_000))

        // 如果 ELM 自己因为 BUFFER FULL 停了，就不需要再发停止字符
        if !buffer.contains(">") {
            try? await link.write(Data("x".utf8))
        }

        let resp: String
        do {
            resp = try await awaitPrompt(timeout: 1.5, command: "ATMA")
        } catch {
            isMonitoring = false
            buffer = ""
            throw error
        }
        isMonitoring = false
        try? await Task.sleep(nanoseconds: 150_000_000)
        buffer = ""

        // 恢复普通轮询状态
        await sendTolerant("ATCAF1", timeout: 1.0)
        await sendTolerant("ATH0", timeout: 1.0)
        await sendTolerant("ATSH 7DF", timeout: 1.0)
        await sendTolerant("ATAR", timeout: 1.0)
        await sendTolerant("ATSP6", timeout: 1.0)
        return resp
    }
}
