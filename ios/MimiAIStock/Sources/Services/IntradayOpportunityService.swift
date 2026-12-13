import Foundation

public struct IntradayOpportunityItem: Identifiable, Equatable {
    public var id: String { code }
    public let code: String
    public let name: String
    public let sector: String
    public let price: Double
    public let pctChg: Double
    public let score: Double
    public let isFormal: Bool           // true 仅当 >= 80 分且 hasSignal
    public let triggerReason: String
    public let riskHint: String
    public let updatedAt: String
    public let tradePlan: SmartTradePlan
}

public struct IntradayOpportunityResult: Equatable {
    public let scannedCount: Int
    public let preFilteredCount: Int
    public let evaluatedCount: Int
    public let formalPicks: [IntradayOpportunityItem]   // 严格 >= 80 分，最多 5 只
    public let watchPicks: [IntradayOpportunityItem]    // < 80 分观察机会，最多 5 只
    public let riskWarnings: [String]
    public let source: String
    public let dataType: String
    public let statusLabel: String
    public let updatedAt: String
    public let message: String
    public let isDegraded: Bool
}

/// 盘中全市场机会扫描服务（严格复用正式 StockScorer 与 80 分门槛，绝不降低标准或修改权重）
public final class IntradayOpportunityService {
    private let repo: MarketRepository
    private let db: MimiDatabase
    private let alertService: SmartAlertService?
    private var lastScanAt: Date?

    public init(repo: MarketRepository, db: MimiDatabase, alertService: SmartAlertService? = nil) {
        self.repo = repo
        self.db = db
        self.alertService = alertService
    }

