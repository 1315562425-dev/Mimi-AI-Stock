import Foundation

// MARK: - 全市场扫描覆盖统计

public struct ScanCoverageReport: Codable, Equatable {
    public let tradeDate: String
    public let totalMarketCount: Int
    public let scannedSuccessCount: Int
    public let failedCount: Int
    public let delayedCount: Int
    public let missingDataCount: Int
    public let filteredCount: Int
    public let finalCandidateCount: Int
    public let dataSource: String
    public let dataStatus: String
    public let updatedAt: String
    public let scanDurationSec: Double

    public init(
        tradeDate: String,
        totalMarketCount: Int,
        scannedSuccessCount: Int,
        failedCount: Int,
        delayedCount: Int,
        missingDataCount: Int,
        filteredCount: Int,
        finalCandidateCount: Int,
        dataSource: String,
        dataStatus: String,
        updatedAt: String,
        scanDurationSec: Double = 0.0
    ) {
        self.tradeDate = tradeDate
        self.totalMarketCount = totalMarketCount
        self.scannedSuccessCount = scannedSuccessCount
        self.failedCount = failedCount
        self.delayedCount = delayedCount
        self.missingDataCount = missingDataCount
        self.filteredCount = filteredCount
        self.finalCandidateCount = finalCandidateCount
        self.dataSource = dataSource
        self.dataStatus = dataStatus
        self.updatedAt = updatedAt
        self.scanDurationSec = scanDurationSec
    }
}

// MARK: - 六大核心策略

public enum CoreStrategyKind: String, CaseIterable, Codable, Identifiable {
    case volumeBreakout = "放量突破"
    case strongPullback = "强势回踩"
    case bottomLaunch = "底部启动"
    case sectorLeader = "板块龙头"
    case trendAcceleration = "趋势加速"
    case capitalAnomaly = "资金异动"

    public var id: String { rawValue }
}

public struct StrategyHit: Codable, Equatable, Identifiable {
    public var id: String { strategyName }
    public let strategyName: String
    public let score: Double
    public let reason: String
    public let excludedReason: String

    public init(strategyName: String, score: Double, reason: String, excludedReason: String = "") {
        self.strategyName = strategyName
        self.score = score
        self.reason = reason
        self.excludedReason = excludedReason
    }
}

public struct StrategyPerformanceStats: Codable, Equatable, Identifiable {
    public var id: String { strategy }
    public let strategy: String
    public let totalSignals: Int
    public let settled: Int
    public let avgRet1d: Double
    public let avgRet3d: Double
    public let avgRet5d: Double
    public let avgMFE: Double
    public let avgMAE: Double
    public let stopLossHitRatePct: Double
    public let takeProfitHitRatePct: Double
    public let winRatePct: Double
    public let profitFactor: Double
    public let expectancyPct: Double
    public let maxDrawdownPct: Double
    public let regimeBreakdown: [String: Int]
}

public struct StockV2Metrics: Codable, Equatable {
    public let code: String
    public let name: String
    public let sector: String
    public let sectorRank: Int?
    public let close: Double
    public let pctChg: Double
    public let amount: Double
    public let volume: Double
    public let turnover: Double?
    public let volumeRatio: Double?
    public let floatMv: Double?
    public let pct5d: Double?
    public let pct10d: Double?
    public let pct20d: Double?
    public let ma5: Double?
    public let ma10: Double?
    public let ma20: Double?
    public let ma60: Double?
    public let high20Prev: Double?
    public let isST: Bool
    public let isSuspended: Bool
    public let isDelistingRisk: Bool
    public let limitStatus: String
}

