import Foundation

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
        let td = repo.lastCompletedTradingDay()
        let isTD = repo.isTradingDay()

        // 1. 获取大盘指数与市场环境
        let idxRes = await repo.indexSpot(ttl: 20)
        let regime = AutopilotEngine.assessMarket(indices: idxRes.items)

        // 2. 获取行业板块并评分落库 sector_rank
        let secRes = await repo.provider.sectorList(kind: "industry", isTradingDay: isTD)
        let scoredSectors = secRes.ok ? SectorScoring.score(sectors: secRes.items) : []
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
        guard spotRes.ok && !spotRes.items.isEmpty else {
            return FullScreenOutcome(
                tradeDate: td, candidates: [], finalPicks: [], hotSectors: scoredSectors,
                regime: regime, watchlist: [], watchlistMessage: "全市场行情获取失败",
                source: spotRes.source, dataType: spotRes.dataType, scannedCount: 0, stage1Count: 0,
                error: spotRes.error.isEmpty ? "全市场行情获取失败" : spotRes.error
            )
        }

        let scanned = spotRes.items.count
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

        guard !preFiltered.isEmpty else {
            return FullScreenOutcome(
                tradeDate: td, candidates: [], finalPicks: [], hotSectors: scoredSectors,
                regime: regime, watchlist: [], watchlistMessage: "初筛后无符合条件的股票，建议空仓观察",
                source: spotRes.source, dataType: spotRes.dataType, scannedCount: scanned, stage1Count: 0,
                error: ""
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
        for (idx, q) in stage1.enumerated() {
            progress?(idx + 1, stage1.count, "正在分析 \(q.code) \(q.name) (\(idx + 1)/\(stage1.count))")
            var (bars, _, _) = await repo.getHist(code: q.code, days: 120)
            if bars.count < 25 { continue }

            // 盘中用实时快照合成当日临时 K 线（不写历史库）
            if spotRes.dataType == "realtime", let lastDate = bars.last?.date, lastDate < todayDash, q.open > 0 {
                bars.append(DailyBar(
                    date: todayDash, open: q.open, high: q.high, low: q.low, close: q.price,
                    volume: q.volume, amount: q.amount, turnover: q.turnover, pctChg: q.pctChg
                ))
            }
            let sec = industryMap[q.code] ?? ""
            stockInputs.append(StockInput(
                code: q.code, name: q.name, sector: sec,
                sectorRank: hotRankMap[sec], bars: bars
            ))
        }

        let selResult = StockSelectionEngine.select(stocks: stockInputs, filter: filter)
        let actualDate = selResult.candidates.first?.tradeDate ?? td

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

        return FullScreenOutcome(
            tradeDate: actualDate,
            candidates: selResult.candidates,
            finalPicks: selResult.finalPicks,
            hotSectors: scoredSectors,
            regime: regime,
            watchlist: watchlist,
            watchlistMessage: wlMsg,
            source: spotRes.source,
            dataType: spotRes.dataType,
            scannedCount: scanned,
            stage1Count: stage1.count,
            error: ""
        )
    }
}