    public func scanIntraday(
        simTest: Bool = false,
        availCash: Double = 10000.0,
        totalEquity: Double = 10000.0,
        now: Date = Date()
    ) async -> IntradayOpportunityResult {
        let isTD = repo.isTradingDay(now)
        let mktStatus = MarketRules.marketStatus(date: now, isTradingDay: isTD)
        let fTime = DateFormatter()
        fTime.dateFormat = "yyyy-MM-dd HH:mm:ss"
        fTime.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let nowStr = fTime.string(from: now)

        let fDate = DateFormatter()
        fDate.dateFormat = "yyyy-MM-dd"
        fDate.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let todayDash = fDate.string(from: now)

        if !mktStatus.canMonitorLive && !simTest {
            return IntradayOpportunityResult(
                scannedCount: 0, preFilteredCount: 0, evaluatedCount: 0,
                formalPicks: [], watchPicks: [], riskWarnings: [],
                source: "--", dataType: "closed", statusLabel: mktStatus.label,
                updatedAt: nowStr,
                message: "当前为【\(mktStatus.label)】，不执行实盘盘中扫描（可开启模拟演练模式测试）。",
                isDegraded: false
            )
        }

        // 1. 拉取大盘环境与免费全市场行情（东财主力 -> 新浪备用，失败则降级为单页快照）
        let idxRes = await repo.indexSpot(ttl: 20)
        let regime = AutopilotEngine.assessMarket(indices: idxRes.items)

        var spotRes = await repo.provider.spotAll(maxPages: 55, pageSize: 100, isTradingDay: isTD)
        var degraded = false
        if !spotRes.ok || spotRes.items.isEmpty {
            spotRes = await repo.provider.spotPage(page: 1, pageSize: 100, isTradingDay: isTD)
            degraded = true
        }
        guard spotRes.ok && !spotRes.items.isEmpty else {
            return IntradayOpportunityResult(
                scannedCount: 0, preFilteredCount: 0, evaluatedCount: 0,
                formalPicks: [], watchPicks: [],
                riskWarnings: ["免费行情源暂不可用：\(spotRes.error)"],
                source: spotRes.source, dataType: "missing", statusLabel: "缺失",
                updatedAt: nowStr,
                message: "行情源异常/限流，已停止触发买入机会（\(spotRes.error)）。",
                isDegraded: true
            )
        }

        let scanned = spotRes.items.count
        let filter = ScreenerFilterConfig()

        // 2. 初筛（与正式选股一致，不放宽条件）
        let preFiltered = spotRes.items.filter { q in
            if filter.excludeST && MarketRules.isST(name: q.name) { return false }
            if filter.excludeBJ && MarketRules.boardOf(code: q.code) == .bj { return false }
            if q.price < filter.minPrice || q.price > filter.maxPrice { return false }
            if q.amount < filter.minAmount { return false }
            if q.pctChg < filter.minPct || q.pctChg > filter.maxPct { return false }
            if let to = q.turnover, (to < 3.0 || to > 25.0) { return false }
            if let vr = q.volumeRatio, vr < 1.2 { return false }
            return true
        }

        let pctRanks = SectorScoring.percentileRanks(preFiltered.map { $0.pctChg })
        let amtRanks = SectorScoring.percentileRanks(preFiltered.map { $0.amount })
        // 盘中为控制免费接口频率，取初筛综合前 30 只计算正式量化评分
        let topCandidates = preFiltered.enumerated()
            .map { (idx, q) in (q: q, preScore: pctRanks[idx] * 0.6 + amtRanks[idx] * 0.4) }
            .sorted { $0.preScore > $1.preScore }
            .prefix(30)
            .map { $0.q }

        var industryMap: [String: String] = [:]
        if let indRows = try? db.query("SELECT code, industry FROM stock_industry") {
            for r in indRows {
                if let c = r["code"] as? String, let ind = r["industry"] as? String {
                    industryMap[c] = ind
                }
            }
        }

        var stockInputs: [StockInput] = []
        var quoteMap: [String: SpotQuote] = [:]
        for q in spotRes.items { quoteMap[q.code] = q }

        for q in topCandidates {
            var (bars, _, _) = await repo.getHist(code: q.code, days: 90)
            if bars.count < 25 { continue }
            if let lastDate = bars.last?.date, lastDate < todayDash, q.open > 0 {
                bars.append(DailyBar(
                    date: todayDash, open: q.open, high: q.high, low: q.low, close: q.price,
                    volume: q.volume, amount: q.amount, turnover: q.turnover, pctChg: q.pctChg
                ))
            }
            stockInputs.append(StockInput(code: q.code, name: q.name, sector: industryMap[q.code] ?? "", bars: bars))
        }

        // 3. 运行正式选股引擎（80分门槛、权重、止损止盈全部不变）
        let sel = StockSelectionEngine.select(stocks: stockInputs, filter: filter)
        let isFresh = (spotRes.dataType == "realtime") || simTest
        let statusLbl = simTest ? "模拟演练" : (degraded ? "\(spotRes.statusLabel)·降级" : spotRes.statusLabel)

        var formal: [IntradayOpportunityItem] = []
        var watch: [IntradayOpportunityItem] = []

        for c in sel.candidates {
            let q = quoteMap[c.code]
            let isLimitUp = c.pctChg >= 9.8
            let isSusp = (q?.volume ?? 1.0) <= 0
            let smartPlan = SmartTradePlanBuilder.build(
                candidate: c,
                availCash: availCash,
                totalEquity: totalEquity,
                marketAllow: regime.allowTrade,
                isDataFresh: isFresh,
                dataTime: nowStr,
                dataStatus: statusLbl,
                isSuspended: isSusp,
                isLimitUp: isLimitUp
            )
            let isFormalPick = c.scoreDetail.hasSignal && c.scoreDetail.score >= 80.0
            let reasonTxt = c.scoreDetail.reasons.isEmpty ? (c.scoreDetail.noBuyReason.isEmpty ? "综合量价达标" : c.scoreDetail.noBuyReason) : c.scoreDetail.reasons.joined(separator: "、")
            let riskTxt = c.scoreDetail.riskHints.isEmpty ? "注意控制单笔2%风险与止损纪律" : c.scoreDetail.riskHints.joined(separator: "；")

            let item = IntradayOpportunityItem(
                code: c.code, name: c.name, sector: c.sector,
                price: c.close, pctChg: c.pctChg, score: c.scoreDetail.score,
                isFormal: isFormalPick, triggerReason: reasonTxt, riskHint: riskTxt,
                updatedAt: nowStr, tradePlan: smartPlan
            )
            if isFormalPick {
                if formal.count < 5 { formal.append(item) }
            } else {
                if watch.count < 5 { watch.append(item) }
            }
        }

        // 4. 盘中风险检测与本地通知（仅在实时有效行情下触发买入提醒，严格去重）
        var warnings: [String] = []
        if !regime.allowTrade {
            warnings.append("大盘风险：\(regime.advice)（\(regime.reason)）")
        }
        if degraded {
            warnings.append("免费全市场接口限流/超时，已自动降级为部分快照（仅作参考）")
        }
        if let alertService {
            let fired = await alertService.evaluate(quotes: quoteMap, isDataFresh: isFresh, dataTime: nowStr, now: now)
            for f in fired {
                warnings.append(f.message)
            }
        }

        lastScanAt = now
        let summaryMsg = formal.isEmpty
            ? "盘中扫描 \(scanned) 只（有效评分 \(sel.candidates.count) 只），暂无 ≥80 分正式机会，保持等待。"
            : "盘中扫描 \(scanned) 只，发现 \(formal.count) 只 ≥80 分正式精选！"

        return IntradayOpportunityResult(
            scannedCount: scanned,
            preFilteredCount: preFiltered.count,
            evaluatedCount: sel.candidates.count,
            formalPicks: formal,
            watchPicks: watch,
            riskWarnings: warnings,
            source: spotRes.source,
            dataType: spotRes.dataType,
            statusLabel: statusLbl,
            updatedAt: nowStr,
            message: summaryMsg,
            isDegraded: degraded
        )
    }
}
