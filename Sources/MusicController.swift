import AppKit
import Foundation

/// Owns the NetEase queue pipeline behind the music page: reads the live queue,
/// polls the player state, keeps the progress clock, loads lyrics and covers,
/// and turns sleeve taps into playback.  This is TouchFlow's AppDelegate
/// orchestration with the HUD window and activation-policy juggling removed —
/// the bar itself is TouchBarPal's system-modal page.
final class MusicController {
    static let shared = MusicController()

    private let bridge = NetEaseBridge()
    private weak var view: MusicFlowView?

    /// True while the music page is the presented Touch Bar page.
    private(set) var isActive = false
    private(set) var playlist: Playlist?

    /// Fired when the connection state changes so the settings pane can refresh.
    var onStateChange: (() -> Void)?

    private var listVersion = -1
    private var currentTrackIndex: Int?
    private var localIsPlaying = false
    private var elapsedSeconds: Double = 0
    private var snapshotElapsed: Double = 0
    private var snapshotAt = Date()
    private var lastDomElapsedAt = Date.distantPast
    private var liveTimer: Timer?
    private var nowPlayingTimer: Timer?
    private var elapsedTimer: Timer?
    private var liveInFlight = false
    private var liveFailures = 0
    private var nowPlayingInFlight = false
    private var reloadInFlight = false
    private var isBusy = false
    private var keepAwakeToken: NSObjectProtocol?
    private var lastSelectedIndex = 0
    private var lastSelectedTrackID: String?
    private var promptedControlMode = false

    private init() {
        NotificationCenter.default.addObserver(
            forName: MusicSettingsStore.changed,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            // "Keep the Touch Bar awake" can be toggled while the page is open.
            self?.updateKeepAwake()
        }
    }

    // MARK: - Wiring

    /// Binds the bar page's view.  Called once from `TouchBarController`.
    func attach(view: MusicFlowView) {
        self.view = view
        view.onPlay = { [weak self] index in self?.sleeveTapped(index: index) }
        view.onSelection = { [weak self] index in
            guard let self else { return }
            self.lastSelectedIndex = index
            if let playlist = self.playlist, index >= 0, index < playlist.tracks.count {
                self.lastSelectedTrackID = playlist.tracks[index].id
            }
        }
        view.onTogglePlay = { [weak self] index in self?.statusPlayTapped(index: index) }
        view.onReturnToCurrent = { [weak self] in self?.returnToCurrent() }
        // `onClose` is wired by TouchBarController so it can go back to the
        // main bar without the music code knowing about bar pages.
    }

    var bridgeAvailable: Bool { bridge.isAvailable }

    // MARK: - Page lifecycle

    /// The music page became visible.
    func begin() {
        guard !isActive else { return }
        isActive = true
        updateKeepAwake()
        // Debug hook: TBP_MUSIC_DEMO=1 lays out a synthetic queue so the page can
        // be checked on a machine where NetEase is not running in debug mode.
        if ProcessInfo.processInfo.environment["TBP_MUSIC_DEMO"] != nil, playlist == nil {
            present(queue: Self.demoQueue(), keepSelection: nil, transient: "演示队列")
            return
        }
        if let playlist, !playlist.tracks.isEmpty {
            lastSelectedIndex = lastSelectedTrackID.flatMap { id in
                playlist.tracks.firstIndex { $0.id == id }
            } ?? min(max(0, playlist.currentIndex ?? 0), playlist.tracks.count - 1)
            view?.select(index: lastSelectedIndex, play: false)
            view?.layoutSubtreeIfNeeded()
            startTimersIfReady()
        } else {
            view?.showTransient("正在读取播放队列…")
            loadQueue(interactive: true)
        }
    }

    /// The music page was dismissed (back to the main bar or another page).
    func end() {
        guard isActive else { return }
        isActive = false
        liveTimer?.invalidate(); liveTimer = nil
        nowPlayingTimer?.invalidate(); nowPlayingTimer = nil
        stopElapsedTimer()
        view?.suspend()
        updateKeepAwake()
    }

