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

/// MediaRemote C 回调的原始字典缓存。
///
/// 关键设计（崩溃修复）：C block 回调**只写入这个缓存**，不做任何 Swift 并发原语操作
/// （不 resume continuation、不切 actor、不捕获 @MainActor 对象）。Swift 6 严格并发下，
/// 从 GCD 主线程回调去 resume 一个 MainActor-isolated continuation 会触发 brk #1 trap
/// ——真机 iPhone OS 27.3 启动闪退即由此引起。改成“回调写缓存 + 主线程轮询”后，
/// block 是纯 C 兼容的最小闭包，彻底绕开跨 executor 的 continuation 陷阱。
///
/// 用静态单例 + 无捕获 block：block 不持有任何 Swift 对象，生命周期与并发安全都最简单。
private final class NowPlayingRawCache: @unchecked Sendable {
    static let shared = NowPlayingRawCache()

    private let lock = NSLock()
    private var raw: CFDictionary?
    private var generation: UInt64 = 0

    /// C 回调调用：写入原始字典，generation 自增用于判定“这一轮是否收到新回调”。
    func store(_ dict: CFDictionary?) {
        lock.lock()
        raw = dict
        generation &+= 1
        lock.unlock()
    }

    var currentGeneration: UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return generation
    }

    /// 主线程读取：仅当 generation 比基准新时，才把 CFDictionary 转成 Swift 字典。
    /// 集合转换放在主线程完成，避免 block 内做桥接。
    func take(after base: UInt64) -> (dict: [String: Any]?, updated: Bool) {
        lock.lock()
        let gen = generation
        let value: [String: Any]? = gen > base ? (raw as? [String: Any]) : nil
        lock.unlock()
        return (value, gen > base)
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
    /// void MRMediaRemoteRegisterForNowPlayingNotifications(dispatch_queue_t queue);
    private typealias MRRegister = @convention(c) (DispatchQueue) -> Void

    private let mrGetInfo: MRGetInfo?
    private let player = MPMusicPlayerController.systemMusicPlayer
    private let rawCache = NowPlayingRawCache.shared

    private var lastKey = ""
    private var cachedArtwork: UIImage?
    /// 只打印一次系统实际返回的 key 列表：真机一次即可确认是「没数据」还是「key 名不匹配」。
    private var loggedKeys = false
    /// 供连接页显示的一行诊断：下一次装包即可判定极空间是"没上报"还是"我们 key 解析错"。
    private(set) var diagnostic: String = "MediaRemote: 尚未查询"

    init() {
        var fn: MRGetInfo?
        if let handle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW) {
            if let sym = dlsym(handle, "MRMediaRemoteGetNowPlayingInfo") {
                fn = unsafeBitCast(sym, to: MRGetInfo.self)
            }
            // 关键：必须注册 Now Playing 通知，系统媒体守护进程(mediaremoted)才会把
            // 沙箱外 App 的播放信息暴露给本 App。known-good 实现都有这一步；
            // 缺失时 GetNowPlayingInfo 回调给出空字典——锁屏有歌名但这里读不到。
            if let regSym = dlsym(handle, "MRMediaRemoteRegisterForNowPlayingNotifications") {
                let reg = unsafeBitCast(regSym, to: MRRegister.self)
                reg(DispatchQueue.main)
            }
        }
        mrGetInfo = fn
    }

    /// MediaRemote 是否可用（可用时无需申请媒体库权限）
    var usesMediaRemote: Bool { mrGetInfo != nil }

    /// 只有 MediaRemote 不可用时，才需要回退链路的媒体库权限
    var needsMediaLibraryPermission: Bool { mrGetInfo == nil }

    func refresh() async -> NowPlayingInfo {
        guard let fn = mrGetInfo else {
            diagnostic = "MediaRemote 框架不可用，回退系统音乐 App"
            return refreshSystemMusic()
        }

        // mediaremoted 首次响应常是空字典（会话刚建立），第二次才带真实曲目 → 最多两次尝试。
        for attempt in 0..<2 {
            let base = rawCache.currentGeneration
            // 无捕获 block：Swift 闭包不捕获任何 MainActor 对象，只调用静态单例写入。
            // 这样 block 与 C 调用约定完全兼容，也不会触发 actor-isolation 检查。
            fn(DispatchQueue.main) { dict in
                NowPlayingRawCache.shared.store(dict)
            }

            // 主线程轮询等待回调（最多 ~300ms）。绝不在这里 resume continuation。
            var gotEmpty = false
            for _ in 0..<15 {
                try? await Task.sleep(nanoseconds: 20_000_000)
                let (value, updated) = rawCache.take(after: base)
                guard updated else { continue }
                // 空字典 → 本轮没拿到（可能是会话刚建立的空响应），跳出内层重试。
                guard let dict = value, !dict.isEmpty else {
                    diagnostic = "MediaRemote：回调空字典（mediaremoted 无 Now Playing 源）"
                    gotEmpty = true
                    break
                }
                let parsed = parse(dict)
                if !parsed.isEmpty { return parsed }
                // 字典有内容但没有标题（会话刚建立的半截响应）：不能就此返回空，继续重试。
                gotEmpty = true
                break
            }
            if !gotEmpty {                // 回调根本没来：重试也无用
                diagnostic = "MediaRemote：回调未到达（框架已加载，通知已注册）"
                break
            }
            if attempt == 0 {
                try? await Task.sleep(nanoseconds: 120_000_000)  // 120ms 后再试一次
            }
        }
        // 两次都拿不到真实曲目 → 回退系统「音乐」App；仍无则走占位。
        return refreshSystemMusic()
    }

    // MARK: - 解析

    /// 按语义取值：先精确 key，再按 key 名里的关键字兜底。
    /// MediaRemote 的 key 名在不同 iOS 版本有前缀/大小写差异，写死单一 key 会整条链路静默失效。
    private func stringValue(_ dict: [String: Any], _ keyword: String) -> String {
        for (k, v) in dict where k.localizedCaseInsensitiveContains(keyword) {
            if let s = v as? String, !s.isEmpty { return s }
        }
        return ""
    }

    private func artworkData(_ dict: [String: Any]) -> Data? {
        for (k, v) in dict where k.localizedCaseInsensitiveContains("Artwork") {
            if let d = v as? Data, !d.isEmpty { return d }
            // 某些版本把封面放在 "ArtworkData" 的 NSData 桥接或 base64 字符串里
            if let s = v as? String, let d = Data(base64Encoded: s) { return d }
        }
        return nil
    }

    private func parse(_ dict: [String: Any]) -> NowPlayingInfo {
        if !loggedKeys {
            loggedKeys = true
            NSLog("[NowPlaying] MediaRemote keys: %@", dict.keys.sorted().joined(separator: ","))
        }
        let title = stringValue(dict, "Title")
        // 诊断始终更新，即使解析失败也要能看出"回调到底给了什么"。
        diagnostic = dict.isEmpty
            ? "MediaRemote：回调空字典（系统当前无 Now Playing 源）"
            : "MediaRemote：\(dict.count) 项 | Title=\(title.isEmpty ? "无" : title) | keys=\(dict.keys.sorted().joined(separator: ","))"
        guard !title.isEmpty else { return .empty }

        let artist = stringValue(dict, "Artist")
        var info = NowPlayingInfo()
        info.title = title
        info.artist = artist
        info.album = stringValue(dict, "Album")

        var rate: Double?
        for (k, v) in dict where k.localizedCaseInsensitiveContains("PlaybackRate") {
            if let n = v as? NSNumber { rate = n.doubleValue; break }
            if let d = v as? Double { rate = d; break }
        }
        info.isPlaying = rate.map { $0 > 0.5 } ?? true

        // 封面：仅在曲目变化时解码
        let key = title + "\u{1F}" + artist
        if key != lastKey {
            lastKey = key
            cachedArtwork = artworkData(dict).flatMap { UIImage(data: $0) }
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
            diagnostic = "系统音乐 App：无在播项目（媒体卡显示占位）"
            return .empty
        }
        diagnostic = "系统音乐 App：\(item.title ?? "?")（MediaRemote 无数据，回退生效）"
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
