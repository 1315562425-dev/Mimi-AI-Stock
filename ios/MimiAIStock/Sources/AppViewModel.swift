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
    let aiManager: AIProviderManager?
    let alertService: SmartAlertService?
    let intradayOpportunity: IntradayOpportunityService?
    let holdingCenter: HoldingCenterService?
    let singleStockAnalyzer: SingleStockAnalyzerService?
    let top5Analyzer: Top5WatchAnalysisService?
    let radarService: IntradayRadarService?
    let arenaService: AIModelArenaService?
    let jointOrchestrator: JointResearchOrchestrator?
    let tradeLedger: TradeLedgerService?
    let stockLookup: StockLookupService?
    let watchlistCenter: WatchlistCenterService?
    private var intradayTimer: Timer?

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

    // 三大模型统一管理状态
    @Published var multiAIConfig: MultiAIConfig = MultiAIConfig()
    @Published var multiAIStatuses: [AIProviderStatus] = []
    @Published var multiAITestMessage: String = ""
    @Published var isTestingMultiAI: Bool = false

    // 六阶段新增状态
    @Published var smartTradePlans: [String: SmartTradePlan] = [:]
    @Published var holdingSmartReports: [HoldingSmartReport] = []
    @Published var combatEvalReport: CombatEvaluationReport? = nil
    @Published var selfEvalReport: SelfEvaluationReport? = nil
    @Published var experimentalStrategies: [ExperimentalStrategyRecord] = []
    @Published var isRunningExperiment: Bool = false
    @Published var alertRules: [PriceAlertRule] = []
    @Published var alertHistory: [PriceAlertHistoryRecord] = []
    @Published var alertPermissionStatus: String = "未检测"
    @Published var alertStatusMessage: String = ""
    @Published var hasTodayReview: Bool = false

    // 盘中机会（前台定时扫描）
    @Published var intradayOpportunityResult: IntradayOpportunityResult? = nil
    @Published var isScanningIntradayOpportunity: Bool = false
    @Published var intradayAutoScanEnabled: Bool = false {
        didSet { rescheduleIntradayTimer() }
    }
    @Published var intradaySimTest: Bool = false
    public let intradayScanIntervalSeconds: TimeInterval = 180

    // 持仓实时不复权行情缓存与双账户智能持仓中心
    @Published var isRefreshingHoldings: Bool = false
    @Published var holdingQuoteStatusText: String = "点击刷新获取最新不复权现价"
    @Published var selectedHoldingAccountTab: String = "live" // "live" | "paper"
    @Published var holdingAccountOverview: HoldingAccountOverview? = nil
    @Published var liveAccountOverview: HoldingAccountOverview? = nil
    @Published var paperAccountOverview: HoldingAccountOverview? = nil
    @Published var unifiedHoldings: [UnifiedHoldingItem] = []
    @Published var liveUnifiedHoldings: [UnifiedHoldingItem] = []
    @Published var paperUnifiedHoldings: [UnifiedHoldingItem] = []
    @Published var holdingRankMode: HoldingRankMode = .composite
    @Published var holdingTradeReview: HoldingTradeReviewSummary? = nil
    @Published var holdingDiagnosisHistory: [HoldingDiagnosisRecord] = []
    @Published var liveDiagnosisHistory: [HoldingDiagnosisRecord] = []
    @Published var paperDiagnosisHistory: [HoldingDiagnosisRecord] = []
    @Published var deletedLiveHoldings: [UserHoldingRecord] = []
    @Published var lastDeletedHolding: UserHoldingRecord? = nil
    @Published var liveActionMessage: String = ""
    @Published var liveInitialCapital: Double? = nil
    @Published var liveAvailableCash: Double? = nil
    @Published var holdingKlines: [String: [DailyBar]] = [:]
    private var latestHoldingQuotes: [String: (quote: SpotQuote, source: String, updatedAt: String, statusLabel: String)] = [:]

    // 个股智能分析状态
    @Published var isAnalyzingSingleStock: Bool = false
    @Published var singleStockResult: SingleStockAnalysisResult? = nil
    @Published var singleStockError: String = ""
    @Published var userWatchlist: [UserWatchlistItem] = []
    @Published var stockAnalysisHistory: [StockAnalysisHistoryRecord] = []

    // 六阶段全闭环新增状态（Top5自动AI / 市场环境 / 盘中雷达 / 模型竞技场 / 策略实验室 / 智能管家）
    @Published var top5Reports: [Top5WatchAIReport] = []
    @Published var top5BudgetPaused: Bool = false
    @Published var top5StatusMessage: String = ""
    @Published var marketEnvReport: MarketEnvironmentReport? = nil
    @Published var radarEvents: [RadarEvent] = []
    @Published var arenaStats: [ModelArenaStats] = []
    @Published var arenaPredictions: [ModelPredictionRecord] = []
    @Published var strategyLabReports: [StrategyLabReport] = []
    @Published var butlerRiskAlerts: [ButlerRiskAlert] = []
    @Published var weeklyReport: WeeklyButlerReport? = nil
    @Published var postCloseStatusText: String = ""

    // V2 全市场六策略 + 五层漏斗 + 潜力池 + 安心买入 + 三大模型联合投研
    @Published var coverageReport: ScanCoverageReport? = nil
    @Published var strategyHitsByCode: [String: [StrategyHit]] = [:]
    @Published var experimentalScores: [String: ExperimentalScoreResult] = [:]
    @Published var potentialPool: [PotentialStockItem] = []
    @Published var safeBuyAssessments: [SafeBuyAssessment] = []
    @Published var funnelSummary: FunnelSummary? = nil
    @Published var marketEnvV2: MarketEnvV2Result? = nil
    @Published var stockV2Metrics: [String: StockV2Metrics] = [:]
    @Published var strategyPerfStats: [StrategyPerformanceStats] = []
    @Published var jointReports: [String: JointResearchReport] = [:]
    @Published var isRunningJointResearch: Bool = false
    @Published var providerMetricsSummary: ProviderMetricsSummary? = nil
    @Published var unifiedEntities: [UnifiedStockEntity] = []
    @Published var l5Traces: [L5TraceResult] = []
    @Published var unifiedTradeDate: String = ""
    @Published var sentimentDetail: MarketSentimentDetail? = nil
    @Published var industryHeat: [SectorHeatItem] = []
    @Published var conceptHeat: [SectorHeatItem] = []
    @Published var watchlistCenterItems: [WatchlistCenterItem] = []
    @Published var watchlistRefreshSummary: WatchlistRefreshSummary? = nil
    @Published var isRefreshingWatchlist: Bool = false
    @Published var lowLurkItems: [LowLurkItem] = []
    @Published var lowLurkArchivedItems: [LowLurkItem] = []
    @Published var lowLurkStatusText: String = "冷启动/回前台自动检查刷新（仅量化，不调用大模型）"
    @Published var dualRefreshSummaryText: String = ""
    @Published var isRunningDualScan: Bool = false
    @Published var thsMomentumResult: THSMomentumScanResult? = nil
    @Published var dualStrategyHitCodes: Set<String> = []
    private var lastDualRefreshDate: Date? = nil

    // 实盘/模拟双账户 V2 账本状态（严格隔离）
    @Published var paperLedgerOutcome: AccountReplayOutcome? = nil
    @Published var liveLedgerOutcome: AccountReplayOutcome? = nil
    @Published var lastDeletedPaperRecord: TradeLedgerRecord? = nil
    @Published var lastDeletedLiveRecord: TradeLedgerRecord? = nil
    @Published var paperReviews: [TradeReviewRecord] = []
    @Published var liveReviews: [TradeReviewRecord] = []
    @Published var lastDeletedPaperReview: TradeReviewRecord? = nil
    @Published var lastDeletedLiveReview: TradeReviewRecord? = nil
    @Published var paperSyncStatus: PositionSyncStatus? = nil
    @Published var unifiedTrashItems: [UnifiedTrashItem] = []
    @Published var ledgerActionMessage: String = ""
    @Published var ledgerErrorMessage: String = ""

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
            let alerts = SmartAlertService(db: database)
            let intraOpp = IntradayOpportunityService(repo: repository, db: database, alertService: alerts)
            let hCenter = HoldingCenterService(db: database)
            let singleAnalyzer = SingleStockAnalyzerService(db: database)
            let top5Svc = Top5WatchAnalysisService(db: database, aiManager: ds.providerManager)
            let radarSvc = IntradayRadarService(db: database, alertService: alerts)
            let arenaSvc = AIModelArenaService(db: database)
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
            self.aiManager = ds.providerManager
            self.alertService = alerts
            self.intradayOpportunity = intraOpp
            self.holdingCenter = hCenter
            self.singleStockAnalyzer = singleAnalyzer
            self.top5Analyzer = top5Svc
            self.radarService = radarSvc
            self.arenaService = arenaSvc
            self.jointOrchestrator = JointResearchOrchestrator(db: database, aiManager: ds.providerManager)
            self.tradeLedger = TradeLedgerService(db: database)
            self.stockLookup = StockLookupService(db: database, repo: repository)
            self.watchlistCenter = WatchlistCenterService(db: database)
            self.selectedHoldingAccountTab = (try? database.getKV("selected_holding_account_tab")) ?? "live"
            refreshLocalDiagnostics()
            self.signalHistory = tracker.queryHistory()
            _ = review.checkAndCatchUp()
            refreshBatchCState()
            refreshBatchDState()
            refreshDeepSeekState()
            refreshAlertsState()
            refreshSingleStockLists()
            refreshTradeLedgers()
            restoreUnifiedPoolFromDB(database)
            reloadLowLurkAndTHSFromDB()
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
            self.aiManager = nil
            self.alertService = nil
            self.intradayOpportunity = nil
            self.holdingCenter = nil
            self.singleStockAnalyzer = nil
            self.top5Analyzer = nil
            self.radarService = nil
            self.arenaService = nil
            self.jointOrchestrator = nil
            self.tradeLedger = nil
            self.stockLookup = nil
            self.watchlistCenter = nil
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

    private func makeWatchlistItem(from e: UnifiedStockEntity, note: String) -> WatchlistItem {
        let sl = (e.price * 0.94 * 100).rounded() / 100
        let tp = (e.price * 1.12 * 100).rounded() / 100
        let ev = PreBuyEvaluation(
            stateCode: e.isFormalPick ? .C : .A,
            stateLabel: e.isFormalPick ? PreBuyStateCode.C.label : PreBuyStateCode.A.label,
            conclusion: note,
            opPrice: String(format: "%.2f", e.price),
            reason: e.strategySignals.isEmpty ? note : e.strategySignals.joined(separator: "、"),
            triggerCond: e.isFormalPick ? "满足正式精选条件" : e.notFormalReason,
            reverseCond: "跌破 \(String(format: "%.2f", sl))",
            riskHint: e.riskVetoReason.isEmpty ? "注意风控止损" : e.riskVetoReason,
            nextStep: e.isFormalPick ? "可手动启动AI研究" : "等待条件确认",
            entryZone: String(format: "%.2f ~ %.2f", e.price * 0.98, e.price * 1.01),
            breakoutPrice: e.price,
            pullbackPrice: (e.price * 0.98 * 100).rounded() / 100,
            stopLoss: sl,
            takeProfit: tp,
            qty: 100,
            posPct: 10.0,
            maxLoss: ((e.price - sl) * 100 * 100).rounded() / 100,
            rewardRisk: 2.0,
            noBuyReason: e.notFormalReason,
            invalidCond: String(format: "跌破 %.2f", sl)
        )
        return WatchlistItem(
            code: e.code, name: e.name, score: e.quantScore, price: e.price,
            evaluation: ev, reasons: e.strategySignals.joined(separator: "、")
        )
    }

    private func restoreUnifiedPoolFromDB(_ db: MimiDatabase) {
        let (td, entities) = UnifiedStockDataCenter.loadLatest(db: db)
        guard !entities.isEmpty else { return }
        unifiedTradeDate = td
        unifiedEntities = entities
        l5Traces = UnifiedStockDataCenter.traceL5Stocks(entities: entities)
        let formalEntities = entities.filter { $0.isFormalPick }
        formalPicks = formalEntities.map { makeWatchlistItem(from: $0, note: "正式精选（\(td)）") }
        let backupEntities = entities.filter { $0.poolStates.contains(.backupWatch) }
        backupPicks = backupEntities.map { makeWatchlistItem(from: $0, note: $0.notFormalReason) }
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
        unifiedEntities = outcome.unifiedEntities
        l5Traces = outcome.l5Traces
        unifiedTradeDate = outcome.tradeDate

        // 首页与 AI 选股统一从同一份 UnifiedStockEntity 读取正式精选与候补观察
        let wlByCode = Dictionary(outcome.watchlist.map { ($0.code, $0) }, uniquingKeysWith: { first, _ in first })
        let formalEntities = outcome.unifiedEntities.filter { $0.isFormalPick }
        formalPicks = formalEntities.map { wlByCode[$0.code] ?? makeWatchlistItem(from: $0, note: "正式精选 · 手动点击可启动AI研究") }
        let backupEntities = outcome.unifiedEntities.filter { $0.poolStates.contains(.backupWatch) }
        backupPicks = backupEntities.map { wlByCode[$0.code] ?? makeWatchlistItem(from: $0, note: $0.notFormalReason) }
        screeningDiagnostics = outcome.diagnostics
        coverageReport = outcome.coverageReport
        strategyHitsByCode = outcome.strategyHitsByCode
        experimentalScores = outcome.experimentalScores
        potentialPool = outcome.potentialPool
        safeBuyAssessments = outcome.safeBuyAssessments
        funnelSummary = outcome.funnelSummary
        marketEnvV2 = outcome.marketEnvV2
        stockV2Metrics = outcome.stockV2Metrics
        sentimentDetail = outcome.sentimentDetail
        industryHeat = outcome.industryHeat
        conceptHeat = outcome.conceptHeat
        if let db {
            strategyPerfStats = SixStrategyEngine.performanceStats(db: db)
        }
        marketEnvReport = MarketEnvironmentService.evaluate(
            indices: automation?.indices ?? [],
            regime: outcome.regime,
            hotSectors: outcome.hotSectors
        )

        // 阶段一：为所有候选生成完整智能交易计划（严格 2% 风险 / 100 股整数倍）
        let cash = paperSummary?.cash ?? 10000.0
        let totalEq = paperSummary?.total ?? 10000.0
        var newPlans: [String: SmartTradePlan] = [:]
        for c in outcome.candidates {
            newPlans[c.code] = SmartTradePlanBuilder.build(
                candidate: c,
                aiAnalysis: stockAIResults[c.code],
                availCash: cash,
                totalEquity: totalEq,
                marketAllow: outcome.regime.allowTrade,
                isDataFresh: outcome.dataType == "realtime" || !outcome.candidates.isEmpty,
                dataTime: outcome.tradeDate,
                dataStatus: outcome.dataType == "realtime" ? "实时" : "收盘/延迟"
            )
        }
        smartTradePlans = newPlans

        watchlistMessage = outcome.watchlistMessage.isEmpty ? outcome.error : outcome.watchlistMessage
        if outcome.error.isEmpty {
            screenerStatusText = "扫描 \(outcome.scannedCount) 只 · 初筛 \(outcome.stage1Count) 只 · 正式精选 \(formalPicks.count) 只 · \(outcome.source)"
            let saved = signalTracker.saveDailySignals(candidates: outcome.candidates, dataSource: outcome.source, dataTime: outcome.tradeDate)
            screenProgressText = "量化完成（新增信号 \(saved) 条 · 未自动调用大模型）"
            signalHistory = signalTracker.queryHistory()

            // Top5 改为纯自动量化筛选；取消自动调用大模型（由用户手动选择股票和模型后启动）
            let top5Entities = outcome.unifiedEntities.filter { $0.isTop5 }
            top5Reports = []
            top5BudgetPaused = false
            top5StatusMessage = top5Entities.isEmpty
                ? "Top5 量化观察池为空（不强行凑数）"
                : "Top5 已由量化引擎自动筛选（\(top5Entities.count) 只 · 未自动调用AI，可手动选股启动研究）"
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
            holdingSmartReports = userHoldings.map { h in
                if let qEntry = latestHoldingQuotes[h.code] {
                    let q = qEntry.quote
                    let isSusp = q.volume <= 0
                    return HoldingSmartManager.evaluate(
                        holding: h,
                        currentPrice: q.price,
                        currentDate: todayString,
                        prevClose: q.prevClose,
                        isDataNormal: q.price > 0,
                        isSuspended: isSusp,
                        dataSource: qEntry.source,
                        updatedAt: qEntry.updatedAt,
                        dataStatus: qEntry.statusLabel
                    )
                } else {
                    return HoldingSmartManager.evaluate(
                        holding: h,
                        currentPrice: 0.0,
                        currentDate: todayString,
                        prevClose: nil,
                        isDataNormal: false,
                        isSuspended: false,
                        dataSource: "未连接",
                        updatedAt: "--",
                        dataStatus: "待刷新"
                    )
                }
            }
        }
        rebuildHoldingCenterState()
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

    func setHoldingAccountTab(_ tab: String) {
        let normalized = (tab == "paper") ? "paper" : "live"
        selectedHoldingAccountTab = normalized
        try? db?.setKV("selected_holding_account_tab", value: normalized)
        rebuildHoldingCenterState()
    }

    func saveLiveCapital(initialCapital: Double?, availableCash: Double?) {
        guard let positionAdvisor else { return }
        positionAdvisor.saveLiveCapitalConfig(initialCapital: initialCapital, availableCash: availableCash)
        liveActionMessage = "实盘资金配置已更新"
        refreshBatchCState()
    }

    func addUserHolding(
        code: String, name: String, price: Double, qty: Int,
        buyDate: String? = nil, buyTime: String = "09:30:00",
        fees: Double = 0.0, notes: String = ""
    ) {
        guard let positionAdvisor else { return }
        let res = positionAdvisor.addHolding(
            code: code, name: name, buyPrice: price, qty: qty,
            buyDate: buyDate ?? todayString, buyTime: buyTime,
            fees: fees, notes: notes
        )
        liveActionMessage = res.message
        refreshBatchCState()
        refreshLocalDiagnostics()
    }

    func updateLiveHolding(
        holdingId: Int64, name: String, buyPrice: Double, qty: Int,
        buyDate: String, buyTime: String, fees: Double,
        stopLoss: Double, takeProfit1: Double, takeProfit2: Double, notes: String
    ) {
        guard let positionAdvisor else { return }
        let res = positionAdvisor.updateHolding(
            id: holdingId, name: name, buyPrice: buyPrice, qty: qty,
            buyDate: buyDate, buyTime: buyTime, fees: fees,
            stopLoss: stopLoss, takeProfit1: takeProfit1, takeProfit2: takeProfit2, notes: notes
        )
        liveActionMessage = res.message
        refreshBatchCState()
    }

    func deleteLiveHolding(holdingId: Int64) {
        guard let positionAdvisor else { return }
        let target = userHoldings.first(where: { $0.id == holdingId })
        let res = positionAdvisor.deleteHolding(id: holdingId)
        if res.ok {
            lastDeletedHolding = target
        }
        liveActionMessage = res.message
        refreshBatchCState()
    }

    func restoreLiveHolding(holdingId: Int64) {
        guard let positionAdvisor else { return }
        let res = positionAdvisor.restoreHolding(id: holdingId)
        if res.ok && lastDeletedHolding?.id == holdingId {
            lastDeletedHolding = nil
        }
        liveActionMessage = res.message
        refreshBatchCState()
    }

    func recordHoldingAction(
        holdingId: Int64, actionType: String, price: Double, qty: Int,
        tradeDate: String? = nil, tradeTime: String = "09:30:00",
        fees: Double = 0.0, reason: String = ""
    ) {
        guard let positionAdvisor else { return }
        let res = positionAdvisor.recordAction(
            holdingId: holdingId, actionType: actionType, price: price, qty: qty,
            tradeDate: tradeDate ?? todayString, tradeTime: tradeTime,
            fees: fees, reason: reason
        )
        liveActionMessage = res.message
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
            hasTodayReview = reviewService.hasReview(for: todayString)
        }
        if let paperSummary {
            evalReport = StrategyEvaluator.evaluate(signals: signalHistory, paperSummary: paperSummary)
        }
        combatEvalReport = CombatEvaluator.evaluate(signals: signalHistory)
        selfEvalReport = ModelSelfEvaluator.evaluate(signals: signalHistory, db: db)
        if let db {
            experimentalStrategies = ModelSelfEvaluator.listExperiments(db: db)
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
        dailyReviewMarkdown = reviewService.generate(regime: lastRegime)
        refreshBatchCState()
        refreshBatchDState()
        refreshLocalDiagnostics()
    }

    func generateDailyReviewWithAutoDeepSeek() async {
        guard let reviewService, let ds = deepSeek else { return }
        let md = reviewService.generate(regime: lastRegime)
        dailyReviewMarkdown = md
        let res = await reviewService.autoSummarizeWithDeepSeekIfNeeded(tradeDate: todayString, markdown: md, deepSeek: ds)
        if !res.text.isEmpty {
            dailyReviewAI = res.text
        }
        refreshBatchDState()
        refreshDeepSeekState()
    }

    // MARK: - 阶段五：智能价格提醒
    func refreshAlertsState() {
        guard let alertService else { return }
        alertRules = alertService.listRules()
        alertHistory = alertService.listHistory()
        Task {
            alertPermissionStatus = await alertService.permissionStatus()
        }
    }

    func requestNotificationPermission() async {
        guard let alertService else { return }
        _ = await alertService.requestPermission()
        alertPermissionStatus = await alertService.permissionStatus()
    }

    func addPriceAlert(code: String, name: String, type: SmartAlertType, targetPrice: Double, note: String = "") {
        guard let alertService else { return }
        let res = alertService.addRule(code: code, name: name, alertType: type, targetPrice: targetPrice, conditionNote: note)
        alertStatusMessage = res.message
        refreshAlertsState()
    }

    func togglePauseAlert(id: Int64) {
        alertService?.togglePause(id: id)
        refreshAlertsState()
    }

    func deleteAlert(id: Int64) {
        alertService?.deleteRule(id: id)
        refreshAlertsState()
    }

    // MARK: - 阶段六：独立参数实验（样本外验证，绝不修改正式算法）
    func runOutOfSampleExperiment(name: String, minScore: Double, stopLossPct: Double, takeProfitRR: Double, maxHoldDays: Int) async {
        guard let repo, let db else { return }
        isRunningExperiment = true
        defer { isRunningExperiment = false }

        let sampleCodes = [("000001", "平安银行"), ("600519", "贵州茅台"), ("300750", "宁德时代"), ("600036", "招商银行"), ("002594", "比亚迪")]
        var universe: [StockInput] = []
        for (c, n) in sampleCodes {
            let (bars, _, _) = await repo.getHist(code: c, days: 250)
            if bars.count >= 45 {
                universe.append(StockInput(code: c, name: n, bars: bars))
            }
        }
        _ = ModelSelfEvaluator.runOutOfSampleExperiment(
            db: db, universe: universe, name: name,
            minScore: minScore, stopLossPct: stopLossPct,
            takeProfitRR: takeProfitRR, maxHoldDays: maxHoldDays
        )
        experimentalStrategies = ModelSelfEvaluator.listExperiments(db: db)
    }

    // MARK: - 盘中机会前台定时扫描（锁屏后台受 iOS 系统限制，不承诺后台每30秒持续扫描）
    func onForegroundResumed() {
        rescheduleIntradayTimer()
        let now = Date()
        let isColdStart = (lastDualRefreshDate == nil)
        let isTrading = MarketRules.marketStatus(date: now, isTradingDay: repo?.isTradingDay() ?? true).canTradeLive
        let elapsed = lastDualRefreshDate.map { now.timeIntervalSince($0) } ?? 99999
        if isColdStart || (isTrading && elapsed >= 1800) {
            Task { await runDualStrategyRefresh(force: false) }
        }
    }

    func reloadLowLurkAndTHSFromDB() {
        guard let db else { return }
        let all = LowLurkEngine.loadPool(db: db, includeArchived: true)
        lowLurkItems = all.filter { $0.status == "active" }
        lowLurkArchivedItems = all.filter { $0.status == "archived" }
        if let rows = try? db.query("SELECT DISTINCT code FROM dual_strategy_hits") {
            dualStrategyHitCodes = Set(rows.compactMap { $0["code"] as? String })
        }
    }

    func lowLurkHistory(code: String) -> [LowLurkHistoryEntry] {
        guard let db else { return [] }
        return LowLurkEngine.loadHistory(db: db, code: code)
    }

    func archiveLowLurkStock(code: String, reason: String) {
        guard let db else { return }
        LowLurkEngine.archiveStock(db: db, code: code, reason: reason)
        reloadLowLurkAndTHSFromDB()
    }

    func restoreLowLurkStock(code: String) {
        guard let db else { return }
        LowLurkEngine.restoreStock(db: db, code: code)
        reloadLowLurkAndTHSFromDB()
    }

    /// 双策略启动/回前台自动刷新：仅行情获取与量化扫描，绝不自动调用大模型
    func runDualStrategyRefresh(force: Bool) async {
        guard !isRunningDualScan, let db, let repo else { return }
        isRunningDualScan = true
        lowLurkStatusText = "正在刷新全市场低位潜伏与同花顺异动扫描..."
        defer { isRunningDualScan = false }

        let isTD = repo.isTradingDay()
        let td = repo.lastCompletedTradingDay()
        let spotRes = await repo.provider.spotAll(maxPages: 55, pageSize: 100, isTradingDay: isTD)
        guard spotRes.ok, !spotRes.items.isEmpty else {
            reloadLowLurkAndTHSFromDB()
            lowLurkStatusText = "刷新失败：已保留上次有效潜伏池数据（标注过期）"
            return
        }

        lastDualRefreshDate = Date()
        let existingPool = Dictionary(LowLurkEngine.loadPool(db: db, includeArchived: true).map { ($0.code, $0) }, uniquingKeysWith: { first, _ in first })
        let secRankMap = Dictionary(hotSectors.map { ($0.name, $0.rank) }, uniquingKeysWith: { first, _ in first })
        let secPctMap = Dictionary(hotSectors.map { ($0.name, $0.pctChg) }, uniquingKeysWith: { first, _ in first })
        var industryMap: [String: String] = [:]
        if let rows = try? db.query("SELECT code, industry FROM stock_industry") {
            for r in rows {
                if let c = r["code"] as? String, let ind = r["industry"] as? String {
                    industryMap[MarketRules.normalizeCode(c)] = ind
                }
            }
        }

        // 1. 先更新已在潜伏观察池中的全部股票，再从低价/低涨幅初选一批候选扫描新发现（控制请求量防止超时）
        var targetCodes = Set(existingPool.keys)
        let preCands = spotRes.items.filter { q in
            let c = MarketRules.normalizeCode(q.code)
            let b = MarketRules.boardOf(code: c)
            return b != .bj && !MarketRules.isST(name: q.name) && q.price >= 3.0 && q.price <= 25.0 && abs(q.pctChg) <= 6.0 && q.amount >= 5.0e7
        }.prefix(25)
        for q in preCands { targetCodes.insert(MarketRules.normalizeCode(q.code)) }

        let quoteMap = Dictionary(spotRes.items.map { (MarketRules.normalizeCode($0.code), $0) }, uniquingKeysWith: { _, latest in latest })
        let acctEq = paperLedgerOutcome?.dashboard.totalAssets ?? 100_000.0
        let acctCash = paperLedgerOutcome?.dashboard.availableCash ?? 100_000.0

        var updatedItems: [LowLurkItem] = []
        var newFoundCount = 0
        var warnCount = 0

        for code in targetCodes.sorted() {
            var bars = (await repo.getHist(code: code, days: 250)).0
            let q = quoteMap[code]
            if let q, q.price > 0, let lastD = bars.last?.date, lastD < todayString {
                bars.append(DailyBar(date: todayString, open: q.open, high: q.high, low: q.low, close: q.price, volume: q.volume, amount: q.amount, turnover: q.turnover, pctChg: q.pctChg))
            }
            let sec = industryMap[code] ?? ""
            let ex = existingPool[code]
            if let evaluated = LowLurkEngine.evaluate(
                code: code,
                name: q?.name ?? ex?.name ?? code,
                bars: bars,
                sectorRank: secRankMap[sec],
                sectorPct: secPctMap[sec],
                hasFundFlowData: false,
                hasCatalystData: false,
                existing: ex,
                totalEquity: acctEq,
                availCash: acctCash,
                dataSource: spotRes.source,
                dataUpdatedAt: spotRes.fetchedAt
            ) {
                updatedItems.append(evaluated)
                if ex == nil { newFoundCount += 1 }
                if evaluated.stage == .launchWarning || evaluated.stage == .launchConfirmed { warnCount += 1 }
            }
        }

        LowLurkEngine.upsertPoolAndHistory(db: db, items: updatedItems, tradeDate: td)
        let activeItems = LowLurkEngine.loadPool(db: db, includeArchived: false)
        let activeByCode = Dictionary(activeItems.map { ($0.code, $0) }, uniquingKeysWith: { first, _ in first })

        // 2. 同花顺主力异动全市场扫描（严格 7 项条件；未接入 THS 专有字段时如实标明）
        let thsRes = THSMomentumStrategyEngine.scan(
            tradeDate: td,
            quotes: spotRes.items,
            thsIndicatorsByCode: [:],
            sectorByCode: industryMap,
            hotRankMap: secRankMap,
            lowLurkCodes: Set(activeByCode.keys),
            dataSource: spotRes.source
        )
        THSMomentumStrategyEngine.saveSnapshots(db: db, result: thsRes, lurkItemsByCode: activeByCode)
        thsMomentumResult = thsRes
        reloadLowLurkAndTHSFromDB()

        lowLurkStatusText = "最近刷新：\(spotRes.fetchedAt) · \(spotRes.source) · 有效池 \(lowLurkItems.count) 只"
        dualRefreshSummaryText = "扫描 \(spotRes.items.count) 只 · 潜伏新增 \(newFoundCount) 只 · 预警/确认 \(warnCount) 只 · THS基础初筛 \(thsRes.basicMatchedCount) 只"
    }

    func onBackgroundEntered() {
        intradayTimer?.invalidate()
        intradayTimer = nil
    }

    private func rescheduleIntradayTimer() {
        intradayTimer?.invalidate()
        intradayTimer = nil
        guard intradayAutoScanEnabled else { return }
        intradayTimer = Timer.scheduledTimer(withTimeInterval: intradayScanIntervalSeconds, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.runIntradayOpportunityScan()
            }
        }
    }

    func runIntradayOpportunityScan() async {
        guard let intradayOpportunity, !isScanningIntradayOpportunity else { return }
        isScanningIntradayOpportunity = true
        defer {
            isScanningIntradayOpportunity = false
            refreshAlertsState()
            refreshLocalDiagnostics()
        }
        let cash = paperSummary?.cash ?? 10000.0
        let totalEq = paperSummary?.total ?? 10000.0
        intradayOpportunityResult = await intradayOpportunity.scanIntraday(
            simTest: intradaySimTest,
            availCash: cash,
            totalEquity: totalEq
        )
    }

    // MARK: - 持仓不复权实时现价刷新
    func refreshHoldingQuotes(forceRefresh: Bool = false) async {
        guard let repo else { return }
        let paperCodes = paperLedgerOutcome?.positions.map(\.code) ?? paperPositions.map(\.code)
        let codes = Array(Set(userHoldings.map(\.code) + paperCodes))
        guard !codes.isEmpty else {
            holdingQuoteStatusText = "暂无持仓需要刷新"
            return
        }
        isRefreshingHoldings = true
        defer { isRefreshingHoldings = false }

        let res = await repo.spotQuotes(codes: codes, ttl: 15, forceRefresh: forceRefresh)
        if !res.quotes.isEmpty {
            for (c, q) in res.quotes {
                latestHoldingQuotes[c] = (q, res.source, res.updatedAt, res.statusLabel)
            }
            holdingQuoteStatusText = "来源：\(res.source)（\(res.statusLabel)）· 更新：\(res.updatedAt)"
        } else {
            // 数据源失败时严禁静默伪装旧价格为实时，清空失效状态并提示错误
            for c in codes {
                if let old = latestHoldingQuotes[c] {
                    latestHoldingQuotes[c] = (old.quote, old.source, old.updatedAt, "缓存/源异常")
                }
            }
            holdingQuoteStatusText = "行情获取失败（\(res.error)）· 未更新现价"
        }
        // 同步拉取持仓K线用于健康评分与详情图
        for c in codes {
            let (bars, _, _) = await repo.getHist(code: c, days: 60, adjust: "qfq")
            if !bars.isEmpty {
                holdingKlines[c] = bars
            }
        }
        refreshBatchCState()
        refreshTradeLedgers()
    }

    func rebuildHoldingCenterState() {
        guard let holdingCenter else { return }
        var paperItems: [UnifiedHoldingItem] = []
        var liveItems: [UnifiedHoldingItem] = []

        // 唯一模拟账户数据源：paperLedgerOutcome（与模拟交易页面完全一致）
        let unifiedPaperPositions = paperLedgerOutcome?.positions ?? []
        for (idx, p) in unifiedPaperPositions.enumerated() {
            let qEntry = latestHoldingQuotes[p.code]
            let fallbackQuote: SpotQuote? = qEntry?.quote ?? (p.lastPrice > 0 ? SpotQuote(
                code: p.code, name: p.name, price: p.lastPrice, pctChg: p.todayChangePct, change: 0,
                volume: 0, amount: 0, high: p.lastPrice, low: p.lastPrice, open: p.lastPrice, prevClose: p.lastPrice,
                volumeRatio: nil, turnover: nil, pe: nil, pb: nil, totalMv: nil, floatMv: nil
            ) : nil)
            paperItems.append(holdingCenter.evaluateUnifiedPosition(
                holdingId: Int64(idx + 1), sourceKind: "paper",
                code: p.code, name: p.name, qty: p.qty, availQty: p.availQty, frozenQty: max(0, p.qty - p.availQty),
                costPrice: p.costPrice, fees: 0.0, stopLoss: p.stopLoss,
                takeProfit1: p.takeProfit,
                takeProfit2: p.takeProfit > 0 ? MarketRules.roundPrice(p.takeProfit * 1.05) : 0.0,
                buyDate: p.buyDate, buyTime: "09:30:00",
                buyReason: p.buyReason.isEmpty ? "模拟账户持仓" : p.buyReason,
                quote: fallbackQuote, bars: holdingKlines[p.code] ?? [], sectorRank: nil,
                currentDate: todayString,
                dataSource: qEntry?.source ?? "账本重算", updatedAt: qEntry?.updatedAt ?? todayString, dataStatus: qEntry?.statusLabel ?? "已同步"
            ))
        }

        for h in userHoldings where h.accountType == "live" && h.status == "open" {
            let qEntry = latestHoldingQuotes[h.code]
            let avail = positionAdvisor?.calcLiveSellableQty(holding: h, currentDate: todayString)
                ?? ((h.buyDate == todayString) ? 0 : h.qty)
            liveItems.append(holdingCenter.evaluateUnifiedPosition(
                holdingId: h.id, sourceKind: "live",
                code: h.code, name: h.name, qty: h.qty, availQty: avail, frozenQty: max(0, h.qty - avail),
                costPrice: h.costPrice, fees: h.fees, stopLoss: h.stopLoss, takeProfit1: h.takeProfit1, takeProfit2: h.takeProfit2,
                buyDate: h.buyDate, buyTime: h.buyTime, buyReason: h.notes,
                quote: qEntry?.quote, bars: holdingKlines[h.code] ?? [], sectorRank: nil,
                currentDate: todayString,
                dataSource: qEntry?.source ?? "未连接", updatedAt: qEntry?.updatedAt ?? "--", dataStatus: qEntry?.statusLabel ?? "待刷新"
            ))
        }

        paperUnifiedHoldings = holdingCenter.rank(items: paperItems, by: holdingRankMode)
        liveUnifiedHoldings = holdingCenter.rank(items: liveItems, by: holdingRankMode)
        unifiedHoldings = (selectedHoldingAccountTab == "paper") ? paperUnifiedHoldings : liveUnifiedHoldings

        let capCfg: (initialCapital: Double?, availableCash: Double?) = positionAdvisor?.getLiveCapitalConfig() ?? (nil, nil)
        liveInitialCapital = capCfg.initialCapital
        liveAvailableCash = capCfg.availableCash
        let liveRealized = userActions.compactMap(\.realizedPnl).reduce(0.0, +)

        let pSrc = paperItems.first?.dataSource ?? "账本重算"
        let pUpd = paperItems.first?.updatedAt ?? todayString
        let pSt = paperItems.first?.dataStatus ?? "已同步"
        if let dash = paperLedgerOutcome?.dashboard {
            let syncedSummary = PaperAccountSummary(
                initialCapital: dash.initialCapital,
                cash: dash.availableCash,
                frozen: 0.0,
                marketValue: dash.marketValue,
                total: dash.totalAssets,
                floatingPnl: dash.unrealizedPnl,
                realizedPnl: dash.realizedPnl,
                cumReturnPct: dash.totalReturnPct,
                drawdownPct: dash.maxDrawdownPct,
                maxDrawdownPct: dash.maxDrawdownPct,
                positionCount: paperItems.count,
                tradeCount: dash.tradeCount,
                winRatePct: dash.winRatePct,
                profitFactor: dash.profitFactor
            )
            paperAccountOverview = holdingCenter.buildOverview(
                accountType: "paper",
                paperSummary: syncedSummary,
                todayPnlOverride: dash.todayPnl,
                items: paperItems,
                dataSource: pSrc, updatedAt: pUpd, dataStatus: pSt
            )
        } else {
            paperAccountOverview = holdingCenter.buildOverview(
                accountType: "paper",
                paperSummary: paperSummary, items: paperItems,
                dataSource: pSrc, updatedAt: pUpd, dataStatus: pSt
            )
        }

        let lSrc = liveItems.first?.dataSource ?? "未连接"
        let lUpd = liveItems.first?.updatedAt ?? "--"
        let lSt = liveItems.first?.dataStatus ?? "待刷新"
        liveAccountOverview = holdingCenter.buildOverview(
            accountType: "live",
            paperSummary: nil,
            liveInitialCapital: liveInitialCapital,
            liveAvailableCash: liveAvailableCash,
            liveRealizedPnl: liveRealized,
            todayPnlOverride: (liveLedgerOutcome?.records.isEmpty == false) ? liveLedgerOutcome?.dashboard.todayPnl : nil,
            items: liveItems,
            dataSource: lSrc, updatedAt: lUpd, dataStatus: lSt
        )

        holdingAccountOverview = (selectedHoldingAccountTab == "paper") ? paperAccountOverview : liveAccountOverview
        holdingTradeReview = holdingCenter.buildTradeReview(paperTrades: paperTrades, items: paperItems, signals: signalHistory)
        liveDiagnosisHistory = holdingCenter.listDiagnosisHistory(accountType: "live")
        paperDiagnosisHistory = holdingCenter.listDiagnosisHistory(accountType: "paper")
        holdingDiagnosisHistory = (selectedHoldingAccountTab == "paper") ? paperDiagnosisHistory : liveDiagnosisHistory
        deletedLiveHoldings = positionAdvisor?.listDeletedHoldings() ?? []
    }

    func saveUnifiedDiagnosis(_ item: UnifiedHoldingItem, modelName: String) {
        guard let holdingCenter else { return }
        let acct = (item.sourceKind == "paper") ? "paper" : "live"
        let rec = HoldingDiagnosisRecord(
            id: 0, holdingId: item.holdingId, code: item.code, name: item.name,
            tag: item.diagnosisTag, healthScore: item.health.totalScore,
            reason: item.diagnosisReason, riskFactors: item.riskWarnings.joined(separator: "；"),
            refPrice: item.currentPrice, modelName: modelName, analyzedAt: MimiDatabase.nowString(),
            accountType: acct
        )
        holdingCenter.saveDiagnosisRecord(rec)
        liveDiagnosisHistory = holdingCenter.listDiagnosisHistory(accountType: "live")
        paperDiagnosisHistory = holdingCenter.listDiagnosisHistory(accountType: "paper")
        holdingDiagnosisHistory = (selectedHoldingAccountTab == "paper") ? paperDiagnosisHistory : liveDiagnosisHistory
    }

    // MARK: - DeepSeek API 管理、按需分析与费用统计
    func refreshDeepSeekState() {
        guard let ds = deepSeek else { return }
        deepSeekConfigured = ds.hasAPIKey()
        deepSeekMaskedKey = ds.maskedAPIKey()
        deepSeekConfig = ds.loadConfig()
        deepSeekUsage = ds.loadTodayUsage()
        refreshMultiAIState()
    }

    // MARK: - 三大模型统一管理（GPT / Gemini / DeepSeek）
    func refreshMultiAIState() {
        guard let aiManager else { return }
        multiAIConfig = aiManager.loadConfig()
        multiAIStatuses = AIModelKind.allCases.map { aiManager.providerStatus(for: $0) }
        providerMetricsSummary = aiManager.metricsSummary()
    }

    func runTop5JointResearch(candidates: [SelectedCandidate]? = nil, outcome: FullScreenOutcome? = nil, forceRefresh: Bool = false) async {
        guard let jointOrchestrator else { return }
        let topList: [SelectedCandidate]
        if let candidates {
            topList = Array(candidates.prefix(5))
        } else {
            // 从 watchlist 构造或使用已有 smartTradePlans
            return
        }
        guard !topList.isEmpty else { return }
        isRunningJointResearch = true
        defer {
            isRunningJointResearch = false
            refreshMultiAIState()
        }
        let envLabel = outcome?.marketEnvV2?.regimeLabel ?? (marketEnvV2?.regimeLabel ?? "未知")
        let dataSrc = outcome?.source ?? "行情快照"
        let dataTs = outcome?.coverageReport?.updatedAt ?? todayString
        for c in topList {
            let m = stockV2Metrics[c.code]
            let plan = smartTradePlans[c.code]
            let ctx = JointResearchStockContext(
                code: c.code,
                name: c.name,
                tradeDate: c.tradeDate,
                price: c.close,
                pctChg: c.pctChg,
                amount: c.amount,
                sector: c.sector,
                quantScore: c.scoreDetail.score,
                quantConclusion: c.scoreDetail.score >= 80.0 ? "正式精选候选" : (c.scoreDetail.noBuyReason.isEmpty ? "重点观察" : c.scoreDetail.noBuyReason),
                marketEnv: envLabel,
                maStructure: String(format: "MA5 %.2f / MA10 %.2f / MA20 %.2f / MA60 %.2f", m?.ma5 ?? 0, m?.ma10 ?? 0, m?.ma20 ?? 0, m?.ma60 ?? 0),
                volRatio: String(format: "%.2f", m?.volumeRatio ?? 1.0),
                turnover: m?.turnover.map { String(format: "%.2f%%", $0) } ?? "--",
                relativeStrength: m?.pct20d.map { String(format: "20日 %+.2f%%", $0) } ?? "--",
                entryLow: plan?.entryLow ?? c.tradePlan.entryLow,
                entryHigh: plan?.entryHigh ?? c.tradePlan.entryHigh,
                pullbackPrice: plan?.entryLow ?? c.tradePlan.entryLow,
                breakoutPrice: plan?.breakoutPrice ?? c.tradePlan.entryHigh,
                stopLoss: plan?.stopLoss ?? c.tradePlan.stopLoss,
                takeProfit1: plan?.takeProfit1 ?? c.tradePlan.takeProfit,
                takeProfit2: plan?.takeProfit2 ?? (c.close + max(0.01, c.close - c.tradePlan.stopLoss) * 3.0),
                rewardRisk: plan?.rewardRisk ?? c.tradePlan.rewardRisk,
                suggestedQty: plan?.suggestedQty ?? c.tradePlan.suggestedQty,
                invalidCondition: String(format: "跌破 %.2f", plan?.stopLoss ?? c.tradePlan.stopLoss),
                dataSource: dataSrc,
                dataTimestamp: dataTs
            )
            let rep = await jointOrchestrator.researchStock(context: ctx, forceRefresh: forceRefresh)
            jointReports[c.code] = rep
        }
    }

    func rerunJointResearch(for item: WatchlistItem, forceRefresh: Bool = true) async {
        guard let jointOrchestrator else { return }
        isRunningJointResearch = true
        defer {
            isRunningJointResearch = false
            refreshMultiAIState()
        }
        let m = stockV2Metrics[item.code]
        let plan = smartTradePlans[item.code]
        let ev = item.evaluation
        let sl = plan?.stopLoss ?? ev.stopLoss
        let tp1 = plan?.takeProfit1 ?? ev.takeProfit
        let tp2 = plan?.takeProfit2 ?? (item.price + max(0.01, item.price - sl) * 3.0)
        let ctx = JointResearchStockContext(
            code: item.code,
            name: item.name,
            tradeDate: todayString,
            price: item.price,
            pctChg: m?.pctChg ?? 0.0,
            amount: m?.amount ?? 0,
            sector: m?.sector ?? "",
            quantScore: item.score,
            quantConclusion: item.score >= 80.0 ? "正式精选候选" : "重点观察",
            marketEnv: marketEnvV2?.regimeLabel ?? "未知",
            maStructure: String(format: "MA5 %.2f / MA10 %.2f / MA20 %.2f / MA60 %.2f", m?.ma5 ?? 0, m?.ma10 ?? 0, m?.ma20 ?? 0, m?.ma60 ?? 0),
            volRatio: String(format: "%.2f", m?.volumeRatio ?? 1.0),
            turnover: m?.turnover.map { String(format: "%.2f%%", $0) } ?? "--",
            relativeStrength: m?.pct20d.map { String(format: "20日 %+.2f%%", $0) } ?? "--",
            entryLow: plan?.entryLow ?? ev.pullbackPrice,
            entryHigh: plan?.entryHigh ?? ev.breakoutPrice,
            pullbackPrice: ev.pullbackPrice,
            breakoutPrice: plan?.breakoutPrice ?? ev.breakoutPrice,
            stopLoss: sl,
            takeProfit1: tp1,
            takeProfit2: tp2,
            rewardRisk: plan?.rewardRisk ?? ev.rewardRisk,
            suggestedQty: plan?.suggestedQty ?? ev.qty,
            invalidCondition: ev.invalidCond.isEmpty ? String(format: "跌破 %.2f", sl) : ev.invalidCond,
            dataSource: coverageReport?.dataSource ?? "行情快照",
            dataTimestamp: coverageReport?.updatedAt ?? todayString
        )
        let rep = await jointOrchestrator.researchStock(context: ctx, forceRefresh: forceRefresh)
        jointReports[item.code] = rep
    }

    func availableAIModels() -> [(kind: AIModelKind, available: Bool, reason: String)] {
        guard let aiManager else {
            return AIModelKind.allCases.map { ($0, false, "AI 管理器未初始化") }
        }
        let cfg = aiManager.loadConfig()
        return AIModelKind.allCases.map { kind in
            if !cfg.isEnabled(kind) {
                return (kind, false, "未启用（不可用）")
            }
            if aiManager.loadAPIKey(for: kind) == nil {
                return (kind, false, "未配置 API Key（不可用）")
            }
            return (kind, true, cfg.modelId(for: kind))
        }
    }

    func runManualJointResearch(
        code rawCode: String,
        name: String,
        topic: String = "全面联合投研",
        selectedModels: [AIModelKind],
        forceRefresh: Bool = true
    ) async -> JointResearchReport? {
        guard let jointOrchestrator else { return nil }
        let code = MarketRules.normalizeCode(rawCode)
        isRunningJointResearch = true
        defer {
            isRunningJointResearch = false
            refreshMultiAIState()
            refreshDeepSeekState()
        }

        let entity = unifiedEntities.first { $0.code == code }
        let m = stockV2Metrics[code]
        let plan = smartTradePlans[code]
        // 第一步：获取并整理该股票的真实行情、K线与行业映射（不依赖 top60 缓存）
        var fetchedQuote: SpotQuote? = nil
        var dataSourceLabel = entity?.dataSource ?? "未获取"
        var dataTsLabel = entity?.dataUpdatedAt ?? todayString
        if let repo {
            let qRes = await repo.provider.spotQuotes(codes: [code], isTradingDay: repo.isTradingDay())
            fetchedQuote = qRes.items.first { MarketRules.normalizeCode($0.code) == code } ?? qRes.items.first
            if qRes.ok {
                dataSourceLabel = qRes.source
                dataTsLabel = qRes.fetchedAt
            }
        }
        var histBars: [DailyBar] = []
        if let repo {
            histBars = (await repo.getHist(code: code, days: 120)).0
        }

        // 第二步：量化引擎计算技术指标、趋势、量价、评分和交易计划
        let lastInd = TechnicalIndicators.compute(bars: histBars).last
        var mappedSector = entity?.industryMapping.primaryIndustry ?? m?.sector ?? ""
        if mappedSector.isEmpty || mappedSector == "未接入",
           let db,
           let row = try? db.query("SELECT industry FROM stock_industry WHERE code=? LIMIT 1", params: [.text(code)]).first,
           let ind = row["industry"] as? String {
            mappedSector = ind
        }
        let sectorRank = hotSectors.first(where: { $0.name == mappedSector })?.rank

        let realPrice = fetchedQuote?.price ?? entity?.price ?? m?.close ?? histBars.last?.close ?? 0
        let realPct = fetchedQuote?.pctChg ?? entity?.pctChg ?? m?.pctChg ?? histBars.last?.pctChg ?? 0
        let realAmt = fetchedQuote?.amount ?? entity?.amount ?? m?.amount ?? histBars.last?.amount ?? 0
        let realName = fetchedQuote?.name ?? entity?.name ?? (name.isEmpty ? code : name)

        let freshScoreDetail: StockScoreDetail? = (histBars.count >= 25 ? lastInd : nil).map {
            StockScorer.score(indicatorBar: $0, sectorRank: sectorRank)
        }
        let acctEquity = paperLedgerOutcome?.dashboard.totalAssets ?? paperSummary?.total ?? 10000.0
        let acctCash = paperLedgerOutcome?.dashboard.availableCash ?? paperSummary?.cash ?? 10000.0
        let freshPlan: TradePlan? = lastInd.map {
            TradePlanner.buildPlan(indicatorBar: $0, totalEquity: acctEquity, availCash: acctCash)
        }

        let qScore = freshScoreDetail?.score ?? entity?.quantScore ?? 0
        let maStr: String = {
            if let ind = lastInd {
                return String(format: "MA5 %.2f / MA10 %.2f / MA20 %.2f / MA60 %.2f", ind.ma5 ?? 0, ind.ma10 ?? 0, ind.ma20 ?? 0, ind.ma60 ?? 0)
            }
            if let m {
                return String(format: "MA5 %.2f / MA10 %.2f / MA20 %.2f / MA60 %.2f", m.ma5 ?? 0, m.ma10 ?? 0, m.ma20 ?? 0, m.ma60 ?? 0)
            }
            return "计算条件不足（K线不足25日）"
        }()

        let vrStr: String = (fetchedQuote?.volumeRatio ?? lastInd?.volRatio5 ?? m?.volumeRatio).map { String(format: "%.2f", $0) } ?? "未获取"
        let turnStr: String = (fetchedQuote?.turnover ?? entity?.turnover ?? m?.turnover).map { String(format: "%.2f%%", $0) } ?? "未获取"
        let rsStr: String = (lastInd?.ret20 ?? m?.pct20d).map { String(format: "20日 %+.2f%%", $0) } ?? "计算条件不足"

        let eLow = freshPlan?.entryLow ?? plan?.entryLow ?? realPrice
        let eHigh = freshPlan?.entryHigh ?? plan?.entryHigh ?? realPrice
        let sl = freshPlan?.stopLoss ?? plan?.stopLoss ?? (realPrice > 0 ? (realPrice * 0.94 * 100).rounded() / 100 : 0)
        let tp1 = freshPlan?.takeProfit ?? plan?.takeProfit1 ?? (realPrice > 0 ? (realPrice * 1.12 * 100).rounded() / 100 : 0)
        let tp2 = plan?.takeProfit2 ?? (realPrice > 0 ? (realPrice + max(0.01, realPrice - sl) * 3.0) : 0)
        let rr = freshPlan?.rewardRisk ?? plan?.rewardRisk ?? 2.0
        let qty = freshPlan?.suggestedQty ?? plan?.suggestedQty ?? 100

        let ctx = JointResearchStockContext(
            code: code,
            name: realName,
            tradeDate: entity?.tradeDate ?? todayString,
            price: realPrice,
            pctChg: realPct,
            amount: realAmt,
            sector: mappedSector.isEmpty ? "未映射" : mappedSector,
            quantScore: qScore,
            quantConclusion: freshScoreDetail.map { $0.hasSignal ? "满足量化信号" : ($0.noBuyReason.isEmpty ? "量化观察" : $0.noBuyReason) }
                ?? (entity?.isFormalPick == true ? "正式精选" : (entity?.notFormalReason ?? "手动联合投研")),
            marketEnv: marketEnvV2?.regimeLabel ?? (lastRegime?.advice ?? "大盘环境未评估"),
            maStructure: maStr,
            volRatio: vrStr,
            turnover: turnStr,
            relativeStrength: rsStr,
            entryLow: eLow,
            entryHigh: eHigh,
            pullbackPrice: freshPlan?.pullbackPrice ?? plan?.entryLow ?? realPrice,
            breakoutPrice: freshPlan?.breakoutPrice ?? plan?.breakoutPrice ?? realPrice,
            stopLoss: sl,
            takeProfit1: tp1,
            takeProfit2: tp2,
            rewardRisk: rr,
            suggestedQty: qty,
            invalidCondition: sl > 0 ? String(format: "跌破 %.2f", sl) : "跌破关键支撑",
            announcements: "数据源未接入（未接入公告API，严禁编造）",
            fundFlow: "数据源未接入（未接入实时主力资金流向API，严禁编造）",
            dataSource: dataSourceLabel,
            dataTimestamp: dataTsLabel
        )

        let rep = await jointOrchestrator.researchStock(
            context: ctx,
            selectedModels: selectedModels,
            researchTopic: topic,
            forceRefresh: forceRefresh
        )
        jointReports[code] = rep
        return rep
    }

    func jointResearchHistory(code: String) -> [JointResearchReport] {
        jointOrchestrator?.listHistory(code: code) ?? []
    }

    func refreshWatchlistCenter() {
        watchlistCenterItems = watchlistCenter?.listAll() ?? []
    }

    func addStockToWatchlist(
        code rawCode: String,
        name: String,
        source: String,
        autoCategory: WatchlistCategory? = nil
    ) {
        guard let watchlistCenter else { return }
        let code = MarketRules.normalizeCode(rawCode)
        let ent = unifiedEntities.first { $0.code == code }
        let initialCat: WatchlistCategory
        if let autoCategory {
            initialCat = autoCategory
        } else if let ent {
            if ent.safeBuyCanBuy { initialCat = .safeBuy }
            else if !ent.riskVetoReason.isEmpty { initialCat = .riskWarning }
            else if ent.isPotential { initialCat = .potentialWatch }
            else { initialCat = .otherWatch }
        } else {
            initialCat = .otherWatch
        }
        watchlistCenter.addStock(
            code: code,
            name: name.isEmpty ? (ent?.name ?? code) : name,
            source: source,
            category: initialCat,
            quantScore: ent?.quantScore ?? 0,
            price: ent?.price ?? 0,
            pctChg: ent?.pctChg ?? 0
        )
        refreshWatchlistCenter()
        refreshSingleStockLists()
    }

    func removeStockFromWatchlist(code: String) {
        watchlistCenter?.removeStock(code: code)
        refreshWatchlistCenter()
        refreshSingleStockLists()
    }

    func updateWatchlistCategory(code: String, category: WatchlistCategory) {
        watchlistCenter?.updateCategory(code: code, category: category)
        refreshWatchlistCenter()
    }

    /// 自选股「刷新分类」按钮：只负责行情获取、量化计算和分类，严禁调用任何大模型
    func refreshWatchlistClassification() async {
        guard let watchlistCenter, !isRefreshingWatchlist else { return }
        isRefreshingWatchlist = true
        defer { isRefreshingWatchlist = false }

        let items = watchlistCenter.listAll()
        let nowStr = MimiDatabase.nowString()
        guard !items.isEmpty else {
            watchlistRefreshSummary = WatchlistRefreshSummary(
                refreshedAt: nowStr, dataSource: "本地自选", isDataExpired: false,
                successCount: 0, failCount: 0, changedCount: 0, failReasons: []
            )
            return
        }

        let codes = items.map { $0.code }
        let isTD = repo?.isTradingDay() ?? true
        let qRes: DataResult<SpotQuote>? = await repo?.provider.spotQuotes(codes: codes, isTradingDay: isTD)
        var quoteMap: [String: SpotQuote] = [:]
        if let qRes {
            for q in qRes.items {
                quoteMap[MarketRules.normalizeCode(q.code)] = q
            }
        }
        let sectorRankMap = Dictionary(hotSectors.map { ($0.name, $0.rank) }, uniquingKeysWith: { first, _ in first })
        let sectorPctMap = Dictionary(hotSectors.map { ($0.name, $0.pctChg) }, uniquingKeysWith: { first, _ in first })
        let isExpired = qRes.map { !$0.ok || $0.statusLabel.contains("过期") } ?? true
        let dataSource = qRes?.source ?? "本地缓存"
        let fetchedAt = qRes?.fetchedAt ?? nowStr

        var industryMap: [String: String] = [:]
        if let db, let rows = try? db.query("SELECT code, industry FROM stock_industry") {
            for r in rows {
                if let c = r["code"] as? String, let ind = r["industry"] as? String {
                    industryMap[MarketRules.normalizeCode(c)] = ind
                }
            }
        }

        var successCnt = 0
        var failCnt = 0
        var changedCnt = 0
        var failReasons: [String] = []

        for item in items {
            let q = quoteMap[item.code]
            var bars: [DailyBar] = []
            if let repo {
                let hist = await repo.getHist(code: item.code, days: 120)
                bars = hist.0
            }
            if q == nil && bars.isEmpty {
                failCnt += 1
                failReasons.append("\(item.code) \(item.name)：行情与历史K线均获取失败")
            } else {
                successCnt += 1
            }

            let sec = industryMap[item.code] ?? ""
            let result = WatchlistCenterService.classify(
                code: item.code,
                name: q?.name ?? item.name,
                quote: q,
                bars: bars,
                sectorRank: sectorRankMap[sec],
                sectorPct: sectorPctMap[sec],
                dataSource: dataSource,
                dataUpdatedAt: fetchedAt,
                isDataExpired: isExpired
            )
            let changed = watchlistCenter.applyClassification(
                code: item.code,
                name: q?.name ?? item.name,
                result: result
            )
            if changed { changedCnt += 1 }
        }

        refreshWatchlistCenter()
        refreshSingleStockLists()
        watchlistRefreshSummary = WatchlistRefreshSummary(
            refreshedAt: nowStr,
            dataSource: dataSource,
            isDataExpired: isExpired,
            successCount: successCnt,
            failCount: failCnt,
            changedCount: changedCnt,
            failReasons: failReasons
        )
    }

    func runManualTop5AIResearch(entity: UnifiedStockEntity, selectedModels: [AIModelKind]) async {
        guard !selectedModels.isEmpty else {
            top5StatusMessage = "请先选择至少 1 个可用大模型"
            return
        }
        let rep = await runManualJointResearch(
            code: entity.code,
            name: entity.name,
            topic: "Top5观察股手动AI研究",
            selectedModels: selectedModels,
            forceRefresh: true
        )
        if let rep {
            top5StatusMessage = "\(entity.code) \(entity.name) 手动AI研究完成（\(rep.researchMode)）· 未覆盖量化评分"
        }
    }

    func saveMultiAIKey(_ key: String, for kind: AIModelKind) -> Bool {
        guard let aiManager else { return false }
        let ok = aiManager.saveAPIKey(key, for: kind)
        refreshDeepSeekState()
        multiAITestMessage = ok ? "\(kind.displayName) API Key 已安全保存至 iOS Keychain" : "保存失败：Key 不能为空"
        return ok
    }

    func deleteMultiAIKey(for kind: AIModelKind) {
        guard let aiManager else { return }
        _ = aiManager.deleteAPIKey(for: kind)
        refreshDeepSeekState()
        multiAITestMessage = "已从 Keychain 删除 \(kind.displayName) API Key"
    }

    func saveMultiAIConfig(_ cfg: MultiAIConfig) {
        guard let aiManager else { return }
        aiManager.saveConfig(cfg)
        refreshMultiAIState()
    }

    func testMultiAIConnection(for kind: AIModelKind) async {
        guard let aiManager else { return }
        isTestingMultiAI = true
        defer { isTestingMultiAI = false }
        let res = await aiManager.testConnection(for: kind)
        multiAITestMessage = res.message
        refreshMultiAIState()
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

    // MARK: - 个股智能分析
    func refreshSingleStockLists() {
        guard let singleStockAnalyzer else { return }
        userWatchlist = singleStockAnalyzer.listWatchlist()
        stockAnalysisHistory = singleStockAnalyzer.listAnalysisHistory(limit: 40)
    }

    func searchStocks(query: String) -> [StockLookupMatch] {
        singleStockAnalyzer?.searchStocks(query: query) ?? []
    }

    func toggleWatchlist(code: String, name: String) {
        guard let singleStockAnalyzer else { return }
        if singleStockAnalyzer.isInWatchlist(code: code) {
            singleStockAnalyzer.removeFromWatchlist(code: code)
        } else {
            let sc = singleStockResult?.code == code ? (singleStockResult?.scoreDetail.score ?? 0) : 0
            let conc = singleStockResult?.code == code ? (singleStockResult?.conclusion.rawValue ?? "") : ""
            singleStockAnalyzer.addToWatchlist(code: code, name: name, score: sc, conclusion: conc, analyzedAt: MimiDatabase.nowString())
        }
        refreshSingleStockLists()
    }

    func analyzeSingleStock(rawInput: String, runDeepSeek: Bool = true, forceRefreshAI: Bool = false) async {
        guard let singleStockAnalyzer, let repo else { return }
        singleStockError = ""

        let code: String
        var matchedName = ""
        if let parsed = SingleStockAnalyzerService.parseStockCode(rawInput) {
            code = parsed
            matchedName = singleStockAnalyzer.searchStocks(query: parsed, limit: 1).first?.name ?? ""
        } else if let match = singleStockAnalyzer.searchStocks(query: rawInput, limit: 1).first {
            code = match.code
            matchedName = match.name
        } else {
            singleStockError = "未识别到有效的 A 股代码或名称（支持主板/创业板/科创板/北交所）"
            return
        }

        isAnalyzingSingleStock = true
        defer { isAnalyzingSingleStock = false }

        let quoteRes = await repo.spotQuotes(codes: [code], ttl: 15, forceRefresh: true)
        let quote = quoteRes.quotes[code]
        let resolvedName = quote?.name.isEmpty == false ? quote!.name : (matchedName.isEmpty ? code : matchedName)

        let (bars, _, _) = await repo.getHist(code: code, days: 60, adjust: "qfq")

        let paperH = paperUnifiedHoldings.first(where: { $0.code == code })
        let liveH = liveUnifiedHoldings.first(where: { $0.code == code })
        let mAllow = lastRegime?.allowTrade ?? true
        let mAdvice = lastRegime?.advice ?? "震荡"

        let quoteOk = (quote != nil && quoteRes.error.isEmpty) || quote != nil
        var eval = SingleStockAnalyzerService.evaluate(
            code: code,
            name: resolvedName,
            quote: quote,
            bars: bars,
            dataSource: quoteOk ? quoteRes.source : "失败",
            updatedAt: quoteOk ? quoteRes.updatedAt : "--",
            dataStatus: quoteOk ? quoteRes.statusLabel : "缺失",
            paperSummary: paperSummary,
            liveInitialCapital: liveInitialCapital,
            liveAvailableCash: liveAvailableCash,
            paperHolding: paperH,
            liveHolding: liveH,
            marketAllow: mAllow
        )

        if runDeepSeek && eval.hasReliablePricePlan, let deepSeek {
            let report = await deepSeek.analyzeSingleStock(
                code: eval.code, name: eval.name, tradeDate: todayString,
                price: eval.currentPrice, pctChg: eval.quote?.pctChg ?? 0.0,
                quantScore: eval.scoreDetail.score, subScores: eval.scoreDetail.subScores,
                entryLow: eval.entryLow, entryHigh: eval.entryHigh,
                stopLoss: eval.stopLoss, takeProfit1: eval.takeProfit1,
                conclusion: eval.conclusion.rawValue, marketAdvice: mAdvice,
                reasons: eval.scoreDetail.reasons, riskHints: eval.scoreDetail.riskHints,
                forceRefresh: forceRefreshAI
            )
            eval.aiReport = report
            refreshDeepSeekState()
        }

        singleStockResult = eval
        singleStockAnalyzer.saveAnalysisHistory(eval, tradeDate: todayString)
        refreshSingleStockLists()
    }

    func refreshButlerAndArena() {
        if let arenaService {
            arenaStats = arenaService.buildArenaComparison()
            arenaPredictions = arenaService.listPredictions(limit: 40)
        }
        let usage: (calls: Int, tokens: Int) = aiManager?.totalUsageToday() ?? (0, 0)
        let cfg = aiManager?.loadConfig() ?? MultiAIConfig()
        butlerRiskAlerts = SmartTradingButlerService.evaluateProactiveRiskWarnings(
            paperSummary: paperSummary,
            paperTrades: paperTrades,
            liveHoldings: liveUnifiedHoldings,
            paperHoldings: paperUnifiedHoldings,
            marketEnv: marketEnvReport,
            aiCallsUsed: usage.calls,
            aiCallLimit: cfg.dailyCallLimit,
            aiTokensUsed: usage.tokens,
            aiTokenLimit: cfg.dailyTokenLimit
        )
        weeklyReport = SmartTradingButlerService.generateWeeklyReport(
            formalPicks: formalPicks,
            top5Reports: top5Reports,
            paperSummary: paperSummary,
            liveHoldings: liveUnifiedHoldings,
            arenaStats: arenaStats,
            riskAlerts: butlerRiskAlerts,
            marketEnv: marketEnvReport
        )
    }

    func runStrategyLabSuite(minScore: Double = 75.0) {
        strategyLabReports = StrategyArchetype.allCases.map { arch in
            SmartTradingButlerService.runStrategyLabExperiment(
                archetype: arch,
                signals: signalHistory,
                minScore: minScore
            )
        }
    }

    func runIntradayRadarScan() async {
        guard let radarService, let repo else { return }
        var targets: [RadarTarget] = []
        for rep in top5Reports {
            targets.append(RadarTarget(
                code: rep.code, name: rep.name, sourceLabel: "Top5观察",
                entryLow: rep.entryLow, entryHigh: rep.entryHigh,
                breakoutPrice: rep.entryHigh * 1.01, stopLoss: rep.stopLoss
            ))
        }
        for h in liveUnifiedHoldings {
            targets.append(RadarTarget(
                code: h.code, name: h.name, sourceLabel: "实盘持仓",
                stopLoss: h.stopLoss
            ))
        }
        for h in paperUnifiedHoldings {
            targets.append(RadarTarget(
                code: h.code, name: h.name, sourceLabel: "模拟持仓",
                stopLoss: h.stopLoss
            ))
        }
        let codes = Array(Set(targets.map(\.code)))
        guard !codes.isEmpty else { return }
        let res = await repo.spotQuotes(codes: codes, ttl: 10, forceRefresh: true)
        let evs = await radarService.evaluateTargets(
            targets: targets,
            quotes: res.quotes,
            dataSource: res.source,
            dataStatus: res.statusLabel
        )
        if !evs.isEmpty {
            radarEvents = Array((evs + radarEvents).prefix(30))
        }
    }

    func runPostCloseButlerWorkflow() async {
        postCloseStatusText = "1/4 正在刷新指数与市场环境..."
        await automation?.refreshNow(force: true)
        postCloseStatusText = "2/4 正在全市场扫描并执行 Top5 自动 AI 分析..."
        await runFullScreener()
        postCloseStatusText = "3/4 正在检查持仓风险与生成每日复盘..."
        await refreshHoldingQuotes(forceRefresh: true)
        if let reviewService {
            _ = reviewService.checkAndCatchUp()
        }
        refreshBatchDState()
        runStrategyLabSuite()
        refreshButlerAndArena()
        postCloseStatusText = "4/4 收盘后全流程已完成（\(MimiDatabase.nowString())）"
    }

    // MARK: - 实盘/模拟双账户 V2 账本操作（严格隔离 + 软删除重算）
    private func currentLedgerQuotesMap() -> [String: (price: Double, pctChg: Double)] {
        var map: [String: (price: Double, pctChg: Double)] = [:]
        for (code, q) in latestHoldingQuotes {
            map[code] = (q.quote.price, q.quote.pctChg)
        }
        for (code, m) in stockV2Metrics where map[code] == nil {
            map[code] = (m.close, m.pctChg)
        }
        for p in paperPositions where map[p.code] == nil && p.lastPrice > 0 {
            map[p.code] = (p.lastPrice, 0.0)
        }
        return map
    }

    private func currentLedgerQuoteInputsMap() -> [String: LedgerQuoteInput] {
        var map: [String: LedgerQuoteInput] = [:]
        for (code, q) in latestHoldingQuotes {
            let norm = MarketRules.normalizeCode(code)
            map[norm] = LedgerQuoteInput(
                price: q.quote.price,
                prevClose: q.quote.prevClose,
                pctChg: q.quote.pctChg,
                isSuspended: q.quote.volume <= 0 && q.quote.price <= 0,
                isStale: q.statusLabel.contains("延迟") || q.statusLabel.contains("过期"),
                updatedAt: q.updatedAt
            )
        }
        for (code, m) in stockV2Metrics where map[code] == nil {
            map[code] = LedgerQuoteInput(
                price: m.close,
                prevClose: m.pctChg != 0 ? (m.close / (1.0 + m.pctChg / 100.0)) : m.close,
                pctChg: m.pctChg,
                isSuspended: m.isSuspended,
                isStale: false,
                updatedAt: todayString
            )
        }
        for p in paperPositions where map[p.code] == nil && p.lastPrice > 0 {
            map[p.code] = LedgerQuoteInput(price: p.lastPrice, prevClose: p.lastPrice, pctChg: 0.0, updatedAt: todayString)
        }
        return map
    }

    func refreshTradeLedgers() {
        guard let tradeLedger else { return }
        let qi = currentLedgerQuoteInputsMap()
        paperLedgerOutcome = tradeLedger.replayAccount(accountType: .paper, quoteInputs: qi, asOfDate: todayString)
        liveLedgerOutcome = tradeLedger.replayAccount(accountType: .live, quoteInputs: qi, asOfDate: todayString)
        paperReviews = tradeLedger.fetchReviews(accountType: .paper)
        liveReviews = tradeLedger.fetchReviews(accountType: .live)
        paperSyncStatus = tradeLedger.checkSyncStatus(accountType: .paper, quotes: currentLedgerQuotesMap(), asOfDate: todayString)
        unifiedTrashItems = tradeLedger.fetchAllTrashItems()
        rebuildHoldingCenterState()
    }

    @discardableResult
    func addLedgerTrade(
        accountType: TradeAccountType,
        code: String,
        name: String,
        side: TradeSide,
        tradeDate: String,
        tradeTime: String,
        price: Double,
        qty: Int,
        customFees: Double? = nil,
        reason: String = "",
        notes: String = "",
        linkedSignalId: String = "",
        linkedSafeBuyId: String = "",
        stopLoss: Double = 0,
        takeProfit: Double = 0
    ) -> Bool {
        guard let tradeLedger else { return false }
        ledgerErrorMessage = ""
        do {
            let res = try tradeLedger.addTrade(
                accountType: accountType, code: code, name: name, side: side,
                tradeDate: tradeDate, tradeTime: tradeTime, price: price, qty: qty,
                customFees: customFees, reason: reason, notes: notes,
                linkedSignalId: linkedSignalId, linkedSafeBuyId: linkedSafeBuyId,
                stopLoss: stopLoss, takeProfit: takeProfit,
                quotes: currentLedgerQuotesMap(), asOfDate: todayString
            )
            if accountType == .paper { paperLedgerOutcome = res.outcome } else { liveLedgerOutcome = res.outcome }
            refreshTradeLedgers()
            ledgerActionMessage = "\(accountType.displayName)：已记录 \(side.displayName) \(code) \(qty) 股 @ \(String(format: "%.2f", price))"
            return true
        } catch {
            ledgerErrorMessage = error.localizedDescription
            return false
        }
    }

    @discardableResult
    func updateLedgerTrade(_ record: TradeLedgerRecord) -> Bool {
        guard let tradeLedger else { return false }
        ledgerErrorMessage = ""
        do {
            let outcome = try tradeLedger.updateTrade(record, quotes: currentLedgerQuotesMap(), asOfDate: todayString)
            if record.accountType == .paper { paperLedgerOutcome = outcome } else { liveLedgerOutcome = outcome }
            refreshTradeLedgers()
            ledgerActionMessage = "\(record.accountType.displayName)：已更新成交记录并重算持仓与盈亏"
            return true
        } catch {
            ledgerErrorMessage = error.localizedDescription
            return false
        }
    }

    func softDeleteLedgerTrade(_ record: TradeLedgerRecord) {
        guard let tradeLedger else { return }
        ledgerErrorMessage = ""
        do {
            let outcome = try tradeLedger.softDeleteTrade(
                id: record.id, accountType: record.accountType,
                quotes: currentLedgerQuotesMap(), asOfDate: todayString
            )
            if record.accountType == .paper {
                paperLedgerOutcome = outcome
                lastDeletedPaperRecord = record
            } else {
                liveLedgerOutcome = outcome
                lastDeletedLiveRecord = record
            }
            refreshTradeLedgers()
            ledgerActionMessage = "\(record.accountType.displayName)：已删除 \(record.code) \(record.side.displayName)记录并重算账户状态"
        } catch {
            ledgerErrorMessage = "无法删除：\(error.localizedDescription)"
        }
    }

    func restoreLedgerTrade(_ record: TradeLedgerRecord) {
        guard let tradeLedger else { return }
        ledgerErrorMessage = ""
        do {
            let outcome = try tradeLedger.restoreTrade(
                id: record.id, accountType: record.accountType,
                quotes: currentLedgerQuotesMap(), asOfDate: todayString
            )
            if record.accountType == .paper {
                paperLedgerOutcome = outcome
                lastDeletedPaperRecord = nil
            } else {
                liveLedgerOutcome = outcome
                lastDeletedLiveRecord = nil
            }
            refreshTradeLedgers()
            ledgerActionMessage = "\(record.accountType.displayName)：已撤销删除并恢复成交记录"
        } catch {
            ledgerErrorMessage = "无法恢复：\(error.localizedDescription)"
        }
    }

    func updateLedgerInitialCapital(accountType: TradeAccountType, newCapital: Double) {
        guard let tradeLedger else { return }
        ledgerErrorMessage = ""
        do {
            try tradeLedger.updateInitialCapital(accountType: accountType, newCapital: newCapital)
            refreshTradeLedgers()
            ledgerActionMessage = "\(accountType.displayName)初始资金已更新为 ¥\(String(format: "%.2f", newCapital))（历史成交未篡改，收益率已按新本金重算）"
        } catch {
            ledgerErrorMessage = error.localizedDescription
        }
    }

    // MARK: - 独立交易复盘增删恢复（绝不影响成交记录、持仓与盈亏）
    func addLedgerReview(
        accountType: TradeAccountType,
        linkedTradeId: Int64 = 0,
        code: String,
        name: String,
        tradeDate: String,
        buyReason: String,
        sellReason: String,
        aiOpinion: String,
        actualTrend: String,
        followedPlan: Bool,
        violatedSL: Bool,
        matchedStrategy: Bool,
        disciplineNote: String,
        lessonSummary: String
    ) {
        guard let tradeLedger else { return }
        ledgerErrorMessage = ""
        do {
            _ = try tradeLedger.addReview(
                accountType: accountType, linkedTradeId: linkedTradeId,
                code: code, name: name, tradeDate: tradeDate,
                buyReason: buyReason, sellReason: sellReason,
                aiOpinion: aiOpinion, actualTrend: actualTrend,
                followedPlan: followedPlan, violatedSL: violatedSL,
                matchedStrategy: matchedStrategy, disciplineNote: disciplineNote,
                lessonSummary: lessonSummary
            )
            refreshTradeLedgers()
            ledgerActionMessage = "\(accountType.displayName)：已新增独立交易复盘记录"
        } catch {
            ledgerErrorMessage = error.localizedDescription
        }
    }

    func softDeleteLedgerReview(_ review: TradeReviewRecord) {
        guard let tradeLedger else { return }
        ledgerErrorMessage = ""
        do {
            try tradeLedger.softDeleteReview(id: review.id, accountType: review.accountType)
            if review.accountType == .paper {
                lastDeletedPaperReview = review
                paperReviews = tradeLedger.fetchReviews(accountType: .paper)
            } else {
                lastDeletedLiveReview = review
                liveReviews = tradeLedger.fetchReviews(accountType: .live)
            }
            ledgerActionMessage = "\(review.accountType.displayName)：已删除复盘记录（未影响任何成交与持仓）"
        } catch {
            ledgerErrorMessage = error.localizedDescription
        }
    }

    func restoreLedgerReview(_ review: TradeReviewRecord) {
        guard let tradeLedger else { return }
        ledgerErrorMessage = ""
        do {
            try tradeLedger.restoreReview(id: review.id, accountType: review.accountType)
            if review.accountType == .paper {
                lastDeletedPaperReview = nil
                paperReviews = tradeLedger.fetchReviews(accountType: .paper)
            } else {
                lastDeletedLiveReview = nil
                liveReviews = tradeLedger.fetchReviews(accountType: .live)
            }
            ledgerActionMessage = "\(review.accountType.displayName)：已撤销删除并恢复复盘记录"
        } catch {
            ledgerErrorMessage = error.localizedDescription
        }
    }

    // MARK: - 实盘复制到模拟 & 统一垃圾桶操作
    func copyLiveHoldingsToPaper(
        items: [CopyHoldingRequest],
        conflictMode: CopyConflictMode,
        capitalMode: CopyCapitalMode
    ) {
        guard let tradeLedger else { return }
        ledgerErrorMessage = ""
        do {
            let res = try tradeLedger.copyLiveHoldingsToPaper(
                items: items, conflictMode: conflictMode, capitalMode: capitalMode,
                quotes: currentLedgerQuotesMap(), asOfDate: todayString
            )
            refreshTradeLedgers()
            ledgerActionMessage = "已从实盘复制 \(res.copiedCount) 只期初持仓到模拟账户（跳过 \(res.skippedCount) 只，不影响实盘数据）"
        } catch {
            ledgerErrorMessage = error.localizedDescription
        }
    }

    func recalculatePaperPositions() {
        refreshTradeLedgers()
        ledgerActionMessage = "模拟持仓已按全部有效成交与期初库存重新计算（\(MimiDatabase.nowString())）"
    }

    func restoreTrashItem(_ item: UnifiedTrashItem) {
        guard let tradeLedger else { return }
        ledgerErrorMessage = ""
        do {
            try tradeLedger.restoreTrashItem(item, quotes: currentLedgerQuotesMap())
            refreshBatchCState()
            refreshTradeLedgers()
            ledgerActionMessage = "已恢复：\(item.name)(\(item.code)) [\(item.kind.rawValue)]"
        } catch {
            ledgerErrorMessage = "恢复失败：\(error.localizedDescription)"
        }
    }

    func hardDeleteTrashItem(_ item: UnifiedTrashItem) {
        guard let tradeLedger else { return }
        do {
            try tradeLedger.hardDeleteTrashItem(item)
            refreshBatchCState()
            refreshTradeLedgers()
            ledgerActionMessage = "已彻底删除：\(item.name)(\(item.code))"
        } catch {
            ledgerErrorMessage = error.localizedDescription
        }
    }

    func batchRestoreTrashItems(_ items: [UnifiedTrashItem]) {
        guard let tradeLedger else { return }
        do {
            try tradeLedger.batchRestoreTrashItems(items, quotes: currentLedgerQuotesMap())
            refreshBatchCState()
            refreshTradeLedgers()
            ledgerActionMessage = "已批量恢复 \(items.count) 条记录"
        } catch {
            ledgerErrorMessage = "批量恢复失败：\(error.localizedDescription)"
        }
    }

    func batchHardDeleteTrashItems(_ items: [UnifiedTrashItem]) {
        guard let tradeLedger else { return }
        do {
            try tradeLedger.batchHardDeleteTrashItems(items)
            refreshBatchCState()
            refreshTradeLedgers()
            ledgerActionMessage = "已批量彻底删除 \(items.count) 条记录"
        } catch {
            ledgerErrorMessage = error.localizedDescription
        }
    }

    func emptyUnifiedTrash(accountFilter: TradeAccountType? = nil) {
        guard let tradeLedger else { return }
        do {
            try tradeLedger.emptyTrash(accountFilter: accountFilter)
            refreshBatchCState()
            refreshTradeLedgers()
            ledgerActionMessage = "垃圾桶已清空"
        } catch {
            ledgerErrorMessage = error.localizedDescription
        }
    }
}
