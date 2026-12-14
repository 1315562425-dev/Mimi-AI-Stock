import Foundation

public struct ScoreDistribution: Equatable {
    public let ge80: Int
    public let s75to79: Int
    public let s70to74: Int
    public let s60to69: Int
    public let lt60: Int
}

public struct DiagnosticWatchStock: Identifiable, Equatable {
    public var id: String { code }
    public let rank: Int
    public let code: String
    public let name: String
    public let sector: String
    public let close: Double
    public let pctChg: Double
    public let score: Double
    public let subScores: SubScores
    public let below80Reason: String
    public let dataMissingStatus: String
}

public struct ScoringDiagnosticsSummary: Equatable {
    public let scannedCount: Int
    public let stage1Count: Int
    public let validDataCount: Int
    public let failedDataCount: Int
    public let maxScore: Double
    public let avgScore: Double
    public let distribution: ScoreDistribution
    public let top5WatchStocks: [DiagnosticWatchStock]
    public let emptyReason: String

    public static func build(
        scannedCount: Int,
        stage1Count: Int,
        validDataCount: Int,
        failedDataCount: Int,
        candidates: [SelectedCandidate],
        formalPickCount: Int,
        hasSectorData: Bool,
        hasIndustryMap: Bool,
        fallbackError: String = ""
    ) -> ScoringDiagnosticsSummary {
        let scores = candidates.map { $0.scoreDetail.score }
        let maxS = scores.max() ?? 0.0
        let avgS = scores.isEmpty ? 0.0 : (scores.reduce(0.0, +) / Double(scores.count))

        let dist = ScoreDistribution(
            ge80: scores.filter { $0 >= 80.0 }.count,
            s75to79: scores.filter { $0 >= 75.0 && $0 < 80.0 }.count,
            s70to74: scores.filter { $0 >= 70.0 && $0 < 75.0 }.count,
            s60to69: scores.filter { $0 >= 60.0 && $0 < 70.0 }.count,
            lt60: scores.filter { $0 < 60.0 }.count
        )

        let top5 = candidates
            .sorted { $0.scoreDetail.score > $1.scoreDetail.score }
            .prefix(5)
            .enumerated()
            .map { idx, c -> DiagnosticWatchStock in
                let sub = c.scoreDetail.subScores
                var weakParts: [String] = []
                if sub.trend < 15 { weakParts.append(String(format: "趋势%.0f/25", sub.trend)) }
                if sub.volAmt < 12 { weakParts.append(String(format: "量价%.0f/20", sub.volAmt)) }
                if sub.sector < 12 { weakParts.append(String(format: "板块%.0f/20", sub.sector)) }
                if sub.fundFlow < 8 { weakParts.append(String(format: "资金%.0f/15", sub.fundFlow)) }
                if sub.pattern < 10 { weakParts.append(String(format: "形态%.0f/15", sub.pattern)) }
                if sub.riskDeduct > 0 { weakParts.append(String(format: "风险扣%.0f", sub.riskDeduct)) }

                let why: String
                if c.scoreDetail.score >= 80.0 {
                    why = "已达 80 分门槛"
                } else if !c.scoreDetail.noBuyReason.isEmpty {
                    why = c.scoreDetail.noBuyReason + (weakParts.isEmpty ? "" : "（\(weakParts.joined(separator: "、"))）")
                } else if !weakParts.isEmpty {
                    why = "主要短板：\(weakParts.joined(separator: "、"))"
                } else {
                    why = "综合得分 \(String(format: "%.1f", c.scoreDetail.score)) 分，未达 80 分门槛"
                }

                var missing: [String] = []
                if !hasSectorData { missing.append("板块热度缺失") }
                if !hasIndustryMap || c.sector.isEmpty { missing.append("行业映射缺失") }
                let missingStr = missing.isEmpty ? "行情与K线完整" : missing.joined(separator: "、")

                return DiagnosticWatchStock(
                    rank: idx + 1,
                    code: c.code,
                    name: c.name,
                    sector: c.sector,
                    close: c.close,
                    pctChg: c.pctChg,
                    score: c.scoreDetail.score,
                    subScores: sub,
                    below80Reason: why,
                    dataMissingStatus: missingStr
                )
            }

        let emptyMsg: String
        if !fallbackError.isEmpty {
            emptyMsg = "空仓原因：\(fallbackError)"
        } else if formalPickCount > 0 {
            emptyMsg = ""
        } else if scannedCount == 0 {
            emptyMsg = "空仓原因：未能获取全市场行情快照。"
        } else if stage1Count == 0 {
            emptyMsg = "空仓原因：全市场 \(scannedCount) 只股票经初筛（涨幅/成交额/换手率/ST过滤）后无符合短线条件的标的。"
        } else if candidates.isEmpty {
            emptyMsg = "空仓原因：初筛 \(stage1Count) 只股票中有效K线 \(validDataCount) 只、失败 \(failedDataCount) 只，无有效评分标的。"
        } else {
            emptyMsg = String(
                format: "空仓原因：全市场扫描 %d 只，有效评分 %d 只，最高分仅 %.1f 分（均分 %.1f），无标的达到 80 分正式精选门槛，按风控规则保持空仓。",
                scannedCount, candidates.count, maxS, avgS
            )
        }

        return ScoringDiagnosticsSummary(
            scannedCount: scannedCount,
            stage1Count: stage1Count,
            validDataCount: validDataCount,
            failedDataCount: failedDataCount,
            maxScore: maxS,
            avgScore: avgS,
            distribution: dist,
            top5WatchStocks: top5,
            emptyReason: emptyMsg
        )
    }
}