public enum SixStrategyEngine {
    public static func evaluate(
        indicatorBar: IndicatorBar,
        sectorRank: Int? = nil,
        sectorPct: Double? = nil,
        hasActiveFlowData: Bool = false
    ) -> [StrategyHit] {
        var hits: [StrategyHit] = []
        let bar = indicatorBar.bar
        let close = bar.close
        let high = bar.high
        let low = bar.low
        let openP = bar.open
        let pct = bar.pctChg ?? indicatorBar.pct ?? 0.0
        let amount = bar.amount
        let vr = indicatorBar.volRatio5 ?? 1.0
        let ma5 = indicatorBar.ma5 ?? 0.0
        let ma10 = indicatorBar.ma10 ?? 0.0
        let ma20 = indicatorBar.ma20 ?? 0.0
        let ma60 = indicatorBar.ma60 ?? 0.0
        let high20Prev = indicatorBar.high20Prev ?? 0.0
        let turnover = bar.turnover ?? 0.0

        let guardNoChase = close > 0 && ma20 > 0 && (close / ma20 - 1.0) > 0.16
        let upperShadow = close > 0 ? (high - max(openP, close)) / close : 0.0

        // 1. 放量突破（排除假突破与高位放量滞涨）
        if high20Prev > 0 && close > high20Prev && vr >= 1.3 && amount >= 1.5e8 {
            if upperShadow <= 0.035 && pct >= 1.5 {
                let sc = min(95.0, 74.0 + vr * 4.0)
                hits.append(StrategyHit(
                    strategyName: CoreStrategyKind.volumeBreakout.rawValue,
                    score: (sc * 10.0).rounded() / 10.0,
                    reason: String(format: "收盘突破20日高点%.2f，放量%.1f倍", high20Prev, vr)
                ))
            }
        }

        // 2. 强势回踩（趋势良好 + 回踩均线 + 缩量止跌）
        if ma20 > 0 && ma5 > 0 && close > ma20 && ma5 >= ma20 {
            let nearMa10 = ma10 > 0 && abs(low - ma10) / ma10 <= 0.02 && close >= ma10 * 0.995
            let nearMa20 = abs(low - ma20) / ma20 <= 0.02 && close >= ma20
            if (nearMa10 || nearMa20) && vr <= 1.05 && pct >= -1.5 {
                hits.append(StrategyHit(
                    strategyName: CoreStrategyKind.strongPullback.rawValue,
                    score: 82.0,
                    reason: String(format: "缩量回踩支撑位企稳(量比%.2f)，避免追高", vr)
                ))
            }
        }

        // 3. 底部启动（均线收敛 + 温和放量 + 启动结构）
        if ma5 > 0 && ma10 > 0 && ma20 > 0 && ma60 > 0 {
            let maxMA = max(ma5, max(ma10, ma20))
            let minMA = max(0.01, min(ma5, min(ma10, ma20)))
            let maSpread = maxMA / minMA - 1.0
            if maSpread <= 0.04 && close > ma20 && vr >= 1.2 && vr <= 2.6 && pct >= 1.5 && pct <= 7.0 {
                hits.append(StrategyHit(
                    strategyName: CoreStrategyKind.bottomLaunch.rawValue,
                    score: 78.0,
                    reason: String(format: "短中期均线收敛(%.1f%%)后温和放量启动", maSpread * 100.0)
                ))
            }
        }

        // 4. 板块龙头（所属板块前排 + 个股强于板块 + 流动性好）
        if let sr = sectorRank, sr <= 5, amount >= 3.0e8 {
            let relOk = sectorPct.map { pct > $0 + 1.0 } ?? true
            if relOk && pct > 1.0 {
                hits.append(StrategyHit(
                    strategyName: CoreStrategyKind.sectorLeader.rawValue,
                    score: 84.0,
                    reason: String(format: "板块第%d名强势共振，成交%.1f亿", sr, amount / 1e8)
                ))
            }
        }

        // 5. 趋势加速（多头排列 + 量价配合，防止高位加速追涨）
        if ma5 > ma10 && ma10 > ma20 && ma20 > ma60 && ma60 > 0 && !guardNoChase && vr >= 1.15 && pct >= 1.0 && pct <= 6.5 {
            hits.append(StrategyHit(
                strategyName: CoreStrategyKind.trendAcceleration.rawValue,
                score: 81.0,
                reason: "四线多头排列且乖离可控"
            ))
        }

        // 6. 资金异动（成交额/量比/换手异动；不编造主力大单）
        if vr >= 2.0 && amount >= 2.5e8 && turnover >= 4.0 && pct >= 2.0 {
            let flowNote = hasActiveFlowData ? "含真实资金流" : "主动资金明细缺失，仅依据量比/成交额"
            hits.append(StrategyHit(
                strategyName: CoreStrategyKind.capitalAnomaly.rawValue,
                score: 77.0,
                reason: String(format: "量比%.1f倍·换手%.1f%%(%@)", vr, turnover, flowNote)
            ))
        }

        return hits
    }

    public static func saveSignals(
        db: MimiDatabase,
        tradeDate: String,
        items: [(code: String, name: String, price: Double, stopLoss: Double, takeProfit: Double, hits: [StrategyHit])],
        marketRegime: String
    ) -> Int {
        let now = MimiDatabase.nowString()
        var cnt = 0
        try? db.transaction { exec in
            for item in items {
                for h in item.hits {
                    try exec(
                        """
                        INSERT OR IGNORE INTO strategy_signals(
                            trade_date, strategy_name, code, name, price, score,
                            stop_loss, take_profit, market_regime, created_at
                        ) VALUES(?,?,?,?,?,?,?,?,?,?)
                        """,
                        [
                            .text(tradeDate), .text(h.strategyName), .text(item.code), .text(item.name),
                            .double(item.price), .double(h.score),
                            .double(item.stopLoss), .double(item.takeProfit),
                            .text(marketRegime), .text(now)
                        ]
                    )
                    cnt += 1
                }
            }
        }
        return cnt
    }

