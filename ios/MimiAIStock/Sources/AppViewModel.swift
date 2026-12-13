import Foundation
import SwiftUI

@MainActor
final class AppViewModel: ObservableObject {
    let db: MimiDatabase?
    let repo: MarketRepository?
    let healthService: HealthCheckService?
    let automation: MarketAutomationService?
    let screenerService: FullMarketScreenerService?
    let signalTracker: SignalTrackerService?

    @Published var initError: String = ""
    @Published var healthItems: [HealthCheckItem] = []
    @Published var tableCounts: [(name: String, count: Int)] = []
    @Published var backups: [URL] = []
    @Published var telemetry: ProviderTelemetry = ProviderTelemetry()
    @Published var backupMessage: String = ""

    // Batch B 状态
    @Published var isScreening: Bool = false
    @Published var screenProgressText: String = ""
    @Published var screenerStatusText: String = "点击右侧按钮执行全市场扫描"
    @Published var lastRegime: MarketRegimeAssessment? = nil
    @Published var watchlist: [WatchlistItem] = []
    @Published var watchlistMessage: String = "尚未执行扫描（不伪装真实行情推荐）"
    @Published var hotSectors: [ScoredSector] = []
    @Published var signalHistory: [SignalHistoryRecord] = []

    init() {
        do {
            let database = try MimiDatabase()
            let repository = MarketRepository(db: database)
            let checker = HealthCheckService(db: database, repo: repository)
            let autoService = MarketAutomationService(repo: repository)
            let screener = FullMarketScreenerService(repo: repository, db: database)
            let tracker = SignalTrackerService(repo: repository, db: database)
            self.db = database
            self.repo = repository
            self.healthService = checker
            self.automation = autoService
            self.screenerService = screener
            self.signalTracker = tracker
            refreshLocalDiagnostics()
            self.signalHistory = tracker.queryHistory()
        } catch {
            self.db = nil
            self.repo = nil
            self.healthService = nil
            self.automation = nil
            self.screenerService = nil
            self.signalTracker = nil
            self.initError = error.localizedDescription
        }
    }

    func refreshLocalDiagnostics() {
        if let healthService {
            healthItems = healthService.runLocalChecks()
        }
        if let db {
            tableCounts = (try? db.tableRowCounts()) ?? []
            backups = (try? db.listBackups()) ?? []
        }
        if let repo {
            telemetry = repo.provider.getTelemetry()
        }
    }

    func manualRefreshMarket() async {
        guard let automation, let healthService else { return }
        await automation.refreshNow(force: true)
        let netItem = await healthService.checkMarketConnectivity()
        var local = healthService.runLocalChecks()
        local.append(netItem)
        healthItems = local
        refreshLocalDiagnostics()
    }

    func createBackup() {
        guard let db else { return }
        do {
            if let url = try db.backup(tag: "manual") {
                backupMessage = "备份成功：\(url.lastPathComponent)"
            }
            refreshLocalDiagnostics()
        } catch {
            backupMessage = "备份失败：\(error.localizedDescription)"
        }
    }

    // MARK: - Batch B: 全市场扫描与信号追踪
    func runFullScreener() async {
        guard let screenerService, let signalTracker else { return }
        isScreening = true
        screenProgressText = "正在初始化扫描..."
        defer {
            isScreening = false
            refreshLocalDiagnostics()
        }

        let outcome = await screenerService.runFullScan { cur, tot, msg in
            Task { @MainActor in
                self.screenProgressText = "\(msg) (\(cur)/\(tot))"
            }
        }
        lastRegime = outcome.regime
        hotSectors = outcome.hotSectors
        watchlist = outcome.watchlist
        watchlistMessage = outcome.watchlistMessage.isEmpty ? outcome.error : outcome.watchlistMessage
        if outcome.error.isEmpty {
            screenerStatusText = "扫描 \(outcome.scannedCount) 只 · 初筛 \(outcome.stage1Count) 只 · \(outcome.source)"
            let saved = signalTracker.saveDailySignals(candidates: outcome.candidates, dataSource: outcome.source, dataTime: outcome.tradeDate)
            screenProgressText = "完成（新增信号记录 \(saved) 条）"
            signalHistory = signalTracker.queryHistory()
        } else {
            screenerStatusText = "扫描失败：\(outcome.error)"
            screenProgressText = ""
        }
    }

    func trackPendingSignals() async {
        guard let signalTracker else { return }
        let (updated, missing) = await signalTracker.trackPendingSignals()
        signalHistory = signalTracker.queryHistory()
        screenProgressText = "信号追踪完成：更新 \(updated) 条，缺失 \(missing) 条"
        refreshLocalDiagnostics()
    }
}
