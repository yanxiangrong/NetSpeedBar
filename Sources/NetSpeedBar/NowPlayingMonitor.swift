import AppKit

/// 系统 Now Playing 快照（歌名 / 歌手 / 专辑 / 封面 / 进度）。
struct NowPlayingSample {
    let timestamp: CFAbsoluteTime
    let title: String
    let artist: String
    let album: String
    let artwork: NSImage?
    let duration: TimeInterval
    let elapsed: TimeInterval
    let rate: Double            // 播放倍速；未播放为 0
    let isPlaying: Bool
    let appPID: Int32           // 正在播放的应用进程 ID（用于打开对应 App）
    let appDisplayName: String  // 正在播放的应用名，如 "Apple Music"

    var progress: Double {
        duration > 0 ? min(max(elapsed / duration, 0), 1) : 0
    }

    /// 按播放速率把 elapsed 外推到当前时刻，用于菜单栏进度条平滑推进
    func extrapolatedElapsed(at now: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()) -> TimeInterval {
        guard isPlaying, rate > 0.01 else { return elapsed }
        return elapsed + (now - timestamp) * rate
    }

    func extrapolatedProgress(at now: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()) -> Double {
        guard duration > 0 else { return 0 }
        return min(max(extrapolatedElapsed(at: now) / duration, 0), 1)
    }
}

/// 读取系统「正在播放」信息（适用于 Apple Music、Spotify 等注册了 Now Playing 的应用）。
/// macOS 15.4+ 直连 MediaRemote 需要私有 entitlement，这里经 mediaremote-adapter
/// helper 进程（平台二进制）读取，见 NowPlayingAdapter。
enum NowPlayingMonitor {

    /// helper 资源与 perl 是否齐备
    static var isSupported: Bool { NowPlayingAdapter.isAvailable }

    /// 启动流式监听；状态变更时在主线程回调。无播放内容或资源缺失时回调 nil。
    static func start(onUpdate: @escaping (NowPlayingSample?) -> Void) {
        NowPlayingAdapter.start(onUpdate: onUpdate)
    }

    /// 停止监听并清理状态。
    static func stop() {
        NowPlayingAdapter.stop()
    }
}
