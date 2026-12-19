import Foundation
import UIKit
import MediaPlayer

/// 正在播放的歌曲信息（媒体卡）。
struct NowPlayingInfo: Equatable {
    var title: String = ""
    var artist: String = ""
    var album: String = ""
    /// 当前歌词行；系统 Now Playing 不提供歌词 → nil 时界面不显示歌词区
    var lyricLine: String? = nil
    var artwork: UIImage? = nil
    var isPlaying: Bool = false

    static let empty = NowPlayingInfo()
    var isEmpty: Bool { title.isEmpty }

    /// 默认占位（用户指定）：没有在播音乐 / 读不到时显示
    static let placeholderTitle = "简单爱"
    static let placeholderArtist = "周杰伦"
    static let placeholderLyric = "说不上为什么"
    /// 默认封面：Jay《Jay》专辑封面（资源目录 Assets.xcassets/DefaultCover）
    static let placeholderArtwork: UIImage? = UIImage(named: "DefaultCover")

    var displayTitle: String { title.isEmpty ? Self.placeholderTitle : title }
    var displayArtist: String { artist.isEmpty ? Self.placeholderArtist : artist }
    var displayArtwork: UIImage? { artwork ?? Self.placeholderArtwork }

    /// 歌词读不到时显示占位「说不上为什么」（系统 Now Playing 不提供歌词）
    static let lyricPlaceholder = placeholderLyric
    var displayLyric: String {
        if let l = lyricLine, !l.isEmpty { return l }
        return Self.placeholderLyric
    }

    var subtitle: String {
        if artist.isEmpty { return album }
        if album.isEmpty { return artist }
        return "\(artist) · \(album)"
    }

    static func == (lhs: NowPlayingInfo, rhs: NowPlayingInfo) -> Bool {
        lhs.title == rhs.title && lhs.artist == rhs.artist && lhs.album == rhs.album
            && lhs.lyricLine == rhs.lyricLine && lhs.isPlaying == rhs.isPlaying
            && lhs.artwork === rhs.artwork
    }
}

/// 正在播放读取服务。
///
/// 两条链路（按优先级）：
/// 1. **MediaRemote 私有框架** `MRMediaRemoteGetNowPlayingInfo` —— 读取**系统当前 Now Playing**。
///    iPhone 连 CarPlay、用 Everplay 等本地播放器放歌时，播放器会把歌名/歌手/专辑/封面/播放态
///    上报给系统 Now Playing，这里就能拿到（这是 iOS 上读取**其他 App** 正在播放的唯一办法；
///    `MPNowPlayingInfoCenter` 只能写本 App 自己的信息）。私有 API：App Store 审核会拒，
///    但本项目是自签侧载（Sideloadly），可用。用 `dlopen` 动态加载，不产生链接期依赖。
/// 2. 回退：系统「音乐」App（`MPMusicPlayerController.systemMusicPlayer`，需媒体库权限）。
///
/// 事实边界：
/// - **车机读 U 盘播放**：那是车机本地音源，音频不经过 iPhone，OBD / CarPlay 都不会把
///   "车机在放什么"回传给手机 → 读不到（要显示只能改成 iPhone 播放，如把 U 盘歌曲拷进
///   Everplay，或车机上用 CarPlay 的 Everplay）。
/// - **歌词**：系统 Now Playing 不提供时间轴歌词，`lyricLine` 恒为 nil，界面不显示歌词行。
@MainActor
final class NowPlayingService {

    /// void MRMediaRemoteGetNowPlayingInfo(dispatch_queue_t queue, void (^handler)(CFDictionaryRef info));
    private typealias MRGetInfo = @convention(c) (DispatchQueue, @convention(block) (CFDictionary?) -> Void) -> Void

    private let mrGetInfo: MRGetInfo?
    private let player = MPMusicPlayerController.systemMusicPlayer

    /// iOS 26+ 的 MediaRemote 私有 API 回调签名变化，旧调用会触发
    /// EXC_BREAKPOINT(SIGTRAP) 闪退（真机 iPhone OS 27.3 崩溃日志确认）。
    /// 在这些版本上禁用该路径，音乐卡显示占位内容（用户确认可当装饰）。
    private var mediaRemoteUsable: Bool {
        guard mrGetInfo != nil else { return false }
        return ProcessInfo.processInfo.operatingSystemVersion.majorVersion < 26
    }