    public static func performanceStats(db: MimiDatabase) -> [StrategyPerformanceStats] {
        let rows = (try? db.query("SELECT * FROM strategy_signals ORDER BY trade_date DESC")) ?? []
        var bySt: [String: [[String: Any]]] = [:]
        for r in rows {
            if let sn = r["strategy_name"] as? String {
                bySt[sn, default: []].append(r)
            }
        }
        return CoreStrategyKind.allCases.map { st in
            let lst = bySt[st.rawValue] ?? []
            let settled = lst.filter { $0["ret_1d"] != nil }
            let r1 = settled.compactMap { $0["ret_1d"] as? Double }
            let r3 = settled.compactMap { $0["ret_3d"] as? Double }
            let r5 = settled.compactMap { $0["ret_5d"] as? Double }
            let mfes = settled.compactMap { $0["mfe_pct"] as? Double }
            let maes = settled.compactMap { $0["mae_pct"] as? Double }
            let hitSL = settled.filter { ($0["hit_sl"] as? Int64 ?? 0) == 1 }.count
            let hitTP = settled.filter { ($0["hit_tp"] as? Int64 ?? 0) == 1 }.count

            let wins = r3.filter { $0 > 0 }
            let losses = r3.filter { $0 <= 0 }
            let winRate = r3.isEmpty ? 0.0 : ((Double(wins.count) / Double(r3.count) * 10000.0).rounded() / 100.0)
            let lossSum = abs(losses.reduce(0, +))
            let winSum = wins.reduce(0, +)
            let pf: Double = lossSum > 0 ? ((winSum / lossSum * 100.0).rounded() / 100.0) : (wins.isEmpty ? 0.0 : 9.9)
            let avgWin = wins.isEmpty ? 0.0 : winSum / Double(wins.count)
            let avgLoss = losses.isEmpty ? 0.0 : lossSum / Double(losses.count)
            let pWin = r3.isEmpty ? 0.0 : Double(wins.count) / Double(r3.count)
            let expectancy = ((pWin * avgWin - (1.0 - pWin) * avgLoss) * 100.0).rounded() / 100.0

            // 最大回撤（基于已结算 3 日净值序列）
            var equity = 1.0
            var peak = 1.0
            var maxDD = 0.0
            for ret in r3.reversed() {
                equity *= (1.0 + ret / 100.0)
                if equity > peak { peak = equity }
                let dd = peak > 0 ? (peak - equity) / peak * 100.0 : 0.0
                if dd > maxDD { maxDD = dd }
            }

            var regimes: [String: Int] = [:]
            for item in lst {
                let reg = (item["market_regime"] as? String) ?? "未知"
                regimes[reg, default: 0] += 1
            }

            func avg(_ arr: [Double]) -> Double {
                arr.isEmpty ? 0.0 : ((arr.reduce(0, +) / Double(arr.count) * 100.0).rounded() / 100.0)
            }

            return StrategyPerformanceStats(
                strategy: st.rawValue,
                totalSignals: lst.count,
                settled: settled.count,
                avgRet1d: avg(r1),
                avgRet3d: avg(r3),
                avgRet5d: avg(r5),
                avgMFE: avg(mfes),
                avgMAE: avg(maes),
                stopLossHitRatePct: settled.isEmpty ? 0.0 : ((Double(hitSL) / Double(settled.count) * 10000.0).rounded() / 100.0),
                takeProfitHitRatePct: settled.isEmpty ? 0.0 : ((Double(hitTP) / Double(settled.count) * 10000.0).rounded() / 100.0),
                winRatePct: winRate,
                profitFactor: pf,
                expectancyPct: expectancy,
                maxDrawdownPct: (maxDD * 100.0).rounded() / 100.0,
                regimeBreakdown: regimes
            )
        }
    }
}

// MARK: - 实验评分模型（20/20/15/15/10/10/10，独立于正式80分模型）

public struct ExperimentalScoreResult: Codable, Equatable {
    public let expScore: Double
    public let trend20: Double
    public let volAmt20: Double
    public let sector15: Double
    public let relStrength15: Double
    public let capital10: Double
    public let pattern10: Double
    public let riskCtrl10: Double
    public let riskDeduct: Double
}

