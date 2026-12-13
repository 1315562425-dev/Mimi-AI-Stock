import Foundation
import Network

public protocol NetworkReachabilityMonitoring: AnyObject {
    var isConnected: Bool { get }
    var onStatusChange: ((Bool) -> Void)? { get set }
    func start()
    func stop()
}

public final class SystemNetworkMonitor: NetworkReachabilityMonitoring {
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "com.mimistock.network.monitor")
    private let lock = NSLock()
    private var _connected: Bool = true
    public var onStatusChange: ((Bool) -> Void)?

    public var isConnected: Bool {
        lock.withLock { _connected }
    }

    public init() {}

    public func start() {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            let online = (path.status == .satisfied)
            let changed = self.lock.withLock { () -> Bool in
                let diff = (self._connected != online)
                self._connected = online
                return diff
            }
            if changed {
                DispatchQueue.main.async {
                    self.onStatusChange?(online)
                }
            }
        }
        monitor.start(queue: queue)
    }

    public func stop() {
        monitor.cancel()
    }
}

/// 统一行情自动化管理服务（由所有页面共享，避免各页面重复请求）
@MainActor
public final class MarketAutomationService: ObservableObject {
    public static let kvAutoRefreshKey = "auto_refresh_enabled"
    public static let kvRefreshIntervalKey = "auto_refresh_interval_sec"

    public let repo: MarketRepository
    private let networkMonitor: NetworkReachabilityMonitoring
    private var timer: Timer?

    // 配置（默认开启，30 秒间隔）
    @Published public var autoRefreshEnabled: Bool = true {
        didSet {
            try? repo.db.setKV(Self.kvAutoRefreshKey, value: autoRefreshEnabled ? "1" : "0")
            rescheduleTimer()
        }
    }

    @Published public var refreshIntervalSeconds: TimeInterval = 30 {
        didSet {
            let clamped = max(10, refreshIntervalSeconds)
            if clamped != refreshIntervalSeconds {
                refreshIntervalSeconds = clamped
                return
            }
            try? repo.db.setKV(Self.kvRefreshIntervalKey, value: String(Int(clamped)))
            rescheduleTimer()
        }
    }

    // 实时行情与状态
    @Published public private(set) var indices: [IndexQuote] = []
    @Published public private(set) var marketSource: String = "未请求"
    @Published public private(set) var marketStatusLabel: String = "未加载"
    @Published public private(set) var lastUpdatedAt: String = "--"
    @Published public private(set) var lastValidDate: Date? = nil
    @Published public private(set) var nextRefreshAt: Date? = nil
    @Published public private(set) var nextRefreshCountdown: Int = 0
    @Published public private(set) var respMs: Int = 0
    @Published public private(set) var isStaleData: Bool = false
    @Published public private(set) var isOffline: Bool = false
    @Published public private(set) var isRefreshing: Bool = false
    @Published public private(set) var lastError: String = ""
    @Published public private(set) var phaseNote: String = "待检查"

    public init(repo: MarketRepository, networkMonitor: NetworkReachabilityMonitoring = SystemNetworkMonitor()) {
        self.repo = repo
        self.networkMonitor = networkMonitor

        // 从 SQLite kv 恢复设置
        if let savedEnabled = try? repo.db.getKV(Self.kvAutoRefreshKey) {
            self.autoRefreshEnabled = (savedEnabled != "0")
        }
        if let savedSec = try? repo.db.getKV(Self.kvRefreshIntervalKey), let sec = TimeInterval(savedSec), sec >= 10 {
            self.refreshIntervalSeconds = sec
        }

        self.isOffline = !networkMonitor.isConnected
        networkMonitor.onStatusChange = { [weak self] online in
            Task { @MainActor [weak self] in
                await self?.handleNetworkChange(online: online)
            }
        }
        networkMonitor.start()
    }

    deinit {
        timer?.invalidate()
        networkMonitor.stop()
    }

    /// App 启动或切回前台时调用：根据数据新鲜度自动决定是否刷新
    public func onAppBecameActive(now: Date = Date()) async {
        rescheduleTimer()
        evaluatePhaseTasks(now: now)

        let ttl = effectiveTTL(now: now)
        if !repo.isIndexFresh(ttl: ttl) {
            await refreshNow(force: false, now: now)
        } else {
            updateStaleFlag(now: now)
        }
    }

    public func onAppEnteredBackground() {
        timer?.invalidate()
        timer = nil
    }

    public func handleNetworkChange(online: Bool) async {
        isOffline = !online
        if !online {
            if !indices.isEmpty {
                isStaleData = true
                marketStatusLabel = "延迟(离线缓存)"
            } else {
                marketStatusLabel = "缺失(无网络)"
            }
            lastError = "当前网络中断，保留最后一次有效数据"
        } else {
            lastError = ""
            // 网络恢复后自动补齐
            await refreshNow(force: true)
        }
    }

