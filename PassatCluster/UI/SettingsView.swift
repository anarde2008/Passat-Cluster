import SwiftUI

/// 设置页：长按表盘圆盘打开连接页后，从左栏「显示设置」进入。
/// 开关用 @AppStorage 直接落 UserDefaults，AccRoadView 读同一组 key，切页即时生效、无需重启。
struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @AppStorage("accShowChristmasTrees") private var showChristmasTrees = true
    @AppStorage("accShowSkyEffects") private var showSkyEffects = true

    var body: some View {
        ZStack {
            Color(white: 0.035).ignoresSafeArea()

            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("设置")
                            .font(ClusterTheme.rounded(22, .bold))
                            .foregroundStyle(.white)
                        Text("ACC 卡片动画")
                            .font(ClusterTheme.rounded(11.5, .medium))
                            .foregroundStyle(ClusterTheme.textDim)
                    }
                    Spacer()
                    Button { model.showSettings = false } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white.opacity(0.8))
                            .frame(width: 28, height: 28)
                            .background(Circle().fill(Color.white.opacity(0.08)))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.bottom, 18)

                VStack(spacing: 0) {
                    settingRow(
                        title: "圣诞树",
                        subtitle: "道路两侧白色车道线上的 3D 圣诞树、树底落地光与树上亮晶晶",
                        isOn: $showChristmasTrees
                    )
                    Divider().background(Color.white.opacity(0.08)).padding(.leading, 16)
                    settingRow(
                        title: "空中特效",
                        subtitle: "气球、小星星、小雪花，飘满整个动画画面",
                        isOn: $showSkyEffects
                    )
                }
                .glassCard(radius: 14)

                Text("两项互不影响；关闭后该组内容整组不绘制，63 秒循环与其余动画保持连续。")
                    .font(ClusterTheme.rounded(11, .medium))
                    .foregroundStyle(ClusterTheme.silverDim)
                    .padding(.top, 12)

                Spacer(minLength: 12)

                HStack(spacing: 10) {
                    Button {
                        model.showConnectSheet = true
                        model.showSettings = false
                    } label: {
                        Text("返回连接页")
                            .font(ClusterTheme.rounded(13, .semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(Color.white.opacity(0.10)))
                    }
                    .buttonStyle(.plain)

                    Button { model.showSettings = false } label: {
                        Text("完成")
                            .font(ClusterTheme.rounded(13, .bold))
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity, minHeight: 36)
                            .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(ClusterTheme.green))
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(maxWidth: 460)
            .padding(.horizontal, 26)
            .padding(.vertical, 22)
        }
        .preferredColorScheme(.dark)
    }

    private func settingRow(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(ClusterTheme.rounded(14, .semibold))
                    .foregroundStyle(.white.opacity(0.92))
                Text(subtitle)
                    .font(ClusterTheme.rounded(10.5, .medium))
                    .foregroundStyle(ClusterTheme.textDim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle(isOn: isOn) { EmptyView() }
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
                .tint(ClusterTheme.green)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}