public enum ExperimentalScorerV2 {
    public static func score(indicatorBar: IndicatorBar, sectorRank: Int? = nil, rs20d: Double = 0.0) -> ExperimentalScoreResult {
        let bar = indicatorBar.bar
        let close = bar.close
        let ma5 = indicatorBar.ma5 ?? 0.0
        let ma10 = indicatorBar.ma10 ?? 0.0
        let ma20 = indicatorBar.ma20 ?? 0.0
        let ma60 = indicatorBar.ma60 ?? 0.0
        let vr = indicatorBar.volRatio5 ?? 1.0
        let amount = bar.amount
        let pct = bar.pctChg ?? indicatorBar.pct ?? 0.0

        let trend: Double = (close > ma5 && ma5 > ma10 && ma10 > ma20 && ma20 > 0) ? 20.0 : ((close > ma20 && ma20 > 0) ? 12.0 : 4.0)
        let volAmt: Double = ((vr >= 1.2 && vr <= 3.5) ? 12.0 : 6.0) + (amount >= 3.0e8 ? 8.0 : 4.0)
        let sector: Double = (sectorRank.map { $0 <= 5 } ?? false) ? 15.0 : ((sectorRank.map { $0 <= 15 } ?? false) ? 10.0 : 5.0)
        let relStr: Double = rs20d >= 5.0 ? 15.0 : (rs20d > 0 ? 10.0 : 4.0)
        let capital: Double = amount >= 5.0e8 ? 10.0 : (amount >= 1.5e8 ? 6.0 : 2.0)
        let pattern: Double = (ma60 > 0 && close > ma60 && pct > 0) ? 10.0 : 5.0

        var riskDeduct = 0.0
        if ma20 > 0 && (close / ma20 - 1.0) > 0.15 { riskDeduct += 6.0 }
        if pct >= 9.0 { riskDeduct += 4.0 }
        let riskPts = max(0.0, 10.0 - riskDeduct)

        let raw = trend + volAmt + sector + relStr + capital + pattern + riskPts - riskDeduct
        let total = (min(100.0, max(0.0, raw)) * 10.0).rounded() / 10.0
        return ExperimentalScoreResult(
            expScore: total,
            trend20: trend,
            volAmt20: volAmt,
            sector15: sector,
            relStrength15: relStr,
            capital10: capital,
            pattern10: pattern,
            riskCtrl10: riskPts,
            riskDeduct: riskDeduct
        )
    }
}

// MARK: - 潜力股观察池（潜力观察 != 买入信号）

public enum PotentialStage: String, Codable, Equatable {
    case latentWatch = "潜伏观察"
    case waitConfirm = "等待确认"
    case breakoutConfirmed = "突破确认"
    case chasingRisk = "追高风险"
    case invalidated = "机会失效"
}

public struct PotentialStockItem: Codable, Equatable, Identifiable {
    public var id: String { code }
    public let code: String
    public let name: String
    public let price: Double
    public let pctChg: Double
    public let stage: PotentialStage
    public let pattern: String
    public let potentialTrigger: String
    public let watchZone: String
    public let invalidCondition: String
    public let riskFactors: String
    public let note: String
}

public enum PotentialPoolEngine {
    public static let minQuantScore: Double = 65.0

