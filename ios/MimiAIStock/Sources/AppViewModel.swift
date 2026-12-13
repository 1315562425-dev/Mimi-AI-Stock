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
    let paperEngine: PaperTradingEngine?
    let positionAdvisor: PositionAdvisorService?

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

    // Batch C 状态
    @Published var paperSummary: PaperAccountSummary? = nil
    @Published var paperPositions: [PaperPosition] = []
    @Published var paperTrades: [PaperTradeRecord] = []
    @Published var equityCurve: [EquityPoint] = []
    @Published var paperActionMessage: String = ""
    @Published var userHoldings: [UserHoldingRecord] = []
    @Published var userActions: [UserTradeActionRecord] = []

    var todayString: String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        return f.string(from: Date())
    }

    init() {
        do {
            let database = try MimiDatabase()
            let repository = MarketRepository(db: database)
            let checker = HealthCheckService(db: database, repo: repository)
            let autoService = MarketAutomationService(repo: repository)
            let screener = FullMarketScreenerService(repo: repository, db: database)
            let tracker = SignalTrackerService(repo: repository, db: database)
            let paper = PaperTradingEngine(db: database)
            let advisor = PositionAdvisorService(db: database)
            self.db = database
            self.repo = repository
            self.healthService = checker
            self.automation = autoService
            self.screenerService = screener
            self.signalTracker = tracker
            self.paperEngine = paper
            self.positionAdvisor = advisor
            refreshLocalDiagnostics()
            self.signalHistory = tracker.queryHistory()
            refreshBatchCState()
        } catch {
            self.db = nil
            self.repo = nil
            self.healthService = nil
            self.automation = nil
            self.screenerService = nil
            self.signalTracker = nil
            self.paperEngine = nil
            self.positionAdvisor = nil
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

    // MARK: - Batch C: 模拟交易与个人持仓顾问
    func refreshBatchCState() {
        if let paperEngine {
            paperSummary = paperEngine.summary()
            paperPositions = paperEngine.listPositions()
            paperTrades = paperEngine.listTrades()
            equityCurve = paperEngine.listEquityCurve()
        }
        if let positionAdvisor {
            userHoldings = positionAdvisor.listHoldings()
            userActions = positionAdvisor.listActions()
        }
    }

    func submitPaperBuy(code: String, name: String, price: Double) {
        guard let paperEngine else { return }
        let sl = MarketRules.roundPrice(price * 0.95)
        let tp = MarketRules.roundPrice(price * 1.10)
        let res = paperEngine.submitBuy(
            code: code, name: name, price: price, prevClose: price, volume: 1_000_000,
            stopLoss: sl, takeProfit: tp, tradeDate: todayString
        )
        paperActionMessage = res.message
        _ = paperEngine.recordEquitySnapshot(date: todayString)
        refreshBatchCState()
        refreshLocalDiagnostics()
    }

    func submitPaperSell(code: String, price: Double) {
        guard let paperEngine else { return }
        let res = paperEngine.submitSell(
            code: code, price: price, prevClose: price, volume: 1_000_000, tradeDate: todayString
        )
        paperActionMessage = res.message
        _ = paperEngine.recordEquitySnapshot(date: todayString)
        refreshBatchCState()
        refreshLocalDiagnostics()
    }

    func rollPaperTradingDay() {
        guard let paperEngine else { return }
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Date()) ?? Date()
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        paperEngine.rollTradingDay(currentDate: f.string(from: tomorrow))
        paperActionMessage = "已推进 T+1 交易日，昨日买入持仓已解锁可卖"
        refreshBatchCState()
    }

    func resetPaperAccount() {
        guard let paperEngine else { return }
        try? paperEngine.resetAccount()
        paperActionMessage = "模拟账户已重置为 10,000 元（重置前已自动备份）"
        refreshBatchCState()
        refreshLocalDiagnostics()
    }

    func addUserHolding(code: String, name: String, price: Double, qty: Int, notes: String) {
        guard let positionAdvisor else { return }
        _ = positionAdvisor.addHolding(code: code, name: name, buyPrice: price, qty: qty, buyDate: todayString, notes: notes)
        refreshBatchCState()
        refreshLocalDiagnostics()
    }

    func recordHoldingAction(holdingId: Int64, actionType: String, price: Double, qty: Int) {
        guard let positionAdvisor else { return }
        _ = positionAdvisor.recordAction(holdingId: holdingId, actionType: actionType, price: price, qty: qty, tradeDate: todayString)
        refreshBatchCState()
        refreshLocalDiagnostics()
    }
}
