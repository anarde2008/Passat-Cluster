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
    /// Darwin 通知到达标记：受控通知的 C 回调只置这个 Bool，不碰任何 Swift 并发原语。
    private var changed = false

    /// 由 Darwin 通知回调调用（纯 C 兼容）。
    func markChanged() {
        lock.lock()
        changed = true
        lock.unlock()
    }

    /// 主线程取走标记，用于诊断「通知是否真的派发给本进程」。
    func consumeChanged() -> Bool {
        lock.lock()
        let c = changed
        changed = false
        lock.unlock()
        return c
    }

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
/// 事实边界（2026-12-21 查证，**此前一直把它当代码 bug 修，这是错的**）：
/// - **MediaRemote 是 entitlement-gated**：iOS 沙盒 App 必须在签名里带
///   `com.apple.mediaremote.nowplaying` 才会被 mediaremoted 授予 Now Playing 信息；
///   没有该权限时函数调用成功、通知也能注册，但**回调永远返回空字典且不报错**。
///   免费 Apple ID + Sideloadly 生成的 provisioning profile 不含这个私有权限，
///   所以 QQ 音乐 / 极空间等第三方 App 的歌名在这条链路上读不到 —— 不是解析 key 写错，
///   也不是刷新不够快。要突破只能换能注入该权限的安装方式（TrollStore / 越狱）。
/// - **当前唯一能立刻工作的路径**：系统「音乐」App（Apple Music / 导入的本地歌曲），
///   走 `MPMusicPlayerController.systemMusicPlayer` 回退链路，且**必须申请媒体库权限**。
///   旧代码只在 MediaRemote 框架加载失败时才申请权限，而框架其实一直加载成功，
///   导致回退链路也从未生效 —— 这是本轮修掉的实质 bug。
/// - **Darwin 通知订阅**：mediaremoted 的 Now Playing 变更通知同样为受控通知，
///   订阅后再查询是当前链路下唯一还没试过的一招（见 init）。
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
    /// 供连接页显示的诊断：下一次装包即可判定是"权限门禁"还是"我们 key 解析错"。
    private(set) var diagnostic: String = "MediaRemote：尚未查询"
    /// 本轮受控通知是否派发。必须**跨所有诊断赋值点保留**：refresh 末尾会回退到
    /// 系统音乐 App 并覆盖 diagnostic，若把通知状态只写在中间那句里，连接页永远看不到它，
    /// 而这正是判断「Darwin 订阅这一招是否生效」的唯一证据。
    private var noticeState = "未派发"

    /// 统一写入诊断，末尾恒定附带受控通知状态，任何后续覆盖都不会丢掉这个判定依据。
    private func setDiagnostic(_ message: String) {
        diagnostic = message + "\n受控通知=\(noticeState)"
    }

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

        // 必须先完成所有 stored property 初始化，之后才能在 observer 里引用 self。
        mrGetInfo = fn

        // 订阅 mediaremoted 的 Darwin 受控通知：只置一个 Bool，不做 Swift 并发操作。
        // 这是当前链路下唯一还没试过的一招 —— 若 mediaremoted 只对"订阅者"派发会话，
        // 订阅后 GetNowPlayingInfo 才可能拿到非空字典。回调不捕获 self，无生命周期风险。
        if let center = CFNotificationCenterGetDarwinNotifyCenter() {
            let names = [
                "kMRMediaRemoteNowPlayingInfoDidChangeNotification" as CFString,
                "kMRMediaRemoteNowPlayingApplicationDidChangeNotification" as CFString
            ]
            for name in names {
                CFNotificationCenterAddObserver(
                    center,
                    Unmanaged.passUnretained(self).toOpaque(),
                    { _, _, _, _, _ in NowPlayingRawCache.shared.markChanged() },
                    name, nil, .deliverImmediately)
            }
        }
    }

    /// 是否收到过 mediaremoted 的受控通知（供诊断判定订阅是否生效）。
    func consumeNotificationFlag() -> Bool { rawCache.consumeChanged() }

    /// 注意：MediaRemote **能加载 ≠ 能读到数据**（entitlement 门禁）。因此媒体库权限
    /// 必须无条件申请，不能用「框架是否加载成功」来决定 —— 旧代码正是错在这里，
    /// 导致回退链路从未生效。此处不再暴露 needsMediaLibraryPermission 之类的开关。
    func refresh() async -> NowPlayingInfo {
        guard let fn = mrGetInfo else {
            setDiagnostic("MediaRemote 框架不可用，回退系统音乐 App")
            return refreshSystemMusic()
        }
        noticeState = consumeNotificationFlag() ? "已派发" : "未派发"

        // mediaremoted 首次响应常是空字典（会话刚建立），第二次才带真实曲目 → 最多两次尝试。
        for attempt in 0..<2 {
            let base = rawCache.currentGeneration
            // 无捕获 block：Swift 闭包不捕获任何 MainActor 对象，只调用静态单例写入。
            // 这样 block 与 C 调用约定完全兼容，也不会触发 actor-isolation 检查。
            fn(DispatchQueue.main) { dict in
                NowPlayingRawCache.shared.store(dict)
            }

            // 主线程轮询等待回调（最多 ~200ms）。绝不在这里 resume continuation。
            // 与外层 80ms 重试合计最坏 480ms < AppModel 的 0.5s 刷新周期，
            // 否则 while 循环会被查询本身拖成约 1s 一轮，「0.5s 刷新」只是纸面参数。
            var gotEmpty = false
            for _ in 0..<10 {
                try? await Task.sleep(nanoseconds: 20_000_000)
                let (value, updated) = rawCache.take(after: base)
                guard updated else { continue }
                // 空字典 → 本轮没拿到（可能是会话刚建立的空响应），跳出内层重试。
                guard let dict = value, !dict.isEmpty else {
                    setDiagnostic("空字典：mediaremoted 拒绝下发 Now Playing\n"
                        + "缺签名权限 com.apple.mediaremote.nowplaying（Sideloadly 免费签名不含）\n"
                        + "用系统「音乐」App 放歌可立即显示")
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
                setDiagnostic("回调未到达（框架已加载、通知已注册）｜大概率仍为权限门禁")
                break
            }
            if attempt == 0 {
                try? await Task.sleep(nanoseconds: 80_000_000)   // 80ms 后再试一次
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
        setDiagnostic(dict.isEmpty
            ? "MediaRemote：回调空字典（权限门禁，非空源问题）"
            : "MediaRemote：\(dict.count) 项 | Title=\(title.isEmpty ? "无" : title) | keys=\(dict.keys.sorted().joined(separator: ","))")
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
            setDiagnostic("系统音乐 App：无在播项目｜第三方歌名需 com.apple.mediaremote.nowplaying 权限\n"
                + "把歌放进系统「音乐」App（Apple Music / 导入本地）播放即可显示真实歌名")
            return .empty
        }
        setDiagnostic("系统音乐 App：\(item.title ?? "?")（MediaRemote 无数据，回退生效）")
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