    public static func evaluate(
        indicatorBar: IndicatorBar,
        code: String,
        name: String,
        sectorRank: Int? = nil,
        rs20d: Double = 0.0,
        quantScore: Double? = nil,
        hasValidStrategySignal: Bool = true,
        sectorPct: Double? = nil,
        previousScore: Double? = nil,
        isDataExpired: Bool = false
    ) -> PotentialStockItem? {
        guard !isDataExpired else { return nil }
        if let q = quantScore, q < minQuantScore { return nil }
        if !hasValidStrategySignal { return nil }
        if let sp = sectorPct, sp < -1.5 { return nil }
        if let prev = previousScore, let q = quantScore, (prev - q) >= 5.0 {
            return nil
        }

        let bar = indicatorBar.bar
        let close = bar.close
        let ma5 = indicatorBar.ma5 ?? 0.0
        let ma10 = indicatorBar.ma10 ?? 0.0
        let ma20 = indicatorBar.ma20 ?? 0.0
        let ma60 = indicatorBar.ma60 ?? 0.0
        let vr = indicatorBar.volRatio5 ?? 1.0
        let high20Prev = indicatorBar.high20Prev ?? 0.0
        let pct = bar.pctChg ?? indicatorBar.pct ?? 0.0

        guard close > 0, ma20 > 0, bar.amount >= 8.0e7 else { return nil }

        var signals: [String] = []
        if vr >= 1.15 && vr <= 2.2 && pct >= 0.0 && pct <= 5.0 {
            signals.append("温和放量")
        }
        if ma5 > 0 && ma10 > 0 {
            let spread = max(ma5, max(ma10, ma20)) / max(0.01, min(ma5, min(ma10, ma20))) - 1.0
            if spread <= 0.045 {
                signals.append("均线收敛")
            }
        }
        if high20Prev > 0 && close >= high20Prev * 0.96 && close <= high20Prev * 1.01 {
            signals.append("接近重要压力位")
        }
        if abs(bar.low - ma20) / ma20 <= 0.02 && close >= ma20 && vr <= 1.1 {
            signals.append("回踩企稳")
        }
        if rs20d > 2.0 {
            signals.append("相对强度提升")
        }
        if let sr = sectorRank, sr <= 10 {
            signals.append("板块活跃度增加")
        }
        if ma60 > 0 && close > ma60 && close > ma20 && pct > -1.0 {
            signals.append("底部整理/价格结构改善")
        }

        guard signals.count >= 2 else { return nil }

        let triggerPrice = high20Prev > 0 ? MarketRules.roundPrice(high20Prev * 1.005) : MarketRules.roundPrice(close * 1.02)
        let lowZone = MarketRules.roundPrice(max(ma20, close * 0.97))
        let highZone = MarketRules.roundPrice(close * 1.01)
        let stopLine = MarketRules.roundPrice(ma20 * 0.97)

        let stage: PotentialStage
        if close < stopLine {
            stage = .invalidated
        } else if ma20 > 0 && (close / ma20 - 1.0) > 0.14 {
            stage = .chasingRisk
        } else if high20Prev > 0 && close > high20Prev && vr >= 1.2 {
            stage = .breakoutConfirmed
        } else if high20Prev > 0 && close >= high20Prev * 0.97 {
            stage = .waitConfirm
        } else {
            stage = .latentWatch
        }

        return PotentialStockItem(
            code: code,
            name: name,
            price: MarketRules.roundPrice(close),
            pctChg: (pct * 100.0).rounded() / 100.0,
            stage: stage,
            pattern: signals.joined(separator: " + "),
            potentialTrigger: String(format: "放量站稳 %.2f 元上方或回踩 %.2f 企稳", triggerPrice, lowZone),
            watchZone: String(format: "%.2f ~ %.2f", lowZone, highZone),
            invalidCondition: String(format: "有效跌破 %.2f 元（MA20支撑失效）", stopLine),
            riskFactors: "仅处于启动前/初期观察，未形成正式买点；追高或大盘转弱易回落",
            note: "潜力观察不等于买入信号"
        )
    }

    public static func savePool(db: MimiDatabase, tradeDate: String, items: [PotentialStockItem]) {
        let now = MimiDatabase.nowString()
        try? db.transaction { exec in
            try exec("DELETE FROM potential_pool WHERE trade_date=?", [.text(tradeDate)])
            for item in items {
                try exec(
                    """
                    INSERT OR REPLACE INTO potential_pool(
                        trade_date, code, name, price, pattern, potential_trigger,
                        watch_zone, invalid_condition, risk_factors, updated_at
                    ) VALUES(?,?,?,?,?,?,?,?,?,?)
                    """,
                    [
                        .text(tradeDate), .text(item.code), .text(item.name), .double(item.price),
                        .text(item.pattern), .text(item.potentialTrigger), .text(item.watchZone),
                        .text(item.invalidCondition), .text(item.riskFactors), .text(now)
                    ]
                )
            }
        }
    }
}

// MARK: - 安心买入研究（7项检查 + 3种模式 + S/A/B/C评级）

public struct SafeBuyCheckItem: Codable, Equatable, Identifiable {
    public var id: String { title }
    public let title: String
    public let ok: Bool
    public let detail: String
}

public struct SafeBuyAssessment: Codable, Equatable, Identifiable {
    public var id: String { code }
    public let code: String
    public let name: String
    public let rating: String      // S / A / B / C（交易条件质量评级，非上涨概率）
    public let buyMode: String     // 回踩确认买入 / 突破确认买入 / 趋势持有型 / 暂不符合
    public let checks: [SafeBuyCheckItem]
    public let checksPassed: Int
    public let canBuy: Bool
    public let pauseReason: String
    public let entryLow: Double
    public let entryHigh: Double
    public let stopLoss: Double
    public let takeProfit1: Double
    public let takeProfit2: Double
    public let rewardRisk: Double
}