public struct FullScreenOutcome {
    public let tradeDate: String
    public let candidates: [SelectedCandidate]
    public let finalPicks: [SelectedCandidate]
    public let hotSectors: [ScoredSector]
    public let regime: MarketRegimeAssessment
    public let watchlist: [WatchlistItem]
    public let watchlistMessage: String
    public let source: String
    public let dataType: String
    public let scannedCount: Int
    public let stage1Count: Int
    public let error: String
    public let diagnostics: ScoringDiagnosticsSummary
    // V2 全市场六策略 + 五层漏斗 + 潜力池 + 安心买入 + 市场环境
    public var coverageReport: ScanCoverageReport? = nil
    public var strategyHitsByCode: [String: [StrategyHit]] = [:]
    public var experimentalScores: [String: ExperimentalScoreResult] = [:]
    public var potentialPool: [PotentialStockItem] = []
    public var safeBuyAssessments: [SafeBuyAssessment] = []
    public var funnelSummary: FunnelSummary? = nil
    public var marketEnvV2: MarketEnvV2Result? = nil
    public var stockV2Metrics: [String: StockV2Metrics] = [:]
    public var unifiedEntities: [UnifiedStockEntity] = []
    public var l5Traces: [L5TraceResult] = []
    public var sentimentDetail: MarketSentimentDetail? = nil
    public var industryHeat: [SectorHeatItem] = []
    public var conceptHeat: [SectorHeatItem] = []
}

/// 全市场两阶段选股 + 板块热点 + 自动驾驶观察名单服务（对应 strategies/screener.py + sectors.py）
public final class FullMarketScreenerService {
    private let repo: MarketRepository
    private let db: MimiDatabase

    public init(repo: MarketRepository, db: MimiDatabase) {
        self.repo = repo
        self.db = db
    }