    /// "Keep the Touch Bar awake" while the page is shown.
    private func updateKeepAwake() {
        let wanted = MusicSettingsStore.shared.values.keepAwake && isActive
        if wanted, keepAwakeToken == nil {
            keepAwakeToken = ProcessInfo.processInfo.beginActivity(
                options: [.idleDisplaySleepDisabled],
                reason: "TouchBarPal keeps the music Touch Bar awake"
            )
        } else if !wanted, let token = keepAwakeToken {
            ProcessInfo.processInfo.endActivity(token)
            keepAwakeToken = nil
        }
    }

    private func startTimersIfReady() {
        guard isActive, playlist != nil else { return }
        startLivePolling()
        startNowPlayingPolling()
        DispatchQueue.global(qos: .utility).async { [weak self] in
            self?.refreshNowPlayingAnchor()
        }
    }

    // MARK: - Reading the queue

    func refresh(transient: String? = nil) {
        guard isActive else { return }
        guard playlist != nil else {
            loadQueue(interactive: true)
            return
        }
        loadQueue(interactive: true, keepSelection: lastSelectedTrackID,
                  transient: transient ?? "正在刷新…")
    }

    private func loadQueue(interactive: Bool,
                           keepSelection: String? = nil,
                           transient: String? = nil) {
        guard !isBusy else { return }
        isBusy = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            var lastError: Error?
            for attempt in 0..<6 {
                do {
                    let queue = try self.bridge.liveQueue()
                    DispatchQueue.main.async {
                        self.isBusy = false
                        guard self.isActive else { return }
                        self.present(queue: queue, keepSelection: keepSelection, transient: transient)
                    }
                    return
                } catch {
                    lastError = error
                    if let netEase = error as? NetEaseError, case .noControlPort = netEase { break }
                    NSLog("TouchBarPal music open attempt \(attempt + 1) failed: \(error.localizedDescription)")
                    Thread.sleep(forTimeInterval: 0.6)
                }
            }
            DispatchQueue.main.async {
                self.isBusy = false
                self.handleLoadFailure(lastError ?? NetEaseError.noQueue, interactive: interactive)
            }
        }
    }

    private func handleLoadFailure(_ error: Error, interactive: Bool) {
        NSLog("TouchBarPal music load failed: \(error.localizedDescription)")
        view?.showTransient(error.localizedDescription)
        onStateChange?()
        guard interactive else { return }
        if let netEase = error as? NetEaseError, case .noControlPort = netEase, !promptedControlMode {
            promptControlMode()
        }
    }

    private func makePlaylist(from queue: LiveQueue) -> Playlist {
        var playlist = Playlist(id: "queue",
                                uid: "",
                                title: queue.sourceTitle.isEmpty ? "正在播放" : queue.sourceTitle,
                                coverURL: queue.tracks.first?.coverURL ?? "",
                                tracks: queue.tracks)
        playlist.sourceID = queue.sourceID
        playlist.sourceTitle = queue.sourceTitle
        playlist.currentID = queue.currentID
        return playlist
    }

    private func present(queue: LiveQueue, keepSelection: String?, transient: String?) {
        guard let view else { return }
        NSLog("TouchBarPal music queue tracks=\(queue.tracks.count) current=\(queue.currentIndex.map(String.init) ?? "-")")
        let playlist = makePlaylist(from: queue)
        self.playlist = playlist
        listVersion = queue.listVersion
        currentTrackIndex = queue.currentIndex
        promptedControlMode = false
        liveFailures = 0
        onStateChange?()

        let selected = keepSelection.flatMap { id in
            playlist.tracks.firstIndex { $0.id == id }
        } ?? lastSelectedTrackID.flatMap { id in
            playlist.tracks.firstIndex { $0.id == id }
        } ?? min(max(0, queue.currentIndex ?? 0), max(0, playlist.tracks.count - 1))

        view.configure(playlist: playlist, playingIndex: queue.currentIndex)
        view.select(index: selected, play: false)
        view.setPlayingIndex(queue.currentIndex)
        view.setPlayingState(queue.isPlaying)
        view.setElapsed(0)
        lastSelectedIndex = selected
        lastSelectedTrackID = selected < playlist.tracks.count ? playlist.tracks[selected].id : nil

        localIsPlaying = queue.isPlaying
        elapsedSeconds = 0
        snapshotElapsed = 0
        snapshotAt = Date()
        lastDomElapsedAt = Date.distantPast

        if ProcessInfo.processInfo.environment["TBP_MUSIC_DEMO"] != nil {
            // Debug hook: proves how the bar actually sized the page.
            DispatchQueue.main.async { [weak view] in
                guard let view else { return }
                NSLog("TouchBarPal demo flow bounds=\(view.bounds.size) sleeves=\(view.debugVisibleSleeveCount)")
            }
        }
        if let transient { view.showTransient(transient) }
        prefetchAround(selected)
        fetchLyrics(for: queue.currentIndex ?? selected)
        startTimersIfReady()
        if queue.isPlaying { startElapsedTimer() } else { stopElapsedTimer() }
    }

    // MARK: - Live state

    private func startLivePolling() {
        liveTimer?.invalidate()
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.pollLiveState()
        }
        RunLoop.main.add(timer, forMode: .common)
        liveTimer = timer
    }

    private func startNowPlayingPolling() {
        nowPlayingTimer?.invalidate()
        let timer = Timer(timeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.refreshNowPlayingAnchor()
        }
        RunLoop.main.add(timer, forMode: .common)
        nowPlayingTimer = timer
    }

    private func pollLiveState() {
        guard isActive, playlist != nil, !liveInFlight else { return }
        liveInFlight = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            let status = try? self.bridge.liveStatus()
            DispatchQueue.main.async {
                self.liveInFlight = false
                guard self.isActive else { return }
                guard let status else {
                    // NetEase was quit (or the port went away): the page keeps
                    // the last queue, but one hint after ~5 s beats a silently
                    // frozen clock.
                    self.liveFailures += 1
                    if self.liveFailures == 10 {
                        self.view?.showTransient("网易云连接中断")
                        self.onStateChange?()
                    }
                    return
                }
                self.liveFailures = 0
                self.apply(liveStatus: status)
            }
        }
    }

    private func apply(liveStatus status: LiveStatus) {
        guard let playlist = playlist else { return }
        guard let view else { return }

        if let reported = status.elapsed {
            // The client's own progress slider reflects seeks immediately, but
            // it advances in ~1 s steps.  Snapping our interpolated clock to
            // every step made the seconds (and any lyric sitting on a boundary)
            // visibly jump back and forth, so:
            //   - paused: the value is exact, take it;
            //   - big delta: it is a seek, take it;
            //   - small delta: keep the monotonic interpolated estimate.
            lastDomElapsedAt = Date()
            let estimate = snapshotElapsed + Date().timeIntervalSince(snapshotAt)
            let delta = reported - estimate
            if !status.isPlaying || abs(delta) > 1.5 {
                elapsedSeconds = reported
                snapshotElapsed = reported
                snapshotAt = Date()
                view.setElapsed(reported)
            } else if delta > 0.05 {
                snapshotElapsed = estimate + delta * 0.25
                snapshotAt = Date()
            } else {
                snapshotElapsed = estimate
                snapshotAt = Date()
            }
        }

        localIsPlaying = status.isPlaying
        view.setPlayingState(status.isPlaying)
        if status.isPlaying { startElapsedTimer() } else { stopElapsedTimer() }

        // The queue itself changed (new playlist, songs added/removed): reload.
        if status.listCount != playlist.tracks.count || status.listVersion != listVersion {
            reloadQueue()
            return
        }

        guard let index = status.currentIndex, index < playlist.tracks.count else {
            if currentTrackIndex != nil {
                currentTrackIndex = nil
                view.setPlayingIndex(nil)
                view.clearLyrics()
                view.setElapsed(0)
            }
            return
        }

        // A queue slot can be replaced by a different song (NetEase does this
        // when you play a single song from "最近播放"), so the song id — not the
        // row index — is what decides whether the track really changed.
        let idChanged = !status.currentID.isEmpty && status.currentID != playlist.currentID
        if idChanged {
            self.playlist?.currentID = status.currentID
        }
        let indexChanged = currentTrackIndex != index
        guard idChanged || indexChanged else { return }

        currentTrackIndex = index
        view.setPlayingIndex(index)
        view.clearLiveLyric()
        view.clearLyrics()
        fetchLyrics(for: index)
        prefetchAround(index)
        elapsedSeconds = 0
        snapshotElapsed = 0
        snapshotAt = Date()
        view.setElapsed(0)
        refreshNowPlayingAnchor()
        if indexChanged, !view.isInteracting {
            view.scrollTo(index: index)
        }
    }

    /// Reload the whole queue after a playlist/source change.  The old flow is
    /// kept when the read fails; nothing is cleared or reported as "refresh failed".
    private func reloadQueue() {
        guard !reloadInFlight else { return }
        reloadInFlight = true
        let selectedID = lastSelectedTrackID
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let result = try? self.bridge.liveQueue()
            DispatchQueue.main.async {
                self.reloadInFlight = false
                guard self.isActive, let queue = result else { return }
                NSLog("TouchBarPal music queue reloaded tracks=\(queue.tracks.count)")
                self.present(queue: queue, keepSelection: selectedID,
                             transient: "播放队列已更新 · \(queue.tracks.count) 首")
            }
        }
    }

    // MARK: - Progress

    private func refreshNowPlayingAnchor() {
        guard isActive, !nowPlayingInFlight else { return }
        nowPlayingInFlight = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            let snapshot = SystemNowPlaying.shared.snapshot()
            DispatchQueue.main.async {
                self.nowPlayingInFlight = false
                guard self.isActive, let snapshot else { return }
                // While the page reports its own position, it wins: it is the
                // only source that notices a seek right away.
                if Date().timeIntervalSince(self.lastDomElapsedAt) < 3 { return }
                self.snapshotElapsed = max(0, snapshot.elapsed)
                self.snapshotAt = Date()
                self.elapsedSeconds = self.snapshotElapsed
                self.view?.setElapsed(self.elapsedSeconds)
            }
        }
    }

    private func startElapsedTimer() {
        guard elapsedTimer == nil else { return }
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            guard let self, self.localIsPlaying else { return }
            let value = self.snapshotElapsed + Date().timeIntervalSince(self.snapshotAt)
            self.elapsedSeconds = max(0, value)
            self.view?.setElapsed(self.elapsedSeconds)
        }
        RunLoop.main.add(timer, forMode: .common)
        elapsedTimer = timer
    }

    private func stopElapsedTimer() {
        elapsedTimer?.invalidate()
        elapsedTimer = nil
    }

    // MARK: - Playback

    private func sleeveTapped(index: Int) {
        guard let playlist, index >= 0, index < playlist.tracks.count else { return }
        if currentTrackIndex == index { togglePlayback() } else { play(index: index) }
    }

    private func statusPlayTapped(index: Int) {
        guard let playlist, index >= 0, index < playlist.tracks.count else { return }
        if currentTrackIndex == index { togglePlayback() } else { play(index: index) }
    }

    private func returnToCurrent() {
        guard let playlist, !playlist.tracks.isEmpty else { return }
        let index = currentTrackIndex ?? view?.playingIndex ?? 0
        guard index >= 0, index < playlist.tracks.count else { return }
        view?.scrollTo(index: index)
    }

    private func togglePlayback() {
        view?.showTransient("正在切换播放/暂停…")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            var ok = (try? self.bridge.togglePlayPause()) ?? false
            if !ok { ok = SystemNowPlaying.shared.togglePlayPause() }
            // Read the truth from the player state instead of guessing.
            Thread.sleep(forTimeInterval: 0.35)
            let status = try? self.bridge.liveStatus()
            DispatchQueue.main.async {
                guard self.isActive else { return }
                guard ok else {
                    self.view?.showTransient("播放/暂停失败：网易云没有响应")
                    return
                }
                if let status {
                    self.localIsPlaying = status.isPlaying
                    self.view?.setPlayingState(status.isPlaying)
                    if status.isPlaying { self.startElapsedTimer() } else { self.stopElapsedTimer() }
                    self.elapsedSeconds = self.snapshotElapsed
                    self.view?.setElapsed(self.elapsedSeconds)
                }
                self.view?.showTransient(self.localIsPlaying ? "播放" : "暂停")
            }
        }
    }

    private func play(index: Int) {
        guard let playlist, index >= 0, index < playlist.tracks.count else { return }
        let track = playlist.tracks[index]
        let sourceID = playlist.sourceID
        let sourceTitle = playlist.sourceTitle
        view?.showTransient("正在播放：\(track.title)")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            do {
                var played = (try? self.bridge.play(track: track, sourceID: sourceID)) ?? false
                if !played {
                    // The open page does not contain that song: go back to the
                    // playlist the queue came from, then retry once.
                    if (try? self.bridge.openPlaylist(sourceID: sourceID, title: sourceTitle)) == true {
                        Thread.sleep(forTimeInterval: 0.4)
                        played = (try? self.bridge.play(track: track, sourceID: sourceID)) ?? false
                    }
                }
                guard played else {
                    throw NSError(domain: "TouchBarPal", code: 2,
                                  userInfo: [NSLocalizedDescriptionKey: "这首歌当前未在网易云打开"])
                }
                // Verify through the player state (exact song id, not a guess).
                var confirmed = false
                for _ in 0..<20 {
                    Thread.sleep(forTimeInterval: 0.15)
                    if (try? self.bridge.liveStatus())?.currentID == track.id {
                        confirmed = true
                        break
                    }
                }
                guard confirmed else {
                    throw NSError(domain: "TouchBarPal", code: 3,
                                  userInfo: [NSLocalizedDescriptionKey: "网易云没有切到这首歌，请再点一次"])
                }
                DispatchQueue.main.async {
                    guard self.isActive else { return }
                    self.playlist?.currentID = track.id
                    self.currentTrackIndex = index
                    self.localIsPlaying = true
                    self.elapsedSeconds = 0
                    self.snapshotElapsed = 0
                    self.snapshotAt = Date()
                    self.lastDomElapsedAt = Date.distantPast
                    self.view?.setPlayingIndex(index)
                    self.view?.setPlayingState(true)
                    self.view?.setElapsed(0)
                    self.view?.clearLiveLyric()
                    self.startElapsedTimer()
                    self.prefetchAround(index)
                    self.fetchLyrics(for: index)
                }
            } catch {
                DispatchQueue.main.async {
                    guard self.isActive else { return }
                    self.view?.showTransient(error.localizedDescription)
                }
            }
        }
    }

    private func fetchLyrics(for index: Int) {
        guard let playlist, index >= 0, index < playlist.tracks.count else { return }
        let trackID = playlist.tracks[index].id
        LyricsStore.shared.lyrics(for: trackID) { [weak self] lines in
            DispatchQueue.main.async {
                guard let self, self.isActive, self.currentTrackIndex == index,
                      let current = self.playlist, index < current.tracks.count,
                      current.tracks[index].id == trackID else { return }
                self.view?.setLyrics(lines, for: trackID)
            }
        }
    }

    private func prefetchAround(_ index: Int) {
        guard let playlist, !playlist.tracks.isEmpty else { return }
        let lower = max(0, index - 20)
        let upper = min(playlist.tracks.count - 1, index + 30)
        guard lower <= upper else { return }
        ImageStore.shared.prefetch(Array(playlist.tracks[lower...upper]))
    }

    // MARK: - Control mode

    /// Ask the user before restarting NetEase with the DevTools port enabled.
    private func promptControlMode() {
        promptedControlMode = true
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "需要以调试模式启动网易云"
        alert.informativeText = """
        TouchBarPal 通过网易云本地的调试端口（9222）读取当前播放队列并切换歌曲。
        为了让音乐页可用，需要重新启动网易云（会中断当前播放，歌单和账号保留）。

        也可以之后在 设置 › 音乐 里随时重启。
        """
        alert.alertStyle = .informational
        alert.addButton(withTitle: "重启网易云并继续")
        alert.addButton(withTitle: "取消")
        if alert.runModal() == .alertFirstButtonReturn {
            restartNetEase()
        }
    }

    /// Restarts NetEase with `--remote-debugging-port=9222` and re-reads the queue.
    /// Called from the prompt above and from 设置 › 音乐.
    func restartNetEase(completion: ((Bool) -> Void)? = nil) {
        guard !isBusy else { return }
        isBusy = true
        view?.showTransient("正在重启网易云…")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: "com.netease.163music") {
                app.terminate()
            }
            Thread.sleep(forTimeInterval: 1.8)
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: "com.netease.163music")
            where !app.isTerminated {
                app.forceTerminate()
            }
            if let appURL = self.netEaseAppURL {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
                process.arguments = ["-n", "-a", appURL.path,
                                     "--args", "--remote-debugging-port=\(NetEaseBridge.controlPort)"]
                try? process.run()
            }
            var ready = false
            for _ in 0..<40 {
                Thread.sleep(forTimeInterval: 0.5)
                if self.bridge.isAvailable { ready = true; break }
            }
            DispatchQueue.main.async {
                self.isBusy = false
                self.onStateChange?()
                completion?(ready)
                guard self.isActive else { return }
                if ready {
                    self.loadQueue(interactive: true, transient: "已连接网易云")
                } else {
                    self.view?.showTransient("网易云没有打开调试端口")
                }
            }
        }
    }

    /// NetEase's bundle location, wherever the user installed it.
    private var netEaseAppURL: URL? {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.netease.163music") {
            return url
        }
        for path in ["/Applications/NeteaseMusic.app", "/Applications/网易云音乐.app"] {
            if FileManager.default.fileExists(atPath: path) {
                return URL(fileURLWithPath: path)
            }
        }
        return nil
    }

    /// Opens NetEase with the DevTools port when it is not running at all.
    func launchNetEaseInDebugMode() {
        guard let appURL = netEaseAppURL else {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "没有找到网易云音乐"
            alert.informativeText = "请先安装网易云音乐桌面版，再回到这里重试。"
            alert.addButton(withTitle: "好")
            alert.runModal()
            return
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-n", "-a", appURL.path,
                             "--args", "--remote-debugging-port=\(NetEaseBridge.controlPort)"]
        try? process.run()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
            self?.onStateChange?()
            if self?.isActive == true { self?.loadQueue(interactive: true) }
        }
    }

    /// 设置 › 音乐 的「重启网易云」入口：没运行就直接启动，运行中则重启。
    func restartOrLaunchNetEase(completion: ((Bool) -> Void)? = nil) {
        if NSRunningApplication.runningApplications(withBundleIdentifier: "com.netease.163music").isEmpty {
            launchNetEaseInDebugMode()
            completion?(false)
        } else {
            restartNetEase(completion: completion)
        }
    }

    // MARK: - Debug fixture

    private static func demoQueue() -> LiveQueue {
        let titles = ["夜航星", "Lemon", "晴天", "起风了", "稻香", "Faded",
                      "Shape of You", "Merry Christmas Mr. Lawrence", "雨爱",
                      "小城谣", "Viva La Vida", "Take Me Home, Country Roads",
                      "漠河舞厅", "Intro"]
        let tracks = titles.enumerated().map { index, title in
            Track(id: "demo-\(index)", title: title, artist: "演示歌手",
                  album: "演示专辑", coverURL: "",
                  duration: 200 + Double(index), index: index)
        }
        return LiveQueue(tracks: tracks,
                         sourceID: "demo",
                         sourceTitle: "演示队列",
                         listVersion: 1,
                         listCount: tracks.count,
                         currentID: tracks[3].id,
                         currentIndex: 3,
                         isPlaying: false)
    }
}