public enum SafeBuyResearchEngine {
    public static func assess(
        code: String,
        name: String,
        indicatorBar: IndicatorBar,
        tradePlan: TradePlan,
        sectorRank: Int? = nil,
        rsDiffPct: Double = 0.0,
        hasMajorRisk: Bool = false,
        majorRiskNote: String = "",
        quantScore: Double? = nil,
        sectorPct: Double? = nil,
        isDataExpired: Bool = false,
        isDataMissing: Bool = false,
        barsCount: Int = 30
    ) -> SafeBuyAssessment {
        let bar = indicatorBar.bar
        let close = bar.close
        let ma5 = indicatorBar.ma5 ?? 0.0
        let ma20 = indicatorBar.ma20 ?? 0.0
        let vr = indicatorBar.volRatio5 ?? 1.0
        let amount = bar.amount
        let pct = bar.pctChg ?? indicatorBar.pct ?? 0.0

        let entryLow = tradePlan.entryLow
        let entryHigh = tradePlan.entryHigh
        let stopLoss = tradePlan.stopLoss
        let tp1 = tradePlan.takeProfit
        let tp2 = MarketRules.roundPrice(close + max(0.01, close - stopLoss) * 3.0)
        let rr = tradePlan.rewardRisk

        let c1Quant = quantScore.map { $0 >= 80.0 } ?? true
        let c2Pattern = close > ma20 && ma20 > 0 && ma5 >= ma20 && amount >= 1.0e8 && !(vr >= 2.5 && pct < 0)
        let c3Sector = (sectorRank.map { $0 <= 12 } ?? false) && (sectorPct.map { $0 >= -1.0 } ?? true) && rsDiffPct >= -1.0
        let biasMa20 = ma20 > 0 ? ((close / ma20 - 1.0) * 100.0) : 0.0
        let c4Pos = (close <= entryHigh * 1.01) && (biasMa20 <= 10.0) && (pct < 6.0)
        let c5RR = rr >= 2.0 && close < tp1
        let c6Fund = !hasMajorRisk && !MarketRules.isST(name: name) && !name.contains("退")
        let c7Data = !isDataExpired && !isDataMissing && barsCount >= 25 && close > 0
        let c8Stop = stopLoss > 0 && stopLoss < close && stopLoss < entryLow

        let checks: [SafeBuyCheckItem] = [
            SafeBuyCheckItem(title: "1. 量化评分", ok: c1Quant, detail: quantScore.map { String(format: "综合量化 %.1f 分（门槛 ≥ 80）", $0) } ?? "未传入量化分"),
            SafeBuyCheckItem(title: "2. 技术形态与量价", ok: c2Pattern, detail: String(format: "现价%.2f vs MA20(%.2f) · 成交%.2f亿 · 量比%.2f", close, ma20, amount / 1e8, vr)),
            SafeBuyCheckItem(title: "3. 板块强度", ok: c3Sector, detail: "板块排名 \(sectorRank.map { "\($0)" } ?? "未映射") · 相对强度 \(String(format: "%+.2f%%", rsDiffPct))"),
            SafeBuyCheckItem(title: "4. 买入价格位置", ok: c4Pos, detail: String(format: "MA20偏离 %+.1f%% · 理想上限 %.2f", biasMa20, entryHigh)),
            SafeBuyCheckItem(title: "5. 风险收益比", ok: c5RR, detail: String(format: "盈亏比 %.1f:1（门槛 ≥ 2.0）", rr)),
            SafeBuyCheckItem(title: "6. 公告与基本面风险", ok: c6Fund, detail: hasMajorRisk ? majorRiskNote : "未见ST/退市等重大异常(无独立公告源)"),
            SafeBuyCheckItem(title: "7. 数据完整性与时效性", ok: c7Data, detail: isDataExpired ? "行情数据已过期" : (isDataMissing ? "行情数据缺失" : "K线 \(barsCount) 日有效")),
            SafeBuyCheckItem(title: "8. 止损与失效条件", ok: c8Stop, detail: String(format: "止损位 %.2f · 目标 %.2f", stopLoss, tp1))
        ]

        let passed = checks.filter { $0.ok }.count
        let rating: String
        let buyMode: String
        let canBuy: Bool
        let pauseReason: String

        if !c6Fund {
            rating = "C"; buyMode = "暂不符合"; canBuy = false
            pauseReason = "存在重大基本面/规则风险：\(majorRiskNote.isEmpty ? "ST/退市警示" : majorRiskNote)"
        } else if !c7Data {
            rating = "C"; buyMode = "暂不符合"; canBuy = false
            pauseReason = "数据过期或证据不足，禁止进入安心买入"
        } else if !c4Pos {
            rating = "B"; buyMode = "回踩确认买入"; canBuy = false
            pauseReason = String(format: "买入位置偏高（MA20偏离%+.1f%%，当日%+.1f%%），严禁追买", biasMa20, pct)
        } else if !c8Stop || !c5RR {
            rating = "B"; buyMode = "暂不符合"; canBuy = false
            pauseReason = "止损或风险收益比（\(String(format: "%.1f", rr)):1）未达标"
        } else if passed == 8 && rr >= 2.2 && c1Quant && c2Pattern && c4Pos {
            rating = "S"
            buyMode = vr <= 1.1 ? "回踩确认买入" : "突破确认买入"
            canBuy = true; pauseReason = ""
        } else if passed >= 7 && c1Quant && c2Pattern && c4Pos && c5RR {
            rating = "A"; buyMode = "趋势持有型"; canBuy = true; pauseReason = ""
        } else if passed >= 5 {
            rating = "B"; buyMode = "突破确认买入"; canBuy = false; pauseReason = "交易条件未完全满足（仅通过 \(passed)/8 项）"
        } else {
            rating = "C"; buyMode = "暂不符合"; canBuy = false; pauseReason = "多项健康检查未通过（\(passed)/8）"
        }

        return SafeBuyAssessment(
            code: code, name: name, rating: rating, buyMode: buyMode,
            checks: checks, checksPassed: passed, canBuy: canBuy, pauseReason: pauseReason,
            entryLow: entryLow, entryHigh: entryHigh, stopLoss: stopLoss,
            takeProfit1: tp1, takeProfit2: tp2, rewardRisk: rr
        )
    }