    public func runFullScan(progress: ((Int, Int, String) -> Void)? = nil) async -> FullScreenOutcome {
        let scanStartTime = Date()
        let td = repo.lastCompletedTradingDay()
        let isTD = repo.isTradingDay()

        // 1. 获取大盘指数与市场环境
        let idxRes = await repo.indexSpot(ttl: 20)
        let regime = AutopilotEngine.assessMarket(indices: idxRes.items)

        // 2. 获取行业与概念板块并评分落库 sector_rank
        let secRes = await repo.provider.sectorList(kind: "industry", isTradingDay: isTD)
        let scoredSectors = secRes.ok ? SectorScoring.score(sectors: secRes.items) : []
        let conceptRes = await repo.provider.sectorList(kind: "concept", isTradingDay: isTD)
        let scoredConcepts = conceptRes.ok ? SectorScoring.score(sectors: conceptRes.items) : []
        var hotRankMap: [String: Int] = [:]
        if !scoredSectors.isEmpty {
            let nowStr = MimiDatabase.nowString()
            try? db.transaction { exec in
                try exec("DELETE FROM sector_rank WHERE trade_date=? AND kind='industry'", [.text(td)])
                for s in scoredSectors {
                    hotRankMap[s.name] = s.rank
                    try exec(
                        "INSERT INTO sector_rank(trade_date,kind,name,pct_chg,net_inflow,up_count,down_count,leader,strength,rank,created_at) VALUES(?,?,?,?,?,?,?,?,?,?,?)",
                        [
                            .text(td), .text("industry"), .text(s.name), .double(s.pctChg),
                            s.netInflow.map { .double($0) } ?? .null,
                            s.upCount.map { .int(Int64($0)) } ?? .null,
                            s.downCount.map { .int(Int64($0)) } ?? .null,
                            .text(s.leader), .double(s.strength), .int(Int64(s.rank)), .text(nowStr)
                        ]
                    )
                }
            }
        }

        // 3. 拉取全市场快照（东财主力 -> 新浪备用）
        progress?(0, 100, "正在获取全市场行情快照...")
        let spotRes = await repo.provider.spotAll(isTradingDay: isTD)
        let marketEnvV2 = MarketEnvironmentV2Analyzer.evaluate(
            indices: idxRes.items,
            hotSectors: scoredSectors,
            spotQuotes: spotRes.items
        )
        guard spotRes.ok && !spotRes.items.isEmpty else {
            let errStr = spotRes.error.isEmpty ? "全市场行情获取失败" : spotRes.error
            let diag = ScoringDiagnosticsSummary.build(
                scannedCount: 0, stage1Count: 0, validDataCount: 0, failedDataCount: 0,
                candidates: [], formalPickCount: 0,
                hasSectorData: !scoredSectors.isEmpty, hasIndustryMap: false, fallbackError: errStr
            )
            let emptyCov = ScanCoverageReport(
                tradeDate: td, totalMarketCount: 0, scannedSuccessCount: 0,
                failedCount: 0, delayedCount: 0, missingDataCount: 0,
                filteredCount: 0, finalCandidateCount: 0,
                dataSource: spotRes.source, dataStatus: spotRes.statusLabel, updatedAt: spotRes.fetchedAt
            )
            return FullScreenOutcome(
                tradeDate: td, candidates: [], finalPicks: [], hotSectors: scoredSectors,
                regime: regime, watchlist: [], watchlistMessage: "全市场行情获取失败",
                source: spotRes.source, dataType: spotRes.dataType, scannedCount: 0, stage1Count: 0,
                error: errStr, diagnostics: diag,
                coverageReport: emptyCov, marketEnvV2: marketEnvV2
            )
        }

        let scanned = spotRes.items.count
        let delayedCnt = spotRes.dataType == "delayed" ? scanned : 0
        let missingSpotCnt = spotRes.items.filter { $0.price <= 0 || $0.volume <= 0 }.count
        let filter = ScreenerFilterConfig()

        // ---- 阶段 1：全市场快速初筛 ----
        let preFiltered = spotRes.items.filter { q in
            if filter.excludeST && MarketRules.isST(name: q.name) { return false }
            let b = MarketRules.boardOf(code: q.code)
            if filter.excludeBJ && b == .bj { return false }
            if q.price < filter.minPrice || q.price > filter.maxPrice { return false }
            if q.amount < filter.minAmount { return false }
            if q.pctChg < filter.minPct || q.pctChg > filter.maxPct { return false }
            if let to = q.turnover, (to < 3.0 || to > 25.0) { return false }
            if let vr = q.volumeRatio, vr < 1.2 { return false }
            return true
        }

        let filteredOutCount = max(0, scanned - preFiltered.count)
        guard !preFiltered.isEmpty else {
            let diag = ScoringDiagnosticsSummary.build(
                scannedCount: scanned, stage1Count: 0, validDataCount: 0, failedDataCount: 0,
                candidates: [], formalPickCount: 0,
                hasSectorData: !scoredSectors.isEmpty, hasIndustryMap: false
            )
            let cov = ScanCoverageReport(
                tradeDate: td, totalMarketCount: scanned, scannedSuccessCount: scanned - missingSpotCnt,
                failedCount: 0, delayedCount: delayedCnt, missingDataCount: missingSpotCnt,
                filteredCount: filteredOutCount, finalCandidateCount: 0,
                dataSource: spotRes.source, dataStatus: spotRes.statusLabel, updatedAt: spotRes.fetchedAt
            )
            return FullScreenOutcome(
                tradeDate: td, candidates: [], finalPicks: [], hotSectors: scoredSectors,
                regime: regime, watchlist: [], watchlistMessage: "初筛后无符合条件的股票，建议空仓观察",
                source: spotRes.source, dataType: spotRes.dataType, scannedCount: scanned, stage1Count: 0,
                error: "", diagnostics: diag,
                coverageReport: cov, marketEnvV2: marketEnvV2
            )
        }

        // 按 0.6*pct_rank + 0.4*amount_rank 取前 60 只进入阶段 2
        let pctRanks = SectorScoring.percentileRanks(preFiltered.map { $0.pctChg })
        let amtRanks = SectorScoring.percentileRanks(preFiltered.map { $0.amount })
        let stage1 = preFiltered.enumerated()
            .map { (idx, q) in (q: q, preScore: pctRanks[idx] * 0.6 + amtRanks[idx] * 0.4) }
            .sorted { $0.preScore > $1.preScore }
            .prefix(60)
            .map { $0.q }

        // 读取行业映射
        var industryMap: [String: String] = [:]
        if let indRows = try? db.query("SELECT code, industry FROM stock_industry") {
            for r in indRows {
                if let c = r["code"] as? String, let ind = r["industry"] as? String {
                    industryMap[c] = ind
                }
            }
        }

        // ---- 阶段 2：拉取历史日线并计算技术面评分 ----
        let todayDash: String = {
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd"
            f.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
            return f.string(from: Date())
        }()

        var stockInputs: [StockInput] = []
        var spotByCode: [String: SpotQuote] = [:]
        var barsByCode: [String: [DailyBar]] = [:]
        var failedDataCount = 0
        for (idx, q) in stage1.enumerated() {
            progress?(idx + 1, stage1.count, "正在分析 \(q.code) \(q.name) (\(idx + 1)/\(stage1.count))")
            var (bars, _, _) = await repo.getHist(code: q.code, days: 120)
            if bars.count < 25 {
                failedDataCount += 1
                continue
            }

            // 盘中用实时快照合成当日临时 K 线（不写历史库）
            if spotRes.dataType == "realtime", let lastDate = bars.last?.date, lastDate < todayDash, q.open > 0 {
                bars.append(DailyBar(
                    date: todayDash, open: q.open, high: q.high, low: q.low, close: q.price,
                    volume: q.volume, amount: q.amount, turnover: q.turnover, pctChg: q.pctChg
                ))
            }
            let sec = industryMap[q.code] ?? ""
            let normCode = MarketRules.normalizeCode(q.code)
            spotByCode[normCode] = q
            barsByCode[normCode] = bars
            stockInputs.append(StockInput(
                code: q.code, name: q.name, sector: sec,
                sectorRank: hotRankMap[sec], bars: bars
            ))
        }

        let selResult = StockSelectionEngine.select(stocks: stockInputs, filter: filter)
        let actualDate = selResult.candidates.first?.tradeDate ?? td

        // V2: 六大策略并行评估 + 实验评分 + 潜力股观察池 + 安心买入 + 五层漏斗
        var strategyHitsByCode: [String: [StrategyHit]] = [:]
        var expScores: [String: ExperimentalScoreResult] = [:]
        var potentialList: [PotentialStockItem] = []
        var safeBuyList: [SafeBuyAssessment] = []
        var v2MetricsMap: [String: StockV2Metrics] = [:]
        var signalSaveItems: [(code: String, name: String, price: Double, stopLoss: Double, takeProfit: Double, hits: [StrategyHit])] = []
        var hotPctMap: [String: Double] = [:]
        for s in scoredSectors { hotPctMap[s.name] = s.pctChg }
        let isDataExpired = spotRes.statusLabel.contains("过期") || spotRes.statusLabel.contains("陈旧")

        var prevScores: [String: Double] = [:]
        if let prevRows = try? db.query("SELECT code, quant_score FROM unified_stock_pool WHERE trade_date < ? ORDER BY trade_date DESC", params: [.text(actualDate)]) {
            for r in prevRows {
                if let c = r["code"] as? String, let qs = r["quant_score"] as? Double, prevScores[c] == nil {
                    prevScores[c] = qs
                }
            }
        }

        var safeBuyByCode: [String: SafeBuyAssessment] = [:]
        var potentialCodes: Set<String> = []
        var industryByCode: [String: IndustryMappingInfo] = [:]
        var quantReportsByCode: [String: QuantScoreReport] = [:]

        for c in selResult.candidates {
            guard let bars = barsByCode[c.code],
                  let lastInd = TechnicalIndicators.compute(bars: bars).last else { continue }
            let sr = hotRankMap[c.sector]
            let sp = hotPctMap[c.sector]
            let hits = SixStrategyEngine.evaluate(
                indicatorBar: lastInd, sectorRank: sr, sectorPct: sp, hasActiveFlowData: false
            )
            strategyHitsByCode[c.code] = hits
            if !hits.isEmpty {
                signalSaveItems.append((c.code, c.name, c.close, c.tradePlan.stopLoss, c.tradePlan.takeProfit, hits))
            }
            let rs20 = lastInd.ret20 ?? 0.0
            expScores[c.code] = ExperimentalScorerV2.score(indicatorBar: lastInd, sectorRank: sr, rs20d: rs20)

            if let pot = PotentialPoolEngine.evaluate(
                indicatorBar: lastInd, code: c.code, name: c.name, sectorRank: sr, rs20d: rs20,
                quantScore: c.scoreDetail.score, hasValidStrategySignal: !hits.isEmpty,
                sectorPct: sp, previousScore: prevScores[c.code], isDataExpired: isDataExpired
            ), pot.stage != .invalidated, pot.stage != .chasingRisk {
                potentialList.append(pot)
                potentialCodes.insert(c.code)
            }
            let isDelist = c.name.contains("退")
            let sb = SafeBuyResearchEngine.assess(
                code: c.code, name: c.name, indicatorBar: lastInd, tradePlan: c.tradePlan,
                sectorRank: sr, rsDiffPct: rs20, hasMajorRisk: isDelist,
                majorRiskNote: isDelist ? "存在退市风险警示" : "",
                quantScore: c.scoreDetail.score, sectorPct: sp,
                isDataExpired: isDataExpired, isDataMissing: c.close <= 0, barsCount: bars.count
            )
            safeBuyList.append(sb)
            safeBuyByCode[c.code] = sb

            quantReportsByCode[c.code] = StockScorer.buildDetailedReport(
                detail: c.scoreDetail,
                hasFundFlowData: false,
                isDataExpired: isDataExpired,
                barsCount: bars.count,
                previousScore: prevScores[c.code]
            )
            if !c.sector.isEmpty {
                industryByCode[c.code] = IndustryMappingInfo(
                    primaryIndustry: c.sector,
                    secondaryIndustry: "",
                    concepts: [],
                    linkedHotSectors: hotRankMap[c.sector] != nil ? [c.sector] : [],
                    intraSectorRank: hotRankMap[c.sector],
                    source: "stock_industry",
                    updatedAt: spotRes.fetchedAt,
                    isAvailable: true
                )
            }

            let pct10: Double? = bars.count > 10 && bars[bars.count - 11].close > 0
                ? ((bars.last!.close / bars[bars.count - 11].close - 1.0) * 10000.0).rounded() / 100.0
                : nil
            let q = spotByCode[c.code]
            let limStat: String
            if c.pctChg >= 9.8 { limStat = "涨停" }
            else if c.pctChg <= -9.8 { limStat = "跌停" }
            else { limStat = "正常" }
            v2MetricsMap[c.code] = StockV2Metrics(
                code: c.code, name: c.name, sector: c.sector, sectorRank: sr,
                close: c.close, pctChg: c.pctChg, amount: c.amount, volume: lastInd.bar.volume,
                turnover: q?.turnover ?? lastInd.bar.turnover,
                volumeRatio: q?.volumeRatio ?? lastInd.volRatio5,
                floatMv: q?.floatMv,
                pct5d: lastInd.ret5, pct10d: pct10, pct20d: lastInd.ret20,
                ma5: lastInd.ma5, ma10: lastInd.ma10, ma20: lastInd.ma20, ma60: lastInd.ma60,
                high20Prev: lastInd.high20Prev,
                isST: MarketRules.isST(name: c.name),
                isSuspended: lastInd.bar.volume <= 0,
                isDelistingRisk: isDelist,
                limitStatus: limStat
            )
        }

        _ = SixStrategyEngine.saveSignals(db: db, tradeDate: actualDate, items: signalSaveItems, marketRegime: marketEnvV2.regimeLabel)
        PotentialPoolEngine.savePool(db: db, tradeDate: actualDate, items: potentialList)
        SafeBuyResearchEngine.saveAssessments(db: db, tradeDate: actualDate, list: safeBuyList)

        let unifiedEntities = UnifiedStockDataCenter.build(
            tradeDate: actualDate,
            candidates: selResult.candidates,
            strategyHitsByCode: strategyHitsByCode,
            safeBuyByCode: safeBuyByCode,
            potentialCodes: potentialCodes,
            industryByCode: industryByCode,
            hotRankMap: hotRankMap,
            previousScores: prevScores,
            dataSource: spotRes.source,
            dataUpdatedAt: spotRes.fetchedAt,
            dataStatus: spotRes.statusLabel,
            isDataExpired: isDataExpired,
            quantReportsByCode: quantReportsByCode
        )
        UnifiedStockDataCenter.save(db: db, tradeDate: actualDate, entities: unifiedEntities)
        let l5Traces = UnifiedStockDataCenter.traceL5Stocks(entities: unifiedEntities)
        let unifiedFormalCodes = Set(unifiedEntities.filter { $0.isFormalPick }.map { $0.code })
        let unifiedFormalCands = selResult.candidates.filter { unifiedFormalCodes.contains($0.code) }

        let top5Cands = Array(selResult.candidates.prefix(5))
        let funnelSummary = FiveLayerFunnel.record(
            db: db, tradeDate: actualDate, totalMarket: scanned,
            screenedCandidates: selResult.candidates, strategyHitsByCode: strategyHitsByCode,
            top5: top5Cands, formalPicks: unifiedFormalCands
        )
        let covReport = ScanCoverageReport(
            tradeDate: actualDate, totalMarketCount: scanned,
            scannedSuccessCount: max(0, scanned - missingSpotCnt - failedDataCount),
            failedCount: failedDataCount, delayedCount: delayedCnt,
            missingDataCount: missingSpotCnt + failedDataCount,
            filteredCount: filteredOutCount, finalCandidateCount: selResult.candidates.count,
            dataSource: spotRes.source, dataStatus: spotRes.statusLabel, updatedAt: spotRes.fetchedAt,
            scanDurationSec: (Date().timeIntervalSince(scanStartTime) * 10.0).rounded() / 10.0
        )

        // 落库 candidates 表
        if !selResult.candidates.isEmpty {
            let nowStr = MimiDatabase.nowString()
            try? db.transaction { exec in
                try exec("DELETE FROM candidates WHERE trade_date=?", [.text(actualDate)])
                for c in selResult.candidates {
                    let detailsObj: [String: Any] = [
                        "reasons": c.scoreDetail.reasons.joined(separator: "；"),
                        "entry_low": c.tradePlan.entryLow,
                        "entry_high": c.tradePlan.entryHigh,
                        "stop_loss": c.tradePlan.stopLoss,
                        "take_profit": c.tradePlan.takeProfit
                    ]
                    let detailsJSON = (try? JSONSerialization.data(withJSONObject: detailsObj)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
                    try exec(
                        "INSERT INTO candidates(trade_date,code,name,score,rank,close,pct_chg,turnover,amount,sector,signal,details,created_at) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)",
                        [
                            .text(actualDate), .text(c.code), .text(c.name), .double(c.scoreDetail.score),
                            .int(Int64(c.rank)), .double(c.close), .double(c.pctChg), .null,
                            .double(c.amount), .text(c.sector), .int(c.scoreDetail.hasSignal ? 1 : 0),
                            .text(detailsJSON), .text(nowStr)
                        ]
                    )
                }
            }
        }

        let (watchlist, wlMsg) = AutopilotEngine.buildTomorrowWatchlist(
            candidates: selResult.candidates,
            regime: regime,
            dataStatus: spotRes.statusLabel
        )
        let formalCount = unifiedFormalCands.count
        let prevTurnoverStr = try? db.getKV("prev_market_turnover_yi")
        let prevTurnover = prevTurnoverStr.flatMap { Double($0) }
        let sentimentDetail = MarketSentimentEngine.compute(
            quotes: spotRes.items,
            prevTotalTurnoverYi: prevTurnover,
            industrySectors: scoredSectors,
            conceptSectors: scoredConcepts,
            source: spotRes.source,
            statTime: spotRes.fetchedAt
        )
        if let totYi = sentimentDetail.totalTurnoverYi, totYi > 0 {
            try? db.setKV("prev_market_turnover_yi", value: String(format: "%.2f", totYi))
        }
        let industryHeat = MarketSentimentEngine.buildSectorHeat(
            kind: "industry", sectors: scoredSectors, quotes: spotRes.items,
            source: secRes.source, updatedAt: secRes.fetchedAt
        )
        let conceptHeat = MarketSentimentEngine.buildSectorHeat(
            kind: "concept", sectors: scoredConcepts, quotes: spotRes.items,
            source: conceptRes.source, updatedAt: conceptRes.fetchedAt
        )
        let diag = ScoringDiagnosticsSummary.build(
            scannedCount: scanned,
            stage1Count: stage1.count,
            validDataCount: stockInputs.count,
            failedDataCount: failedDataCount,
            candidates: selResult.candidates,
            formalPickCount: formalCount,
            hasSectorData: !scoredSectors.isEmpty,
            hasIndustryMap: !industryMap.isEmpty
        )

        return FullScreenOutcome(
            tradeDate: actualDate,
            candidates: selResult.candidates,
            finalPicks: unifiedFormalCands,
            hotSectors: scoredSectors,
            regime: regime,
            watchlist: watchlist,
            watchlistMessage: wlMsg,
            source: spotRes.source,
            dataType: spotRes.dataType,
            scannedCount: scanned,
            stage1Count: stage1.count,
            error: "",
            diagnostics: diag,
            coverageReport: covReport,
            strategyHitsByCode: strategyHitsByCode,
            experimentalScores: expScores,
            potentialPool: potentialList,
            safeBuyAssessments: safeBuyList,
            funnelSummary: funnelSummary,
            marketEnvV2: marketEnvV2,
            stockV2Metrics: v2MetricsMap,
            unifiedEntities: unifiedEntities,
            l5Traces: l5Traces,
            sentimentDetail: sentimentDetail,
            industryHeat: industryHeat,
            conceptHeat: conceptHeat
        )
    }
}
