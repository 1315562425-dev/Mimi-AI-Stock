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
    let intradayMonitor: IntradayMonitorService?
    let lhbService: LHBAnalyzerService?
    let reviewService: DailyReviewService?
    let deepSeek: DeepSeekService?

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

    // Batch D 状态
    @Published var intradayAlerts: [IntradayAlertItem] = []
    @Published var intradayMessage: String = ""
    @Published var lhbRecords: [LHBHistoryRecord] = []
    @Published var lhbError: String = ""
    @Published var abcOutcomes: [BacktestOutcome] = []
    @Published var isBacktesting: Bool = false
    @Published var evalReport: StrategyEvaluationReport? = nil
    @Published var dailyReviewMarkdown: String = ""

    // DeepSeek 官方 API & 精选分级状态
    @Published var formalPicks: [WatchlistItem] = []
    @Published var backupPicks: [WatchlistItem] = []
    @Published var screeningDiagnostics: ScoringDiagnosticsSummary? = nil
    @Published var stockAIResults: [String: DeepSeekStockAnalysis] = [:]
    @Published var analyzingCodes: Set<String> = []
    @Published var deepSeekConfigured: Bool = false
    @Published var deepSeekMaskedKey: String = "未配置"
    @Published var deepSeekConfig: DeepSeekBudgetConfig = DeepSeekBudgetConfig()
    @Published var deepSeekUsage: DeepSeekDailyUsage = DeepSeekDailyUsage(date: "", calls: 0, promptTokens: 0, completionTokens: 0, cacheHitTokens: 0, estimatedCostUSD: 0)
    @Published var deepSeekTestMessage: String = ""
    @Published var isTestingDeepSeek: Bool = false
    @Published var holdingAIResults: [Int64: String] = [:]
    @Published var dailyReviewAI: String = ""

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
            let monitor = IntradayMonitorService(repo: repository, db: database)
            let lhb = LHBAnalyzerService(db: database)
            let review = DailyReviewService(db: database, repo: repository, paper: paper)
            let ds = DeepSeekService(db: database)
            self.db = database
            self.repo = repository
            self.healthService = checker
            self.automation = autoService
            self.screenerService = screener
            self.signalTracker = tracker
            self.paperEngine = paper
            self.positionAdvisor = advisor
            self.intradayMonitor = monitor
            self.lhbService = lhb
            self.reviewService = review
            self.deepSeek = ds
            refreshLocalDiagnostics()
            self.signalHistory = tracker.queryHistory()
            refreshBatchCState()
            refreshBatchDState()
            refreshDeepSeekState()
        } catch {
            self.db = nil
            self.repo = nil
            self.healthService = nil
            self.automation = nil
            self.screenerService = nil
            self.signalTracker = nil
            self.paperEngine = nil
            self.positionAdvisor = nil
            self.intradayMonitor = nil
            self.lhbService = nil
            self.reviewService = nil
            self.deepSeek = nil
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
        formalPicks = Array(outcome.watchlist.filter { $0.score >= 80.0 }.prefix(5))
        backupPicks = outcome.watchlist.filter { $0.score >= 75.0 && $0.score < 80.0 }
        screeningDiagnostics = outcome.diagnostics
        watchlistMessage = outcome.watchlistMessage.isEmpty ? outcome.error : outcome.watchlistMessage
        if outcome.error.isEmpty {
            screenerStatusText = "扫描 \(outcome.scannedCount) 只 · 初筛 \(outcome.stage1Count) 只 · 正式精选 \(formalPicks.count) 只 · \(outcome.source)"
            let saved = signalTracker.saveDailySignals(candidates: outcome.candidates, dataSource: outcome.source, dataTime: outcome.tradeDate)
            screenProgressText = "量化完成（新增信号 \(saved) 条）"
            signalHistory = signalTracker.queryHistory()

            // 仅对正式精选（3~5只）自动调用 DeepSeek，严禁全市场数千只逐只调用
            if let ds = deepSeek, ds.hasAPIKey(), ds.loadConfig().autoAnalyzeFormalPicks, !formalPicks.isEmpty {
                screenProgressText = "正在为 \(formalPicks.count) 只正式精选请求 DeepSeek 独立分析..."
                for item in formalPicks {
                    let res = await ds.analyzeCandidate(item, tradeDate: outcome.tradeDate, marketAdvice: outcome.regime.advice, forceRefresh: false)
                    stockAIResults[item.code] = res
                }
                refreshDeepSeekState()
                screenProgressText = "选股与 DeepSeek 分析完成（正式精选 \(formalPicks.count) 只）"
            }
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

    // MARK: - Batch D: 盘中、龙虎榜、回测ABC、评估与复盘
    func refreshBatchDState() {
        if let intradayMonitor {
            intradayAlerts = intradayMonitor.recentAlerts()
        }
        if let lhbService {
            lhbRecords = lhbService.queryHistory()
        }
        if let reviewService {
            dailyReviewMarkdown = reviewService.latestReport() ?? ""
        }
        if let paperSummary {
            evalReport = StrategyEvaluator.evaluate(signals: signalHistory, paperSummary: paperSummary)
        }
    }

    func runIntradayScan(simTest: Bool) async {
        guard let intradayMonitor else { return }
        let res = await intradayMonitor.scan(simTest: simTest)
        intradayAlerts = res.alerts
        intradayMessage = res.message
        refreshLocalDiagnostics()
    }

    func fetchLHB() async {
        guard let lhbService else { return }
        let res = await lhbService.fetchLatest()
        lhbRecords = res.items
        lhbError = res.error
        refreshLocalDiagnostics()
    }

    func runABCBacktest() async {
        guard let repo else { return }
        isBacktesting = true
        defer { isBacktesting = false }

        // 使用主流样本股真实一年前复权日线执行无未来函数回测
        let sampleCodes = [("000001", "平安银行"), ("600519", "贵州茅台"), ("300750", "宁德时代"), ("600036", "招商银行"), ("002594", "比亚迪")]
        var universe: [StockInput] = []
        for (c, n) in sampleCodes {
            let (bars, _, _) = await repo.getHist(code: c, days: 250)
            if bars.count >= 30 {
                universe.append(StockInput(code: c, name: n, bars: bars))
            }
        }
        if !universe.isEmpty {
            abcOutcomes = BacktestEngine.compareABC(universe: universe)
        }
    }

    func generateDailyReview() {
        guard let reviewService else { return }
        dailyReviewMarkdown = reviewService.generate()
        refreshBatchCState()
        refreshBatchDState()
        refreshLocalDiagnostics()
    }

    // MARK: - DeepSeek API 管理、按需分析与费用统计
    func refreshDeepSeekState() {
        guard let ds = deepSeek else { return }
        deepSeekConfigured = ds.hasAPIKey()
        deepSeekMaskedKey = ds.maskedAPIKey()
        deepSeekConfig = ds.loadConfig()
        deepSeekUsage = ds.loadTodayUsage()
    }

    func saveDeepSeekAPIKey(_ key: String) -> Bool {
        guard let ds = deepSeek else { return false }
        let ok = ds.saveAPIKey(key)
        refreshDeepSeekState()
        deepSeekTestMessage = ok ? "API Key 已安全保存至 iOS Keychain" : "保存失败：Key 不能为空"
        return ok
    }

    func deleteDeepSeekAPIKey() {
        guard let ds = deepSeek else { return }
        _ = ds.deleteAPIKey()
        refreshDeepSeekState()
        deepSeekTestMessage = "已从 Keychain 删除 DeepSeek API Key"
    }

    func saveDeepSeekBudgetConfig(_ cfg: DeepSeekBudgetConfig) {
        guard let ds = deepSeek else { return }
        ds.saveConfig(cfg)
        refreshDeepSeekState()
    }

    func testDeepSeekConnection() async {
        guard let ds = deepSeek else { return }
        isTestingDeepSeek = true
        defer {
            isTestingDeepSeek = false
            refreshDeepSeekState()
        }
        let res = await ds.testConnection()
        deepSeekTestMessage = res.message
    }

    func analyzeStockWithDeepSeek(_ item: WatchlistItem, forceRefresh: Bool = false) async {
        guard let ds = deepSeek else { return }
        analyzingCodes.insert(item.code)
        defer {
            analyzingCodes.remove(item.code)
            refreshDeepSeekState()
        }
        let adv = lastRegime?.advice ?? "震荡"
        let res = await ds.analyzeCandidate(item, tradeDate: todayString, marketAdvice: adv, forceRefresh: forceRefresh)
        stockAIResults[item.code] = res
    }

    func diagnoseHoldingWithDeepSeek(holding: UserHoldingRecord, currentPrice: Double, diag: HoldingDiagnosis) async {
        guard let ds = deepSeek else { return }
        analyzingCodes.insert(holding.code)
        defer {
            analyzingCodes.remove(holding.code)
            refreshDeepSeekState()
        }
        let res = await ds.analyzeHolding(holding: holding, currentPrice: currentPrice, diag: diag)
        holdingAIResults[holding.id] = res.text
    }

    func summarizeDailyReviewWithDeepSeek() async {
        guard let ds = deepSeek, !dailyReviewMarkdown.isEmpty else { return }
        let res = await ds.summarizeDailyReview(markdown: dailyReviewMarkdown)
        dailyReviewAI = res.text
        refreshDeepSeekState()
    }
}