    public static func saveAssessments(db: MimiDatabase, tradeDate: String, list: [SafeBuyAssessment]) {
        let now = MimiDatabase.nowString()
        let enc = JSONEncoder()
        try? db.transaction { exec in
            for item in list {
                let checksJson = (try? enc.encode(item.checks)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
                try exec(
                    """
                    INSERT OR REPLACE INTO safe_buy_research(
                        trade_date, code, name, rating, buy_mode, checks_passed, checks_json,
                        entry_low, entry_high, stop_loss, take_profit_1, take_profit_2,
                        reward_risk, can_buy, pause_reason, created_at
                    ) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
                    """,
                    [
                        .text(tradeDate), .text(item.code), .text(item.name),
                        .text(item.rating), .text(item.buyMode), .int(Int64(item.checksPassed)),
                        .text(checksJson), .double(item.entryLow), .double(item.entryHigh),
                        .double(item.stopLoss), .double(item.takeProfit1), .double(item.takeProfit2),
                        .double(item.rewardRisk), .int(item.canBuy ? 1 : 0),
                        .text(item.pauseReason), .text(now)
                    ]
                )
            }
        }
    }
}

// MARK: - 五层选股漏斗

public struct FunnelSummary: Codable, Equatable {
    public let layer1Market: Int
    public let layer2Screened: Int
    public let layer3Focus: Int
    public let layer4Top5: Int
    public let layer5Formal: Int
}

public enum FiveLayerFunnel {
    public static func record(
        db: MimiDatabase,
        tradeDate: String,
        totalMarket: Int,
        screenedCandidates: [SelectedCandidate],
        strategyHitsByCode: [String: [StrategyHit]],
        top5: [SelectedCandidate],
        formalPicks: [SelectedCandidate],
        eliminatedReasons: [String: String] = [:]
    ) -> FunnelSummary {
        let now = MimiDatabase.nowString()
        let focusPool = Array(screenedCandidates.prefix(50))
        let formalCodes = Set(formalPicks.map { $0.code })
        let top5Codes = Set(top5.map { $0.code })

        try? db.transaction { exec in
            try exec("DELETE FROM funnel_pool WHERE trade_date=?", [.text(tradeDate)])
            for c in focusPool {
                let layer: Int
                let layerName: String
                if formalCodes.contains(c.code) {
                    layer = 5; layerName = "正式精选"
                } else if top5Codes.contains(c.code) {
                    layer = 4; layerName = "Top5重点观察"
                } else {
                    layer = 3; layerName = "重点观察池"
                }
                let hits = strategyHitsByCode[c.code] ?? []
                let strats = hits.map { $0.strategyName }.joined(separator: ",")
                let elimReason = eliminatedReasons[c.code] ?? ""
                let status = elimReason.isEmpty ? "active" : "eliminated"
                try exec(
                    """
                    INSERT INTO funnel_pool(
                        trade_date, layer, layer_name, code, name, score, strategies,
                        entered_at, enter_reason, eliminated_at, eliminate_reason, status
                    ) VALUES(?,?,?,?,?,?,?,?,?,?,?,?)
                    """,
                    [
                        .text(tradeDate), .int(Int64(layer)), .text(layerName),
                        .text(c.code), .text(c.name), .double(c.scoreDetail.score),
                        .text(strats), .text(now),
                        .text(c.scoreDetail.reasons.joined(separator: "；")),
                        .text(elimReason.isEmpty ? "" : now), .text(elimReason), .text(status)
                    ]
                )
            }
        }

        return FunnelSummary(
            layer1Market: totalMarket,
            layer2Screened: screenedCandidates.count,
            layer3Focus: focusPool.count,
            layer4Top5: top5.count,
            layer5Formal: formalPicks.count
        )
    }
}

// MARK: - 独立市场环境V2（强势 / 震荡 / 弱势 / 高风险）

public struct MarketEnvV2Result: Codable, Equatable {
    public let assessedAt: String
    public let regimeLabel: String
    public let envScore: Double
    public let suggestedMinScore: Double
    public let allowEmptyPosition: Bool
    public let indexSummary: String
    public let totalTurnoverYi: Double?
    public let upCount: Int?
    public let downCount: Int?
    public let limitUpCount: Int?
    public let limitDownCount: Int?
    public let brokenBoardRatePct: Double?
    public let sentimentNote: String
    public let hotSectors: [String]
    public let riskAdvice: String
}

public enum MarketEnvironmentV2Analyzer {
    public static func evaluate(
        indices: [IndexQuote],
        hotSectors: [ScoredSector],
        spotQuotes: [SpotQuote]
    ) -> MarketEnvV2Result {
        let now = MimiDatabase.nowString()
        var idxParts: [String] = []
        var pcts: [Double] = []
        var turnoverSum = 0.0

        for idx in indices {
            if idx.price > 0 {
                idxParts.append(String(format: "%@ %.2f(%+.2f%%)", idx.name, idx.price, idx.pctChg))
                pcts.append(idx.pctChg)
            }
            if idx.code == "000001" || idx.code == "399001" {
                turnoverSum += idx.amount
            }
        }

        var upCnt: Int? = nil
        var downCnt: Int? = nil
        var luCnt: Int? = nil
        var ldCnt: Int? = nil
        var brokenRate: Double? = nil
        let sentNote: String

        if spotQuotes.count >= 100 {
            let up = spotQuotes.filter { $0.pctChg > 0 }.count
            let down = spotQuotes.filter { $0.pctChg < 0 }.count
            let lu = spotQuotes.filter { $0.pctChg >= 9.8 }.count
            let ld = spotQuotes.filter { $0.pctChg <= -9.8 }.count
            let touchedLU = spotQuotes.filter { $0.prevClose > 0 && ($0.high / $0.prevClose - 1.0) >= 0.098 }.count
            upCnt = up; downCnt = down; luCnt = lu; ldCnt = ld
            if touchedLU > 0 {
                let broken = max(0, touchedLU - lu)
                brokenRate = ((Double(broken) / Double(touchedLU) * 1000.0).rounded() / 10.0)
            }
            sentNote = "真实全市场统计：涨\(up)/跌\(down)，涨停约\(lu)/跌停约\(ld)"
        } else {
            sentNote = "全市场涨跌停明细暂未获取（严禁编造情绪数据）"
        }

        let avgPct = pcts.isEmpty ? 0.0 : pcts.reduce(0, +) / Double(pcts.count)
        var score = 55.0 + avgPct * 15.0
        if let u = upCnt, let d = downCnt, (u + d) > 0 {
            score += (Double(u) / Double(u + d) - 0.5) * 35.0
        }
        score = (max(0.0, min(100.0, score)) * 10.0).rounded() / 10.0

        let label: String
        let minSc: Double
        let allowEmpty: Bool
        let advice: String
        if score >= 70.0 {
            label = "强势市场"; minSc = 80.0; allowEmpty = false
            advice = "市场环境偏强，可执行正式 80 分精选与安心买入计划。"
        } else if score >= 50.0 {
            label = "震荡市场"; minSc = 80.0; allowEmpty = false
            advice = "震荡分化期，聚焦回踩确认买点，严禁追高。"
        } else if score >= 35.0 {
            label = "弱势市场"; minSc = 83.0; allowEmpty = true
            advice = "弱势市场，提高实际开仓门槛并严格减仓控频。"
        } else {
            label = "高风险市场"; minSc = 85.0; allowEmpty = true
            advice = "高风险市场环境，建议空仓等待为主，严禁强行买股。"
        }

        let secNames = hotSectors.prefix(5).map { String(format: "%@(%+.2f%%)", $0.name, $0.pctChg) }
        return MarketEnvV2Result(
            assessedAt: now,
            regimeLabel: label,
            envScore: score,
            suggestedMinScore: minSc,
            allowEmptyPosition: allowEmpty,
            indexSummary: idxParts.isEmpty ? "指数行情暂缺失" : idxParts.joined(separator: " | "),
            totalTurnoverYi: turnoverSum > 0 ? ((turnoverSum / 1e8 * 10.0).rounded() / 10.0) : nil,
            upCount: upCnt,
            downCount: downCnt,
            limitUpCount: luCnt,
            limitDownCount: ldCnt,
            brokenBoardRatePct: brokenRate,
            sentimentNote: sentNote,
            hotSectors: secNames,
            riskAdvice: advice
        )
    }
}