    /// 统一刷新入口（带防重入、TTL 缓存去重与断网保护）
    public func refreshNow(force: Bool = false, now: Date = Date()) async {
        if isRefreshing { return }

        if !networkMonitor.isConnected {
            isOffline = true
            if !indices.isEmpty {
                isStaleData = true
                marketStatusLabel = "延迟(离线缓存)"
            } else {
                marketStatusLabel = "缺失(无网络)"
            }
            lastError = "当前无网络连接"
            return
        }

        let ttl = force ? 0 : effectiveTTL(now: now)
        if !force && repo.isIndexFresh(ttl: ttl) && !indices.isEmpty {
            updateStaleFlag(now: now)
            return
        }

        isRefreshing = true
        defer {
            isRefreshing = false
            scheduleNextRefreshAnchor(from: Date())
        }

        evaluatePhaseTasks(now: now)
        let res = await repo.indexSpot(ttl: ttl)
        if res.ok && !res.items.isEmpty {
            indices = res.items
            marketSource = res.source
            marketStatusLabel = res.statusLabel
            lastUpdatedAt = res.recvTime
            lastValidDate = Date()
            respMs = res.respMs
            isStaleData = false
            lastError = ""
            isOffline = false
        } else {
            // 失败时保留最后一次有效数据，明确标记为延迟/过期或缺失
            if !indices.isEmpty {
                isStaleData = true
                marketStatusLabel = "过期(沿用缓存)"
            } else {
                marketStatusLabel = "缺失"
            }
            marketSource = res.source
            lastError = res.error.isEmpty ? "行情获取失败" : res.error
        }
    }

    public func evaluatePhaseTasks(now: Date = Date()) {
        let isTD = repo.isTradingDay(now)
        let st = MarketRules.marketStatus(date: now, isTradingDay: isTD)
        switch st.phase {
        case .preOpen, .auction:
            let ready = repo.hasPreOpenDataReady()
            phaseNote = ready ? "\(st.label) · 基础日历与数据已检查" : "\(st.label) · 建议同步股票列表"
        case .trading:
            phaseNote = "\(st.label) · 前台自动刷新中"
        case .lunch:
            phaseNote = "\(st.label) · 午间暂停高频请求"
        case .afterClose:
            let td = repo.lastCompletedTradingDay(now: now)
            if repo.hasCompletedPostCloseSync(for: td) {
                phaseNote = "已收盘 · \(td) 日线复盘数据已同步"
            } else {
                phaseNote = "已收盘 · 待同步 \(td) 收盘日线"
            }
        case .closedWeekend, .closedHoliday:
            phaseNote = "\(st.label) · 仅展示最近收盘数据"
        }
    }

    public func effectiveTTL(now: Date = Date()) -> TimeInterval {
        let isTD = repo.isTradingDay(now)
        let st = MarketRules.marketStatus(date: now, isTradingDay: isTD)
        switch st.phase {
        case .trading:
            return max(10, min(refreshIntervalSeconds - 2, 25))
        case .auction:
            return 30
        default:
            return 300 // 非连续交易时段延长缓存 TTL，避免触发东财限流
        }
    }

    private func updateStaleFlag(now: Date) {
        guard let valid = lastValidDate else { return }
        let age = now.timeIntervalSince(valid)
        let threshold = max(refreshIntervalSeconds * 2.5, 90)
        if age > threshold && !indices.isEmpty {
            isStaleData = true
            if !marketStatusLabel.contains("过期") && !marketStatusLabel.contains("延迟") {
                marketStatusLabel = "延迟(待更新)"
            }
        }
    }

    private func scheduleNextRefreshAnchor(from date: Date) {
        guard autoRefreshEnabled else {
            nextRefreshAt = nil
            nextRefreshCountdown = 0
            return
        }
        nextRefreshAt = date.addingTimeInterval(refreshIntervalSeconds)
        nextRefreshCountdown = Int(refreshIntervalSeconds)
    }

    private func rescheduleTimer() {
        timer?.invalidate()
        timer = nil
        guard autoRefreshEnabled else {
            nextRefreshAt = nil
            nextRefreshCountdown = 0
            return
        }
        scheduleNextRefreshAnchor(from: Date())
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.onTimerTick()
            }
        }
    }

    private func onTimerTick() async {
        guard autoRefreshEnabled else { return }
        let now = Date()
        updateStaleFlag(now: now)

        if let next = nextRefreshAt {
            let rem = Int(ceil(next.timeIntervalSince(now)))
            if rem <= 0 {
                let isTD = repo.isTradingDay(now)
                let st = MarketRules.marketStatus(date: now, isTradingDay: isTD)
                // 盘中/集合竞价自动刷新；非交易时段仅在未拉取过或过期时低频检查
                if st.canMonitorLive || indices.isEmpty || isStaleData {
                    await refreshNow(force: st.canMonitorLive, now: now)
                } else {
                    scheduleNextRefreshAnchor(from: now)
                }
            } else {
                nextRefreshCountdown = rem
            }
        }
    }
}