    private var lastKey = ""
    private var cachedArtwork: UIImage?

    init() {
        var fn: MRGetInfo?
        // iOS 26+ 上该私有 API 会触发崩溃，连加载都跳过
        if ProcessInfo.processInfo.operatingSystemVersion.majorVersion < 26,
           let handle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW),
           let sym = dlsym(handle, "MRMediaRemoteGetNowPlayingInfo") {
            fn = unsafeBitCast(sym, to: MRGetInfo.self)
        }
        mrGetInfo = fn
    }

    /// MediaRemote 是否可用（可用时无需申请媒体库权限）
    var usesMediaRemote: Bool { mediaRemoteUsable }

    /// iOS 26+ 音乐读取整体禁用（私有 API 会崩溃），音乐卡仅作装饰显示占位
    var needsMediaLibraryPermission: Bool {
        ProcessInfo.processInfo.operatingSystemVersion.majorVersion < 26
    }

    func refresh() async -> NowPlayingInfo {
        if mediaRemoteUsable {
            let dict = await querySystemNowPlaying()
            return parse(dict)
        }
        // iOS 26+ / MediaRemote 不可用：不触碰任何媒体 API，直接显示占位内容
        guard needsMediaLibraryPermission else { return .empty }
        return refreshSystemMusic()
    }

    // MARK: - MediaRemote

    private func querySystemNowPlaying() async -> [String: Any]? {
        guard let fn = mrGetInfo else { return nil }
        return await withCheckedContinuation { (cont: CheckedContinuation<[String: Any]?, Never>) in
            let lock = NSLock()
            var finished = false
            let finish: ([String: Any]?) -> Void = { value in
                lock.lock()
                if finished { lock.unlock(); return }
                finished = true
                lock.unlock()
                cont.resume(returning: value)
            }
            fn(DispatchQueue.main) { info in
                finish(info as? [String: Any])
            }
            // 回调异常时兜底，避免每秒刷新卡住
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                finish(nil)
            }
        }
    }

    private func parse(_ dict: [String: Any]?) -> NowPlayingInfo {
        guard let dict else { return .empty }
        let title = (dict["kMRMediaRemoteNowPlayingInfoTitle"] as? String) ?? ""
        guard !title.isEmpty else { return .empty }

        let artist = (dict["kMRMediaRemoteNowPlayingInfoArtist"] as? String) ?? ""
        var info = NowPlayingInfo()
        info.title = title
        info.artist = artist
        info.album = (dict["kMRMediaRemoteNowPlayingInfoAlbum"] as? String) ?? ""

        if let n = dict["kMRMediaRemoteNowPlayingInfoPlaybackRate"] as? NSNumber {
            info.isPlaying = n.doubleValue > 0.5
        } else if let d = dict["kMRMediaRemoteNowPlayingInfoPlaybackRate"] as? Double {
            info.isPlaying = d > 0.5
        } else {
            info.isPlaying = true
        }

        // 封面：仅在曲目变化时解码
        let key = title + "\u{1F}" + artist
        if key != lastKey {
            lastKey = key
            if let data = dict["kMRMediaRemoteNowPlayingInfoArtworkData"] as? Data {
                cachedArtwork = UIImage(data: data)
            } else {
                cachedArtwork = nil
            }
        }
        info.artwork = cachedArtwork
        // 歌词：系统不提供
        info.lyricLine = nil
        return info
    }

    // MARK: - 回退：系统「音乐」App

    private func refreshSystemMusic() -> NowPlayingInfo {
        let item = player.nowPlayingItem
        let state = player.playbackState
        guard let item, state == .playing || state == .paused else {
            lastKey = ""
            cachedArtwork = nil
            return .empty
        }
        var info = NowPlayingInfo()
        info.title = item.title ?? ""
        info.artist = item.artist ?? ""
        info.album = item.albumTitle ?? ""
        info.isPlaying = (state == .playing)
        let key = "sys:\(item.persistentID)"
        if key != lastKey {
            lastKey = key
            cachedArtwork = item.artwork?.image(at: CGSize(width: 300, height: 300))
        }
        info.artwork = cachedArtwork
        info.lyricLine = nil
        return info
    }
}
