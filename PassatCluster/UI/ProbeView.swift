import SwiftUI
import UIKit

struct ProbeView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @StateObject private var probe = ProbeController()
    @State private var tab: ProbeTab = .basic

    enum ProbeTab: String, CaseIterable, Identifiable {
        case basic = "基础"
        case pids = "PID 扫描"
        case uds = "模块探测"
        case can = "CAN 监听"
        case terminal = "终端"
        var id: String { rawValue }
    }

    var body: some View {
        ZStack {
            Color(white: 0.04).ignoresSafeArea()

            if model.mode != .real {
                unavailableView
            } else {
                VStack(spacing: 0) {
                    topBar
                    Divider().overlay(Color.white.opacity(0.08))
                    Group {
                        switch tab {
                        case .basic: BasicTab(probe: probe)
                        case .pids: PIDScanTab(probe: probe)
                        case .uds: UDSTab(probe: probe)
                        case .can: CANTab(probe: probe)
                        case .terminal: TerminalTab(probe: probe)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .preferredColorScheme(.dark)
        .task {
            await probe.attach(model)
        }
        .onDisappear {
            probe.detach()
        }
    }

    private var unavailableView: some View {
        VStack(spacing: 12) {
            Image(systemName: "wrench.and.screwdriver").font(.system(size: 30)).foregroundStyle(ClusterTheme.textDim)
            Text("请先连接真实适配器").font(ClusterTheme.rounded(18, .bold)).foregroundStyle(.white)
            Text("演示模式下不能做协议探测。请关闭本页，在连接页选择 Vgate iCar Pro 2S 并连接车辆。")
                .font(ClusterTheme.rounded(12.5, .medium)).foregroundStyle(ClusterTheme.textDim)
            Button("关闭") { dismiss() }
                .font(ClusterTheme.rounded(13, .bold)).foregroundStyle(.black)
                .padding(.horizontal, 22).padding(.vertical, 8)
                .background(Capsule().fill(ClusterTheme.green))
                .buttonStyle(.plain)
        }
        .padding(24)
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Text("协议探测台")
                .font(ClusterTheme.rounded(16, .bold))
                .foregroundStyle(.white)
            Text(model.adapterInfo)
                .font(ClusterTheme.rounded(11, .medium))
                .foregroundStyle(ClusterTheme.textDim)
                .lineLimit(1)

            Spacer(minLength: 8)

            HStack(spacing: 4) {
                ForEach(ProbeTab.allCases) { t in
                    Button {
                        tab = t
                    } label: {
                        Text(t.rawValue)
                            .font(ClusterTheme.rounded(12, .semibold))
                            .foregroundStyle(tab == t ? .black : Color.white.opacity(0.8))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(tab == t ? ClusterTheme.green : Color.white.opacity(0.07))
                            )
                    }
                    .buttonStyle(.plain)
                }
            }

            Spacer(minLength: 8)

            if probe.busy {
                ProgressView().controlSize(.small)
            }
            Text(probe.status)
                .font(ClusterTheme.rounded(11, .medium))
                .foregroundStyle(ClusterTheme.textDim)
                .lineLimit(1)
                .frame(maxWidth: 190, alignment: .trailing)

            Button {
                UIPasteboard.general.string = probe.buildReport()
                probe.status = "报告已复制到剪贴板"
            } label: {
                Label("复制报告", systemImage: "doc.on.doc")
                    .font(ClusterTheme.rounded(11.5, .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(.horizontal, 9).padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.08)))
            }
            .buttonStyle(.plain)

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white.opacity(0.8))
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(Color.white.opacity(0.08)))
            }
            .buttonStyle(.plain)
            .disabled(probe.busy)
            .opacity(probe.busy ? 0.4 : 1)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 9)
    }
}

// MARK: - 通用小组件

private struct ProbeActionButton: View {
    let title: String
    let icon: String
    let disabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(ClusterTheme.rounded(13, .bold))
                .foregroundStyle(.black)
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(ClusterTheme.green))
                .opacity(disabled ? 0.4 : 1)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }
}

private struct SectionCard<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(ClusterTheme.rounded(11.5, .bold))
                .foregroundStyle(.white.opacity(0.75))
            content
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(radius: 12)
    }
}

// MARK: - 1) 基础

