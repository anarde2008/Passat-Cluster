import SwiftUI
import CoreBluetooth

struct ConnectSheet: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var showAll = false

    private var visibleDevices: [DiscoveredDevice] {
        showAll ? model.devices : model.devices.filter { $0.isLikely }
    }

    var body: some View {
        ZStack {
            Color(white: 0.035).ignoresSafeArea()

            HStack(alignment: .top, spacing: 24) {
                leftPanel
                    .frame(width: 290, alignment: .leading)

                rightPanel
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 22)

            VStack {
                HStack {
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white.opacity(0.8))
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(Color.white.opacity(0.08)))
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            .padding(16)
        }
        .preferredColorScheme(.dark)
        .onAppear { model.startScan() }
        .onDisappear { model.stopScan() }
    }

    // MARK: - 左：说明与操作

    private var leftPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("连接 Vgate iCar Pro 2S")
                .font(ClusterTheme.rounded(20, .bold))
                .foregroundStyle(.white)

            HStack(spacing: 6) {
                Circle().fill(bleColor).frame(width: 7, height: 7)
                Text("系统蓝牙：\(BLEOBDTransport.stateText(model.bleState))")
                    .font(ClusterTheme.rounded(12, .medium))
                    .foregroundStyle(ClusterTheme.textDim)
            }

            Text(model.mode.label)
                .font(ClusterTheme.rounded(13, .semibold))
                .foregroundStyle(modeColor)
                .lineLimit(2)

            HStack(spacing: 10) {
                Button {
                    if model.isScanning { model.stopScan() } else { model.startScan() }
                } label: {
                    Label(model.isScanning ? "停止扫描" : "重新扫描", systemImage: model.isScanning ? "stop.circle.fill" : "arrow.clockwise")
                        .font(ClusterTheme.rounded(13, .bold))
                        .foregroundStyle(.black)
                        .frame(width: 130, height: 34)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(ClusterTheme.green))
                }
                .buttonStyle(.plain)

                Button {
                    model.startMock()
                    dismiss()
                } label: {
                    Label("演示模式", systemImage: "play.fill")
                        .font(ClusterTheme.rounded(13, .bold))
                        .foregroundStyle(.white)
                        .frame(width: 130, height: 34)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(0.10)))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Color.white.opacity(0.12), lineWidth: 1))
                }
                .buttonStyle(.plain)
            }

            if model.isRealMode || model.isMockMode {
                Button {
                    model.disconnect()
                    dismiss()
                } label: {
                    Text("断开当前连接")
                        .font(ClusterTheme.rounded(12.5, .semibold))
                        .foregroundStyle(ClusterTheme.red)
                }
                .buttonStyle(.plain)
            }

            if model.isRealMode {
                // 底部 dock 已移除：探测台改从连接面板进入（长按圆盘打开本面板）
                Button {
                    model.showConnectSheet = false
                    model.showProbe = true
                } label: {
                    Label("协议探测台", systemImage: "wrench.and.screwdriver.fill")
                        .font(ClusterTheme.rounded(12.5, .semibold))
                        .foregroundStyle(ClusterTheme.green)
                }
                .buttonStyle(.plain)
            }

            // 设置页入口：与协议探测台同一层级，长按圆盘打开本页后点这里进入。
            Button {
                model.showSettings = true
                model.showConnectSheet = false
            } label: {
                Label("显示设置", systemImage: "slider.horizontal.3")
                    .font(ClusterTheme.rounded(12.5, .semibold))
                    .foregroundStyle(ClusterTheme.green)
            }
            .buttonStyle(.plain)

            if let err = model.bleError ?? model.lastError, !err.isEmpty {
                Text(err)
                    .font(ClusterTheme.rounded(11.5, .medium))
                    .foregroundStyle(ClusterTheme.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)

            VStack(alignment: .leading, spacing: 5) {
                Text("连接步骤")
                    .font(ClusterTheme.rounded(11.5, .bold))
                    .foregroundStyle(.white.opacity(0.85))
                bullet("把适配器插进主驾左下方 OBD 接口（钥匙通电到 ON，不用打火）")
                bullet("无需在 iPhone「设置 → 蓝牙」里配对，直接在本页选择设备")
                bullet("设备名一般是 IOS-Vlink；2S 的 GATT 为 18F0 / 2AF0(通知) / 2AF1(写入)")
                bullet("连不上时拔插一次适配器再点“重新扫描”")
            }

            // 媒体链路诊断：区分「第三方播放器没向系统上报 Now Playing」与「我们解析 key 失败」。
            // 长按圆盘打开本页即可看到，不用抓日志。
            VStack(alignment: .leading, spacing: 4) {
                Text("媒体信息诊断")
                    .font(ClusterTheme.rounded(11.5, .bold))
                    .foregroundStyle(.white.opacity(0.85))
                Text(model.mediaDiagnostic)
                    .font(ClusterTheme.rounded(10, .medium))
                    .foregroundStyle(ClusterTheme.textDim)
                    .fixedSize(horizontal: false, vertical: true)
                    .lineLimit(6)
            }
            .padding(.top, 4)
        }
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text("•").foregroundStyle(ClusterTheme.green)
            Text(text).foregroundStyle(ClusterTheme.textDim).fixedSize(horizontal: false, vertical: true)
        }
        .font(ClusterTheme.rounded(11, .medium))
    }

    private var bleColor: Color {
        switch model.bleState {
        case .poweredOn: return ClusterTheme.green
        case .unknown, .resetting: return ClusterTheme.amber
        default: return ClusterTheme.red
        }
    }

    private var modeColor: Color {
        switch model.mode {
        case .real: return ClusterTheme.green
        case .mock, .connecting: return ClusterTheme.amber
        case .failed: return ClusterTheme.red
        case .idle: return ClusterTheme.textDim
        }
    }

    // MARK: - 右：设备列表

    private var rightPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("附近的蓝牙设备")
                    .font(ClusterTheme.rounded(13, .bold))
                    .foregroundStyle(.white.opacity(0.88))
                if model.isScanning {
                    Text("扫描中…")
                        .font(ClusterTheme.rounded(11, .medium))
                        .foregroundStyle(ClusterTheme.green)
                }
                Spacer()
                Toggle(isOn: $showAll) {
                    Text("显示全部设备").font(ClusterTheme.rounded(11, .medium)).foregroundStyle(ClusterTheme.textDim)
                }
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
                Text("显示全部").font(ClusterTheme.rounded(11, .medium)).foregroundStyle(ClusterTheme.textDim)
            }

            ScrollView {
                LazyVStack(spacing: 7) {
                    if visibleDevices.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("还没有发现设备")
                                .font(ClusterTheme.rounded(13, .semibold))
                                .foregroundStyle(.white.opacity(0.8))
                            Text("确认适配器已插好且车辆已通电；名字应类似 IOS-Vlink。如果列表为空，试试打开右上角「显示全部」看看其他设备名，或拔插适配器后重新扫描。")
                                .font(ClusterTheme.rounded(11.5, .medium))
                                .foregroundStyle(ClusterTheme.textDim)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .glassCard(radius: 12)
                    }

                    ForEach(visibleDevices) { d in
                        Button {
                            model.connect(to: d)
                            dismiss()
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: d.isLikely ? "dot.radiowaves.left.and.right" : "circle.dashed")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(d.isLikely ? ClusterTheme.green : ClusterTheme.textDim)
                                    .frame(width: 22)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(d.name)
                                        .font(ClusterTheme.rounded(13.5, .semibold))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                    Text(d.id.uuidString.prefix(8) + "…")
                                        .font(.system(size: 9.5, design: .monospaced))
                                        .foregroundStyle(ClusterTheme.silverDim)
                                }
                                Spacer(minLength: 4)
                                if d.isLikely {
                                    Text("疑似适配器")
                                        .font(ClusterTheme.rounded(10, .bold))
                                        .foregroundStyle(ClusterTheme.green)
                                        .padding(.horizontal, 7).padding(.vertical, 3)
                                        .background(Capsule().fill(ClusterTheme.green.opacity(0.14)))
                                }
                                Text("\(d.rssi) dBm")
                                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                    .foregroundStyle(ClusterTheme.textDim)
                                    .frame(width: 56, alignment: .trailing)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity)
                            .glassCard(radius: 11)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}
