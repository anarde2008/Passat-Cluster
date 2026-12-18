import SwiftUI
import UIKit

/// 主题色大色块（左侧媒体卡与右侧 ACC 示意卡共用，保证左右对称）。
/// 斜向渐变 + 顶部主题光晕 + 顶部玻璃高光；`mirrored` 为 true 时左右镜像（右侧卡片用）。
struct ThemeCardBackground: View {
    let palette: DialPalette
    let width: CGFloat
    var mirrored: Bool = false

    var body: some View {
        ZStack {
            LinearGradient(stops: [
                .init(color: palette.plateCore.opacity(0.62), location: 0.0),
                .init(color: palette.plateMid.opacity(0.55), location: 0.42),
                .init(color: palette.plateDeep.opacity(0.92), location: 1.0)
            ], startPoint: mirrored ? .topTrailing : .topLeading,
               endPoint: mirrored ? .bottomLeading : .bottomTrailing)

            RadialGradient(colors: [palette.halo.opacity(0.40), palette.halo.opacity(0)],
                           center: mirrored ? .topTrailing : .topLeading,
                           startRadius: 0, endRadius: width * 1.15)

            RadialGradient(colors: [Color.white.opacity(0.12), Color.white.opacity(0)],
                           center: UnitPoint(x: 0.5, y: -0.12), startRadius: 0, endRadius: width * 0.9)
        }
    }
}

/// 左侧媒体卡（主题色大色块，整屏垂直居中；与右侧 ACC 示意卡等宽等高，左右对称）。
/// 排版（定稿）：**封面 → 歌名 → 歌手 → 歌词**，整体垂直居中。
/// 没有在播音乐时显示默认占位：封面（DefaultCover）/ 简单爱 / 周杰伦 / 说不上为什么。
struct MediaCard: View {
    let info: NowPlayingInfo
    let palette: DialPalette

    var body: some View {
        GeometryReader { geo in
            let cw = geo.size.width
            let ch = geo.size.height
            let coverSide = cw * 0.488

            VStack(spacing: 0) {
                cover(side: coverSide)

                // 歌名
                Text(info.displayTitle)
                    .font(ClusterTheme.rounded(cw * 0.087, .heavy))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .shadow(color: Color.black.opacity(0.35), radius: cw * 0.02, y: cw * 0.01)
                    .padding(.top, ch * 0.048)

                // 歌手
                Text(info.displayArtist)
                    .font(ClusterTheme.rounded(cw * 0.054, .semibold))
                    .foregroundStyle(Color.white.opacity(0.68))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .padding(.top, ch * 0.018)

                // 歌词（读不到时显示占位）
                Text(info.displayLyric)
                    .font(ClusterTheme.rounded(cw * 0.066, .bold))
                    .foregroundStyle(Color.white.opacity(0.96))
                    .shadow(color: palette.accent2.opacity(0.45), radius: cw * 0.04)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .padding(.top, ch * 0.040)
            }
            .padding(.horizontal, cw * 0.074)
            .frame(width: cw, height: ch)
            .background(ThemeCardBackground(palette: palette, width: cw))
            .clipShape(RoundedRectangle(cornerRadius: 33, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 33, style: .continuous)
                    .stroke(Color.white.opacity(0.13), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.55), radius: cw * 0.075, y: cw * 0.045)
        }
    }

    @ViewBuilder
    private func cover(side: CGFloat) -> some View {
        Group {
            if let img = info.displayArtwork {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
            } else {
                LinearGradient(colors: [Color(red: 0.48, green: 0.27, blue: 0.88),
                                        Color(red: 0.23, green: 0.43, blue: 0.94),
                                        Color(red: 0.09, green: 0.72, blue: 0.77)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                    .overlay(
                        Image(systemName: "music.note")
                            .font(.system(size: side * 0.34, weight: .bold))
                            .foregroundStyle(Color.white.opacity(0.92))
                    )
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: side * 0.12, style: .continuous))
        .shadow(color: Color.black.opacity(0.5), radius: side * 0.10, y: side * 0.05)
    }
}