private struct BasicTab: View {
    @ObservedObject var probe: ProbeController

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    ProbeActionButton(title: probe.busy ? "探测中…" : "开始基础探测", icon: "info.circle.fill", disabled: probe.busy || !probe.attached) {
                        probe.runBasic()
                    }
                    Text("读取适配器版本（ATI）、供电电压（ATRV）、协议号（ATDPN）、协议描述（ATDP）、VIN（0902）。只读，不改车。")
                        .font(ClusterTheme.rounded(11.5, .medium))
                        .foregroundStyle(ClusterTheme.textDim)
                }

                if probe.basicRows.isEmpty {
                    placeholder("点上方按钮开始。")
                } else {
                    SectionCard(title: "适配器与车辆") {
                        VStack(spacing: 0) {
                            ForEach(probe.basicRows) { row in
                                HStack(alignment: .top, spacing: 10) {
                                    Text(row.key)
                                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                                        .foregroundStyle(ClusterTheme.green)
                                        .frame(width: 130, alignment: .leading)
                                    Text(row.value)
                                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                                        .foregroundStyle(.white.opacity(0.9))
                                        .textSelection(.enabled)
                                    Spacer(minLength: 0)
                                }
                                .padding(.vertical, 6)
                                Divider().overlay(Color.white.opacity(0.06))
                            }
                        }
                    }
                }
            }
            .padding(18)
        }
    }
}

// MARK: - 2) PID 扫描

private struct PIDScanTab: View {
    @ObservedObject var probe: ProbeController

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                ProbeActionButton(title: probe.busy ? "执行中…" : "开始扫描 PID", icon: "list.bullet.rectangle", disabled: probe.busy || !probe.attached) {
                    probe.runPIDScan()
                }
                Text("先用 0100/0120/… 位图问出 ECU 声明支持的 PID，再逐个发 01XX 实测。每项都会记录原始响应，方便分辨“声明了但没数据”的情况。")
                    .font(ClusterTheme.rounded(11.5, .medium))
                    .foregroundStyle(ClusterTheme.textDim)
                Spacer()
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)

            if probe.pidRows.isEmpty {
                placeholder("还没有扫描结果。")
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(probe.pidRows) { row in
                            HStack(spacing: 10) {
                                Image(systemName: row.ok ? "checkmark.circle.fill" : "xmark.circle")
                                    .font(.system(size: 12))
                                    .foregroundStyle(row.ok ? ClusterTheme.green : ClusterTheme.red.opacity(0.8))
                                    .frame(width: 16)
                                Text(row.cmd)
                                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                                    .foregroundStyle(.white)
                                    .frame(width: 54, alignment: .leading)
                                Text(row.name)
                                    .font(ClusterTheme.rounded(12, .semibold))
                                    .foregroundStyle(.white.opacity(0.88))
                                    .frame(width: 130, alignment: .leading)
                                Text(row.decoded)
                                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(row.ok ? ClusterTheme.green : ClusterTheme.textDim)
                                    .frame(width: 110, alignment: .leading)
                                Text(row.response.replacingOccurrences(of: "\n", with: " "))
                                    .font(.system(size: 10.5, weight: .regular, design: .monospaced))
                                    .foregroundStyle(ClusterTheme.textDim)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.035)))
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 16)
                }
            }
        }
    }
}

// MARK: - 3) UDS 模块探测

private struct UDSTab: View {
    @ObservedObject var probe: ProbeController

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                ProbeActionButton(title: probe.busy ? "探测中…" : "开始探测模块", icon: "cpu", disabled: probe.busy || !probe.attached) {
                    probe.runUDS()
                }
                Text("只发送只读服务 22 F1 87（读零件号）；不发写指令、不清故障码、不进扩展会话。先广播 7DF 一次收集所有在线模块，再逐个物理地址验证。网关后面有哪些模块（BCM / 仪表 / ACC / 变速箱…）决定后续转向灯/ACC 能不能读。")
                    .font(ClusterTheme.rounded(11.5, .medium))
                    .foregroundStyle(ClusterTheme.textDim)
                Spacer()
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)

            if probe.udsRows.isEmpty {
                placeholder("还没有探测结果。")
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(probe.udsRows) { row in
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: row.ok ? "checkmark.circle.fill" : "circle.dashed")
                                    .font(.system(size: 12))
                                    .foregroundStyle(row.ok ? ClusterTheme.green : ClusterTheme.silverDim)
                                    .frame(width: 16)
                                    .padding(.top, 2)
                                Text(row.address)
                                    .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                                    .foregroundStyle(.white)
                                    .frame(width: 112, alignment: .leading)
                                Text(row.note)
                                    .font(ClusterTheme.rounded(11.5, .semibold))
                                    .foregroundStyle(row.ok ? ClusterTheme.green : ClusterTheme.textDim)
                                    .frame(width: 150, alignment: .leading)
                                Text(row.response.replacingOccurrences(of: "\n", with: " ⏎ "))
                                    .font(.system(size: 10.5, weight: .regular, design: .monospaced))
                                    .foregroundStyle(ClusterTheme.textDim)
                                    .lineLimit(2)
                                    .textSelection(.enabled)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.035)))
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 16)
                }
            }
        }
    }
}

// MARK: - 4) CAN 监听

private struct CANTab: View {
    @ObservedObject var probe: ProbeController

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            // 左：选 ID + 操作说明
            VStack(alignment: .leading, spacing: 8) {
                Text("候选 CAN ID（来自大众 MQB DBC）")
                    .font(ClusterTheme.rounded(11.5, .bold))
                    .foregroundStyle(.white.opacity(0.8))

                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(ProbeController.canPresets) { item in
                            Button {
                                probe.monitorID = item.id
                            } label: {
                                HStack(spacing: 8) {
                                    Text("0x\(item.id)")
                                        .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                                        .foregroundStyle(probe.monitorID.uppercased() == item.id ? .black : ClusterTheme.green)
                                        .frame(width: 46, alignment: .leading)
                                    Text(item.label)
                                        .font(ClusterTheme.rounded(11, .medium))
                                        .foregroundStyle(probe.monitorID.uppercased() == item.id ? .black : Color.white.opacity(0.82))
                                        .lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(
                                    RoundedRectangle(cornerRadius: 7)
                                        .fill(probe.monitorID.uppercased() == item.id ? ClusterTheme.green : Color.white.opacity(0.05))
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .frame(maxHeight: 130)

                HStack(spacing: 6) {
                    Text("ID")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(ClusterTheme.textDim)
                    TextField("366", text: $probe.monitorID)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12, weight: .bold, design: .monospaced))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .frame(width: 58)
                        .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(0.08)))
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                    ProbeActionButton(title: probe.busy ? "监听中…" : "监听 5 秒", icon: "waveform.path.ecg", disabled: probe.busy || !probe.attached || modelNotAttached) {
                        probe.runMonitor()
                    }
                    .padding(.leading, 4)
                }

                Text("怎么用：先听 5 秒（灯关着）记下各字节；打转向灯/双闪再听 5 秒，对比摘要里标了「变化」的字节位。ACC 同理：先关，再开（待机/介入各一次）。把「复制报告」的内容发我，就能判断该用哪个 ID/字节。")
                    .font(ClusterTheme.rounded(10.5, .medium))
                    .foregroundStyle(ClusterTheme.textDim)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(width: 330, alignment: .topLeading)

            Divider().overlay(Color.white.opacity(0.07))

            // 右：结果
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if probe.monitorSummary.isEmpty {
                        placeholder("选择左边的 ID，点「监听 5 秒」。")
                    } else {
                        Text(probe.monitorSummary)
                            .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.92))
                            .textSelection(.enabled)
                        if !probe.monitorRaw.isEmpty {
                            Text("原始帧（最多显示最近 160 行）")
                                .font(ClusterTheme.rounded(10.5, .bold))
                                .foregroundStyle(ClusterTheme.textDim)
                            Text(probe.monitorRaw)
                                .font(.system(size: 10, weight: .regular, design: .monospaced))
                                .foregroundStyle(ClusterTheme.textDim)
                                .textSelection(.enabled)
                        }
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var modelNotAttached: Bool { !probe.attached }
}

// MARK: - 5) 原始终端

private struct TerminalTab: View {
    @ObservedObject var probe: ProbeController

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 7) {
                    if probe.terminalLog.isEmpty {
                        placeholder("发送 ELM327 指令，例如 ATI、ATR V、010D（别在这里发 ATMA，去「CAN 监听」页）。")
                    }
                    ForEach(probe.terminalLog) { entry in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("> \(entry.command)")
                                .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                                .foregroundStyle(ClusterTheme.green)
                            Text(entry.response)
                                .font(.system(size: 11.5, weight: .regular, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.85))
                                .textSelection(.enabled)
                        }
                        .padding(9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.04)))
                    }
                }
                .padding(16)
            }

            Divider().overlay(Color.white.opacity(0.08))

            HStack(spacing: 10) {
                TextField("输入指令，如 ATI / 0100 / 09 02", text: $probe.terminalInput)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.07)))
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .onSubmit { probe.sendTerminal() }
                ProbeActionButton(title: "发送", icon: "paperplane.fill", disabled: probe.busy || !probe.attached) {
                    probe.sendTerminal()
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }
}

// MARK: - 占位提示

@ViewBuilder
private func placeholder(_ text: String) -> some View {
    Text(text)
        .font(ClusterTheme.rounded(12, .medium))
        .foregroundStyle(ClusterTheme.textDim)
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
}
